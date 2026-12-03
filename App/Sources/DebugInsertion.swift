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
            // 浮窗：不经会话直接显示某个状态（hud.loading / hud.preview / … / hud.hide）。
            for sample in AppModel.debugPanelSamples {
                register("hud." + sample) { [weak model] in model?.debugShowPanel(sample) }
            }
            // 拿鼠标位置冒充文字光标（本机没授辅助功能时看"跟随光标"的摆法）；caret.clear 取消。
            register("caret.mouse") { [weak model] in
                let p = NSEvent.mouseLocation
                model?.debugCaretOverride = CGRect(x: p.x, y: p.y - 9, width: 2, height: 18)
            }
            register("caret.clear") { [weak model] in model?.debugCaretOverride = nil }
            // 窗口和外观。
            register("window.settings") { [weak model] in model?.windows.show(.settings) }
            register("window.onboarding") { [weak model] in model?.windows.show(.onboarding) }
            register("window.close") { [weak model] in
                WindowRouter.WindowID.allCases.forEach { model?.windows.close($0) }
            }
            // 在自己的窗口里点一下（进程内合成鼠标事件，不需要任何权限，也不碰别的应用）：
            //   defaults write com.cyano.voicetyping.dev debug.click "settings 234 168"   （窗口 x y，点，原点在窗口左上角）
            //   窗口可以是 settings / onboarding / panel。再发 window.click。
            register("window.click") { [weak model] in
                guard let model, let spec = UserDefaults.standard.string(forKey: "debug.click") else { return }
                let parts = spec.split(separator: " ").map(String.init)
                guard parts.count == 3, let x = Double(parts[1]), let y = Double(parts[2]) else { return }
                let window: NSWindow? = if parts[0] == "panel" {
                    NSApp.window(withWindowNumber: model.panel.windowNumber)
                } else {
                    WindowRouter.WindowID(rawValue: parts[0]).flatMap(WindowRouter.window)
                }
                guard let window else {
                    DebugInsertion.log.notice("点击：找不到窗口 \(parts[0], privacy: .public)")
                    return
                }
                let point = NSPoint(x: x, y: window.frame.height - y)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                      timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil,
                                                      eventNumber: 0, clickCount: 1, pressure: 1)
                    {
                        NSApp.postEvent(event, atStart: false)
                    }
                }
                DebugInsertion.log.notice("点击：\(spec, privacy: .public)")
            }
            // 点开菜单栏菜单约 3 秒再自动关上（进程内点自己的图标），期间把菜单窗口的编号记进日志，供截图自查。
            register("menu.open") {
                func find(_ view: NSView?) -> NSStatusBarButton? {
                    guard let view else { return nil }
                    if let button = view as? NSStatusBarButton { return button }
                    for sub in view.subviews { if let hit = find(sub) { return hit } }
                    return nil
                }
                guard let button = NSApp.windows.lazy.compactMap({ find($0.contentView) }).first else {
                    DebugInsertion.log.notice("菜单：找不到菜单栏图标")
                    return
                }
                let before = Set(NSApp.windows.map(\.windowNumber))
                // 菜单打开期间主循环在跟踪菜单，定时器要挂在 common 模式上。
                let report = Timer(timeInterval: 0.8, repeats: false) { _ in
                    MainActor.assumeIsolated {
                        let menus = NSApp.windows.filter { $0.isVisible && !before.contains($0.windowNumber) }
                            .map { "menu#\($0.windowNumber)@\(NSStringFromRect($0.frame))" }.joined(separator: " | ")
                        DebugInsertion.log.notice("菜单窗口：\(menus, privacy: .public)")
                    }
                }
                let close = Timer(timeInterval: 3, repeats: false) { _ in
                    MainActor.assumeIsolated {
                        if let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                                                         context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
                                                         isARepeat: false, keyCode: KeyCodes.escape)
                        {
                            NSApp.postEvent(escape, atStart: false)
                        }
                    }
                }
                RunLoop.main.add(report, forMode: .common)
                RunLoop.main.add(close, forMode: .common)
                button.performClick(nil)
            }
            for name in ["light", "dark", "system"] {
                register("appearance." + name) { [weak model] in model?.debugSetAppearance(name) }
            }
            // 闲置后释放内存：idle.30 idle.60 idle.300 idle.never，和在设置窗口里选走同一条路。
            for (name, seconds) in [("30", 30.0), ("60", 60), ("300", 300), ("never", nil)] as [(String, Double?)] {
                register("idle." + name) { [weak model] in
                    guard let model else { return }
                    var values = model.settingsValues
                    values.modelIdleRelease = SettingsBridge.idleRelease(fromSeconds: seconds)
                    model.updateSettings(values)
                }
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
                // 只列设置、引导和浮窗（浮窗记作 panel），供 Tools/system/shot.sh 取窗口编号。
                let panelNumber = model.panel.windowNumber
                let windows = NSApp.windows.filter { $0.isVisible && ($0.identifier != nil || $0.windowNumber == panelNumber) }
                    .filter { $0.frame.width > 100 }
                    .map { "\($0.windowNumber == panelNumber ? "panel" : $0.identifier?.rawValue ?? "")#\($0.windowNumber)@\(NSStringFromRect($0.frame))" }
                    .joined(separator: " | ")
                DebugInsertion.log.notice("状态：会话=\(String(describing: model.phase), privacy: .public) 引擎=\(model.controller.engine.model.id, privacy: .public) 引擎状态=\(String(describing: model.controller.engineState), privacy: .public) 占用内存=\(model.engineMemoryBytes ?? -1) 浮窗阶段=\(String(describing: model.panelModel.stage), privacy: .public) 摆法=\(model.panelModel.placement.rawValue, privacy: .public) 最近取光标=\(model.lastCaretLookup ?? "无", privacy: .public) 错误=\(model.hotkeyError ?? "无", privacy: .public) 麦克风=\(p.microphone.rawValue, privacy: .public) 辅助功能=\(p.accessibility.rawValue, privacy: .public) 输入监控=\(p.inputMonitoring.rawValue, privacy: .public) 浮窗可见=\(model.panel.isVisible) 鼠标穿透=\(model.panel.ignoresMouseEvents) 浮窗框=\(NSStringFromRect(model.panel.frame), privacy: .public) Esc接管=\(model.hotkeys.isEscapeCaptured)")
                DebugInsertion.log.notice("设置：\(model.settingsSummary, privacy: .public) 实际启用快捷键=\(model.plan.effectiveHotkeys.summary, privacy: .public) 菜单=\(String(describing: model.menuState.activity), privacy: .public)")
                DebugInsertion.log.notice("窗口：\(windows, privacy: .public)")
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
