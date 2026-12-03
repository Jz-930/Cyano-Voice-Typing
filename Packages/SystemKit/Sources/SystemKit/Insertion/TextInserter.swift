import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import os

/// 默认借用剪贴板发送一次 ⌘V，并在 600 毫秒后恢复。手动粘贴的退路同样标记为临时，默认保留 30 秒。
/// AX 读取仅用于定位和检查控件，送达不会读取对方的正文。剪贴板和 AX 跨进程调用由 actor 执行。
public actor TextInserter {
    public enum Method: String, Sendable, CaseIterable {
        case paste
        /// 显式尝试在支持替换选区的文本控件中直写，明确不支持时回到粘贴。
        case accessibility
        case clipboardOnly
    }

    public enum FallbackReason: String, Sendable {
        case accessibilityNotGranted
        case eventPostingNotGranted
        case requested
        case markedText
        case targetChanged
        case eventCreationFailed
    }

    public enum BlockReason: String, Sendable {
        case secureInput
        case clipboardUnavailable
        case deliveryUncertain
        case cancelled
    }

    public enum Outcome: Equatable, Sendable {
        /// 系统接受了写入请求，或已经发出粘贴键。目标应用是否实际处理由它自己决定。
        case inserted(method: Method)
        /// 临时写入剪贴板，提示用户手动粘贴。
        case copiedToClipboard(reason: FallbackReason)
        case blocked(reason: BlockReason)
        case empty
    }

    public struct Options: Sendable {
        public var restoreDelay: Duration = .milliseconds(600)
        public var manualPasteDuration: Duration = .seconds(30)
        /// 兼容旧 App 的设置接线；所有临时写入均恢复。
        public var restoreClipboard: Bool {
            get { true }
            set {}
        }
        public init() {}
    }

    private struct Target: Sendable {
        var pid: pid_t
        var pasteKeyCode: CGKeyCode
        var composition: InputComposition

        @MainActor static func current() -> Target? {
            guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
            let pid = app.processIdentifier
            return Target(pid: pid, pasteKeyCode: KeystrokePoster.pasteKeyCode(), composition: InputComposition.current(in: pid))
        }

        var isActive: Bool {
            NSRunningApplication(processIdentifier: pid)?.isActive == true
        }
    }

    public var options: Options
    private let pasteboard: NSPasteboard
    private let bundleID: String?
    private let secureInput: @Sendable () -> Bool
    private let owner = UUID()
    private let cancellationGeneration = OSAllocatedUnfairLock(initialState: 0)
    private var finished = false

    /// - Parameter pasteboardName: 验证时传入独立命名的剪贴板；该剪贴板只允许测试手动复制路径。
    public init(options: Options = Options(), pasteboardName: NSPasteboard.Name = .general,
                bundleID: String? = Bundle.main.bundleIdentifier) {
        self.init(options: options, pasteboardName: pasteboardName, bundleID: bundleID,
                  secureInput: Self.isSecureInputActive)
    }

    init(options: Options, pasteboardName: NSPasteboard.Name, bundleID: String?,
         secureInput: @escaping @Sendable () -> Bool) {
        self.options = options
        pasteboard = NSPasteboard(name: pasteboardName)
        self.bundleID = bundleID
        self.secureInput = secureInput
    }

    public func setOptions(_ options: Options) { self.options = options }

    public nonisolated static func isSecureInputActive() -> Bool { IsSecureEventInputEnabled() }

    /// 查验调用方需要的发键权限（独立于辅助功能查询）。
    public nonisolated static func canPostKeystrokes() -> Bool { CGPreflightPostEventAccess() }

    public func insert(_ text: String, method: Method = .paste) async -> Outcome {
        guard !text.isEmpty else { return .empty }
        guard !finished, !Task.isCancelled else { return .blocked(reason: .cancelled) }
        if secureInput() { return .blocked(reason: .secureInput) }

        let generation = cancellationGeneration.withLock { $0 }
        let target = method == .clipboardOnly && pasteboard.name != .general ? nil : await Target.current()
        let element = if let target, AXIsProcessTrusted(), pasteboard.name == .general {
            AccessibilityText.focusedElement(in: target.pid)
        } else { nil as AXUIElement? }
        guard cancellationGeneration.withLock({ $0 == generation }), !Task.isCancelled else {
            return .blocked(reason: .cancelled)
        }
        if secureInput() { return .blocked(reason: .secureInput) }

        if let element, AccessibilityText.isSecure(element) { return .blocked(reason: .secureInput) }

        if method == .clipboardOnly || pasteboard.name != .general {
            return await finalizePasteboard(text, generation: generation, reason: .requested, target: nil, element: nil)
        }
        guard let target, target.isActive else {
            return await finalizePasteboard(text, generation: generation, reason: .targetChanged, target: nil, element: nil)
        }
        // 只有能确认自有控件正在组字时，才让用户先处理候选词。
        guard AXIsProcessTrusted() else {
            return await finalizePasteboard(text, generation: generation, reason: .accessibilityNotGranted, target: nil, element: nil)
        }
        if target.composition.requiresManualPaste {
            return await finalizePasteboard(text, generation: generation, reason: .markedText, target: nil, element: nil)
        }
        if method == .accessibility, target.composition.allowsSelectionWrite,
           let element, AccessibilityText.supportsSelectionWrite(element) {
            guard stillFocused(element, in: target) else {
                return await finalizePasteboard(text, generation: generation, reason: .targetChanged, target: nil, element: nil)
            }
            if secureInput() || AccessibilityText.isSecure(element) { return .blocked(reason: .secureInput) }
            guard !Task.isCancelled else { return .blocked(reason: .cancelled) }
            switch AccessibilityText.insertAtSelection(text, into: element) {
            case .success: return .inserted(method: .accessibility)
            case .attributeUnsupported, .notImplemented: break
            default: return .blocked(reason: .deliveryUncertain)
            }
        }
        guard Self.canPostKeystrokes() else {
            return await finalizePasteboard(text, generation: generation, reason: .eventPostingNotGranted, target: nil, element: nil)
        }
        return await finalizePasteboard(text, generation: generation, reason: .targetChanged, target: target, element: element)
    }

    /// 正常退出前先停止接受新请求，再恢复仍由本次写入占有的剪贴板。
    public func finish() async {
        finished = true
        await restorePendingClipboard()
    }

    /// App 可在明确取消此次送达时提前恢复。板已由其他应用改写时只释放快照。
    public func restorePendingClipboard() async {
        cancellationGeneration.withLock { $0 &+= 1 }
        await ClipboardDelivery.shared.restore(pasteboard.name, owner: owner)
    }

    private func finalizePasteboard(_ text: String, generation: Int, reason: FallbackReason,
                                    target: Target?, element: AXUIElement?) async -> Outcome {
        let name = pasteboard.name
        let destination = target.map { PasteDestination(pid: $0.pid, element: element, keyCode: $0.pasteKeyCode) }
        let checks = ClipboardDelivery.Checks(focus: {
            guard name == .general, AXIsProcessTrusted() else { return nil }
            if let focused = AccessibilityText.focusedElement() {
                var pid: pid_t = 0
                let secure = AccessibilityText.isSecure(focused)
                AXUIElementGetPid(focused, &pid)
                return PasteFocus(pid: pid, element: focused, isSecure: secure)
            }
            // 有些应用不暴露焦点元素。这时仍能按当前活跃 PID 送达。
            guard let target, target.isActive else { return nil }
            return PasteFocus(pid: target.pid, element: nil, isSecure: false)
        }, secureInput: secureInput, targetIsActive: { target?.isActive == true }, canPost: Self.canPostKeystrokes,
           post: { KeystrokePoster.postPaste(keyCode: $0.keyCode, to: $0.pid) },
           cancelled: { [cancellationGeneration] in cancellationGeneration.withLock { $0 != generation } })
        return await ClipboardDelivery.shared.send(text, to: name, owner: owner, bundleID: bundleID,
                                                   options: options, reason: reason, destination: destination, checks: checks)
    }

    private func stillFocused(_ element: AXUIElement?, in target: Target) -> Bool {
        guard target.isActive else { return false }
        guard let element else { return true }
        return AccessibilityText.focusedElement(in: target.pid).map { CFEqual(element, $0) } == true
    }

    /// 仅保留旧调试菜单需要的定位元数据。
    public struct FocusReport: Sendable, CustomStringConvertible {
        public var appName: String?
        public var role: String?
        public var selectedTextSettable: Bool
        public var isSecureField: Bool
        public var description: String {
            "应用=\(appName ?? "?") 角色=\(role ?? "?") 可写选中=\(selectedTextSettable) 密码框=\(isSecureField)"
        }
    }

    public func focusReport() -> FocusReport? {
        guard AXIsProcessTrusted(), let element = AccessibilityText.focusedElement() else { return nil }
        let info = AccessibilityText.info(element)
        let name = NSRunningApplication(processIdentifier: info.appPID)?.localizedName
        return FocusReport(appName: name, role: info.role, selectedTextSettable: info.selectedTextSettable,
                           isSecureField: info.isSecure)
    }

    /// 兼容尚未合入的旧调试菜单。目标是否收到文字由专用测试窗口自行确认。
    @available(*, deprecated, message: "送达不读回目标正文，请使用专用测试窗口")
    public func focusedValueContains(_: String) -> Bool? { nil }
}
