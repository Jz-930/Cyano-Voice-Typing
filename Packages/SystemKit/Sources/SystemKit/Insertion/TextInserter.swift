import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import os

/// 向前台应用的光标处输入文字。
///
/// 默认做法：剪贴板写入（带临时标记）→ 模拟 ⌘V → 延迟后若剪贴板没被别人改过就恢复原内容。
/// 退路：辅助功能接口直接写入选中位置；或只把文字留在剪贴板，由界面提示用户手动粘贴。
///
/// 是一个 actor：剪贴板读取和辅助功能调用都可能因对方应用无响应而卡住，不能放在主线程。
// TODO(实现方): 以下各项只有最基础实现或尚未实测，见交接说明《交给实现方的活》：
//   1. 各应用（文本编辑、备忘录、终端、Safari/Chrome、Electron）× 英文/拼音输入法的实测结果表；
//   2. 中文输入法正在组字（有 marked text）时先提交或放弃组字再粘贴；
//   3. restoreDelay 按实测调整，慢应用（Electron）可能需要更长；
//   4. 输入失败的判定与退路（目前只在缺权限/安全输入时退回剪贴板，无法察觉"⌘V 发出但目标没收到"）；
//   5. 安全输入框检测已用 IsSecureEventInputEnabled，未实测；
//   6. macOS 27.3 据报拆分了辅助功能权限，AXIsProcessTrusted() 为真时按键仍可能被丢弃，需复核。
public actor TextInserter {
    public enum Method: String, Sendable, CaseIterable {
        /// 剪贴板加 ⌘V（默认）。
        case paste
        /// 辅助功能接口写入选中位置；写不进时退回 `paste`。
        case accessibility
        /// 只写剪贴板。
        case clipboardOnly
    }

    public enum FallbackReason: String, Sendable {
        /// 前台是密码框等安全输入状态，系统不允许模拟按键。
        case secureInput
        /// 没有辅助功能权限，模拟按键会被系统丢弃。
        case accessibilityNotGranted
        /// 调用方要求只写剪贴板。
        case requested
        /// 无法创建按键事件。
        case eventCreationFailed
    }

    public enum Outcome: Equatable, Sendable {
        /// 已发出写入动作。`method` 是实际用的方法。
        case inserted(method: Method)
        /// 文字留在剪贴板，需要提示用户手动粘贴。
        case copiedToClipboard(reason: FallbackReason)
        /// 文字为空，什么也没做。
        case empty
    }

    public struct Options: Sendable {
        /// 发出 ⌘V 之后等多久再恢复剪贴板。太短会让慢的应用贴出旧内容。
        public var restoreDelay: Duration = .milliseconds(600)
        public var restoreClipboard = true
        public init() {}
    }

    public var options: Options
    private let pasteboard: NSPasteboard
    private let bundleID: String?
    /// 是否已有一次粘贴在等待恢复剪贴板；连续两次输入时，第二次不应把第一次写入的临时文字当成用户原内容保存。
    private var pendingRestore: (snapshot: PasteboardSnapshot, changeCount: Int)?

    /// - Parameter pasteboardName: 测试时传入独立命名的剪贴板，避免碰用户的通用剪贴板。
    public init(options: Options = Options(), pasteboardName: NSPasteboard.Name = .general,
                bundleID: String? = Bundle.main.bundleIdentifier)
    {
        self.options = options
        pasteboard = NSPasteboard(name: pasteboardName)
        self.bundleID = bundleID
    }

    public func setOptions(_ options: Options) { self.options = options }

    /// 当前是否处于安全输入状态（任何应用打开了密码框或"安全键盘输入"）。
    public nonisolated static func isSecureInputActive() -> Bool {
        IsSecureEventInputEnabled()
    }

    public func insert(_ text: String, method: Method = .paste) async -> Outcome {
        guard !text.isEmpty else { return .empty }
        let started = ContinuousClock.now
        defer {
            Log.insert.notice("输入结束，方式=\(method.rawValue, privacy: .public)，\(text.count) 字，耗时 \((ContinuousClock.now - started).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
        }
        if method == .clipboardOnly { return copyOnly(text, reason: .requested) }
        if Self.isSecureInputActive() { return copyOnly(text, reason: .secureInput) }
        guard AXIsProcessTrusted() else { return copyOnly(text, reason: .accessibilityNotGranted) }

        if method == .accessibility {
            if let element = AccessibilityText.focusedElement() {
                let err = AccessibilityText.insertAtSelection(text, into: element)
                if err == .success { return .inserted(method: .accessibility) }
                Log.insert.notice("辅助功能写入失败（\(err.rawValue)），改用粘贴")
            } else {
                Log.insert.notice("拿不到焦点元素，改用粘贴")
            }
        }
        return await paste(text)
    }

    private func paste(_ text: String) async -> Outcome {
        // 上一次粘贴还在等恢复：沿用它保存的用户原内容，不把临时文字当原内容。
        let original = pendingRestore?.snapshot ?? PasteboardSnapshot.capture(from: pasteboard)
        let change = PasteboardMarkers.writeTransientText(text, to: pasteboard, sourceBundleID: bundleID)
        pendingRestore = (original, change)

        let keyCode = await MainActor.run { KeystrokePoster.pasteKeyCode() }
        guard KeystrokePoster.postPaste(keyCode: keyCode) else {
            pendingRestore = nil
            return .copiedToClipboard(reason: .eventCreationFailed)
        }

        if options.restoreClipboard {
            try? await Task.sleep(for: options.restoreDelay)
            // 期间可能又发生了一次粘贴（pendingRestore 已换成新的），那就交给后一次去恢复。
            if let pending = pendingRestore, pending.changeCount == change {
                if pasteboard.changeCount == change {
                    original.restore(to: pasteboard)
                } else {
                    Log.insert.notice("剪贴板在等待期间被改动，不恢复，以免覆盖用户新复制的内容")
                }
                pendingRestore = nil
            }
        } else {
            pendingRestore = nil
        }
        return .inserted(method: .paste)
    }

    private func copyOnly(_ text: String, reason: FallbackReason) -> Outcome {
        pendingRestore = nil
        // 留给用户手动粘贴的文字不打"临时"标记，剪贴板历史工具可以正常记录。
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        Log.insert.notice("文字只写入剪贴板，原因：\(reason.rawValue, privacy: .public)")
        return .copiedToClipboard(reason: reason)
    }

    // MARK: - 调试与验证

    /// 焦点输入框的摘要，用于调试菜单记录"输入前后"的变化。
    public struct FocusReport: Sendable, CustomStringConvertible {
        public var appName: String?
        public var role: String?
        public var valueLength: Int?
        public var selectedTextSettable: Bool
        public var isSecureField: Bool
        public var description: String {
            "应用=\(appName ?? "?") 角色=\(role ?? "?") 值长度=\(valueLength.map(String.init) ?? "读不到") 可写选中=\(selectedTextSettable) 密码框=\(isSecureField)"
        }
    }

    public func focusReport() async -> FocusReport? {
        guard AXIsProcessTrusted(), let element = AccessibilityText.focusedElement() else { return nil }
        let info = AccessibilityText.info(element)
        let name = await MainActor.run { NSRunningApplication(processIdentifier: info.appPID)?.localizedName }
        return FocusReport(appName: name, role: info.role, valueLength: info.valueLength,
                           selectedTextSettable: info.selectedTextSettable, isSecureField: info.isSecure)
    }

    /// 焦点输入框的内容里是否包含某段文字；读不到内容时返回 nil。只用于验证，不记录内容本身。
    public func focusedValueContains(_ needle: String) -> Bool? {
        guard AXIsProcessTrusted(), let element = AccessibilityText.focusedElement(),
              let value = AccessibilityText.string(element, kAXValueAttribute)
        else { return nil }
        return value.contains(needle)
    }
}
