import AppKit
import Darwin
import notify
import os
import SystemKit

/// 调试用的跨应用输入测试：延迟几秒后向前台应用输入一段固定测试文字，并记录结果。
/// 只在验证时用，测试文字写到自己打开的空白文稿里。
@MainActor
enum DebugInsertion {
    enum Case: String, CaseIterable, Identifiable {
        case shortPaste
        case shortAccessibility
        case longPaste
        case clipboardOnly
        var id: String { rawValue }

        var title: String {
            switch self {
            case .shortPaste: "测试文字（剪贴板 + ⌘V）"
            case .shortAccessibility: "测试文字（辅助功能直写）"
            case .longPaste: "长文本 3000 字（剪贴板 + ⌘V）"
            case .clipboardOnly: "测试文字（只写剪贴板）"
            }
        }

        var method: TextInserter.Method {
            switch self {
            case .shortPaste, .longPaste: .paste
            case .shortAccessibility: .accessibility
            case .clipboardOnly: .clipboardOnly
            }
        }
    }

    static let log = Logger(subsystem: "com.cyano.voicetyping", category: "debug")

    /// 生成测试文字。带一个随机标记，输入后在目标输入框里找这个标记来确认是否真的写进去了。
    static func text(for c: Case, marker: String) -> String {
        let short = "\(marker) Cyano 测试：中英混排 Hello, world！标点「」、。emoji 🎤✅👨‍👩‍👧\n第二行 second line\t制表符后"
        guard c == .longPaste else { return short }
        var lines: [String] = []
        for i in 1 ... 60 {
            lines.append("第\(i)行：这是用来测试长文本粘贴的句子，The quick brown fox jumps over the lazy dog. 🎧")
        }
        return marker + "\n" + lines.joined(separator: "\n") + "\n结束 " + marker
    }

    static func run(_ c: Case, delay: Duration, model: AppModel) {
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            let marker = "CVT\(Int.random(in: 1000 ... 9999))"
            let text = text(for: c, marker: marker)
            let front = NSWorkspace.shared.frontmostApplication
            let appID = front?.bundleIdentifier ?? "?"
            let inputSource = InputSourceInfo.currentID() ?? "?"
            let secure = TextInserter.isSecureInputActive()
            let before = await model.inserter.focusReport()
            let outcome = await model.inserter.insert(text, method: c.method)
            // 给目标应用一点时间处理粘贴，再去读输入框内容核对。
            try? await Task.sleep(for: .milliseconds(c == .longPaste ? 1500 : 900))
            let landed = await model.inserter.focusedValueContains(marker)
            let landedText = switch landed {
            case .some(true): "已核实写入"
            case .some(false): "输入框里没找到"
            case .none: "无法读回核对"
            }
            let line = "[\(c.rawValue)] 应用=\(appID) 输入法=\(inputSource) 安全输入=\(secure) 结果=\(outcome) 核对=\(landedText) 标记=\(marker) 字数=\(text.count) 焦点=\(before?.description ?? "读不到")"
            log.notice("\(line, privacy: .public)")
            model.setDebugResult("\(c.title)：\(outcome)，\(landedText)（\(appID)）")
        }
    }
}

#if DEBUG
    /// 开发期的自动化入口：收到 Darwin 通知就执行对应的调试动作，便于用脚本驱动验证。
    /// 例：`notifyutil -p com.cyano.voicetyping.dev.debug.shortPaste`
    @MainActor
    final class DebugTriggers {
        private var tokens: [Int32] = []
        static let prefix = "com.cyano.voicetyping.dev.debug."

        init(model: AppModel) {
            for c in DebugInsertion.Case.allCases {
                register(c.rawValue) { [weak model] in
                    guard let model else { return }
                    DebugInsertion.run(c, delay: .milliseconds(300), model: model)
                }
            }
            register("toggle") { [weak model] in model?.toggleSession() }
            register("cancel") { [weak model] in model?.cancelSession() }
            register("retry") { [weak model] in model?.retrySession() }
            // 合成语音走一遍主流程，立即开始；送达退回剪贴板时核对后恢复用户原来的剪贴板。
            register("synthDictation") { [weak model] in
                guard let model else { return }
                DebugDictation.run(delay: .zero, protectClipboard: true, model: model)
            }
            for item in EngineSetup.choices {
                let name = switch item.choice {
                case .primary: "engine.primary"
                case .lightweight: "engine.lightweight"
                default: "engine.simulated"
                }
                register(name) { [weak model] in model?.chooseEngine(item.choice) }
            }
            register("panelShow") { [weak model] in model?.showPanel() }
            register("panelHide") { [weak model] in model?.hidePanel() }
            register("panelReset") { [weak model] in model?.resetPanelPosition() }
            register("anchorDock") { [weak model] in model?.setPanelAnchor(.aboveDock()) }
            register("anchorMenuBar") { [weak model] in model?.setPanelAnchor(.belowMenuBar()) }
            register("anchorMouse") { [weak model] in
                // 用鼠标位置模拟"文字光标"，验证 near 锚点
                let p = NSEvent.mouseLocation
                model?.setPanelAnchor(.near(rect: CGRect(x: p.x, y: p.y - 9, width: 2, height: 18)))
            }
            for preference in PanelPositionPreference.allCases {
                register("position." + preference.rawValue) { [weak model] in model?.choosePanelPosition(preference) }
            }
            register("hotkeyDefault") { [weak model] in model?.choose(.default) }
            register("hotkeyComboOnly") { [weak model] in model?.choose(HotkeyConfiguration(combo: .optionSpace)) }
            register("hotkeySystemReserved") { [weak model] in
                // ⌘Space 是系统快捷键，应被拒绝并保留原设置
                model?.choose(HotkeyConfiguration(combo: ComboTrigger(keyCode: KeyCodes.space, modifiers: [.command])))
            }
            for kind in PermissionKind.allCases {
                register("request." + kind.rawValue) { [weak model] in model?.request(kind) }
            }
            register("status") { [weak model] in
                guard let model else { return }
                let p = model.permissions
                DebugInsertion.log.notice("状态：会话=\(String(describing: model.phase), privacy: .public) 引擎=\(model.controller.engine.model.id, privacy: .public) 浮窗阶段=\(String(describing: model.panelModel.stage), privacy: .public) 浮窗位置设置=\(model.panelPosition.rawValue, privacy: .public) 最近取光标=\(model.lastCaretLookup ?? "无", privacy: .public) 快捷键=\(model.plan.effectiveHotkeys.summary, privacy: .public) 错误=\(model.hotkeyError ?? "无", privacy: .public) 麦克风=\(p.microphone.rawValue, privacy: .public) 辅助功能=\(p.accessibility.rawValue, privacy: .public) 输入监控=\(p.inputMonitoring.rawValue, privacy: .public) 浮窗可见=\(model.panel.isVisible) 浮窗位置=\(NSStringFromRect(model.panel.frame), privacy: .public) Esc接管=\(model.hotkeys.isEscapeCaptured)")
            }
        }

        private func register(_ name: String, _ action: @escaping @MainActor () -> Void) {
            var token: Int32 = 0
            let status = notify_register_dispatch(Self.prefix + name, &token, .main) { _ in
                MainActor.assumeIsolated { action() }
            }
            if status == NOTIFY_STATUS_OK { tokens.append(token) }
        }

        isolated deinit {
            tokens.forEach { notify_cancel($0) }
        }
    }
#endif
