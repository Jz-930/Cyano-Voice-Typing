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

    private struct Lease {
        var snapshot: PasteboardSnapshot
        var changeCount: Int
        var automatic: Bool
        var deadline: ContinuousClock.Instant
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
    private var pending: Lease?
    private var restoration: Task<Void, Never>?
    private var finished = false
    private var cancellationGeneration = 0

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

        let generation = cancellationGeneration
        let target = method == .clipboardOnly && pasteboard.name != .general ? nil : await Target.current()
        let element = if let target, AXIsProcessTrusted(), pasteboard.name == .general {
            AccessibilityText.focusedElement(in: target.pid)
        } else { nil as AXUIElement? }
        // 前一次自动粘贴等待目标读取时，后续请求顺延，避免把两次粘贴都变成后一次文字。
        while let lease = pending, lease.automatic, lease.deadline > .now, owns(lease) {
            do { try await ContinuousClock().sleep(until: lease.deadline) }
            catch { return .blocked(reason: .cancelled) }
        }
        guard generation == cancellationGeneration, !Task.isCancelled else { return .blocked(reason: .cancelled) }
        if secureInput() { return .blocked(reason: .secureInput) }

        if let element, AccessibilityText.isSecure(element) { return .blocked(reason: .secureInput) }

        if method == .clipboardOnly || pasteboard.name != .general {
            return finalizePasteboard(text, reason: .requested, target: nil, element: nil)
        }
        guard let target, target.isActive else {
            return finalizePasteboard(text, reason: .targetChanged, target: nil, element: nil)
        }
        // NSTextInputClient 的组字信息只对本进程的控件可用。输入法启用时让用户先处理候选词。
        guard AXIsProcessTrusted() else {
            return finalizePasteboard(text, reason: .accessibilityNotGranted, target: nil, element: nil)
        }
        if target.composition.requiresManualPaste {
            return finalizePasteboard(text, reason: .markedText, target: nil, element: nil)
        }
        if method == .accessibility, target.composition.allowsSelectionWrite,
           let element, AccessibilityText.supportsSelectionWrite(element) {
            guard stillFocused(element, in: target) else {
                return finalizePasteboard(text, reason: .targetChanged, target: nil, element: nil)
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
            return finalizePasteboard(text, reason: .eventPostingNotGranted, target: nil, element: nil)
        }
        return finalizePasteboard(text, reason: .targetChanged, target: target, element: element)
    }

    /// 正常退出前先停止接受新请求，再恢复仍由本次写入占有的剪贴板。
    public func finish() {
        finished = true
        restorePendingClipboard()
    }

    /// App 可在明确取消此次送达时提前恢复。板已由其他应用改写时只释放快照。
    public func restorePendingClipboard() {
        cancellationGeneration &+= 1
        restoreLease()
    }

    private func restoreLease() {
        restoration?.cancel()
        restoration = nil
        guard let lease = pending else { return }
        pending = nil
        if owns(lease), !lease.snapshot.restore(to: pasteboard, ifChangeCount: lease.changeCount) {
            Log.insert.error("剪贴板恢复未完成")
        }
    }

    private func finalizePasteboard(_ text: String, reason: FallbackReason, target: Target?,
                                    element: AXUIElement?) -> Outcome {
        let expected = pasteboard.changeCount
        let snapshot: PasteboardSnapshot?
        if let pending, pending.changeCount == expected {
            snapshot = pending.snapshot
        } else {
            snapshot = PasteboardSnapshot.captureAll(from: pasteboard)
        }
        guard let snapshot else { return .blocked(reason: .clipboardUnavailable) }

        var fallback = reason
        var destination = target
        if let target, !stillFocused(element, in: target) { destination = nil }
        if secureInput() { return .blocked(reason: .secureInput) }
        // AX 密码框可能不会同时打开安全键盘输入。写板前再检查当前控件。
        if pasteboard.name == .general, AXIsProcessTrusted(),
           let focused = AccessibilityText.focusedElement(), AccessibilityText.isSecure(focused) {
            return .blocked(reason: .secureInput)
        }
        if secureInput() { return .blocked(reason: .secureInput) }
        guard !Task.isCancelled else { return .blocked(reason: .cancelled) }
        if destination != nil && !Self.canPostKeystrokes() {
            destination = nil
            fallback = .eventPostingNotGranted
        }

        let change: Int
        switch PasteboardMarkers.writeText(text, to: pasteboard, sourceBundleID: bundleID, replacing: expected) {
        case let .written(value): change = value
        case let .failed(value):
            snapshot.restore(to: pasteboard, ifChangeCount: value)
            return .blocked(reason: .clipboardUnavailable)
        case .changed: return .blocked(reason: .clipboardUnavailable)
        }

        let automatic: Bool
        if let destination, destination.isActive, pasteboard.changeCount == change, !secureInput() {
            automatic = KeystrokePoster.postPaste(keyCode: destination.pasteKeyCode, to: destination.pid)
            if !automatic { fallback = .eventCreationFailed }
        } else {
            automatic = false
        }
        let duration = automatic ? options.restoreDelay : options.manualPasteDuration
        let deadline = ContinuousClock.now + min(max(duration, .zero), .seconds(30))
        pending = Lease(snapshot: snapshot, changeCount: change, automatic: automatic, deadline: deadline)
        if secureInput() {
            restoreLease()
            return automatic ? .inserted(method: .paste) : .blocked(reason: .secureInput)
        }
        if !automatic, pasteboard.changeCount != change {
            restoreLease()
            return .blocked(reason: .clipboardUnavailable)
        }
        restoration?.cancel()
        restoration = Task { [weak self] in
            do { try await ContinuousClock().sleep(until: deadline) }
            catch { return }
            await self?.restore(expected: change)
        }
        return automatic ? .inserted(method: .paste) : .copiedToClipboard(reason: fallback)
    }

    private func owns(_ lease: Lease) -> Bool { pasteboard.changeCount == lease.changeCount }

    private func stillFocused(_ element: AXUIElement?, in target: Target) -> Bool {
        guard target.isActive else { return false }
        guard let element else { return true }
        return AccessibilityText.focusedElement(in: target.pid).map { CFEqual(element, $0) } == true
    }

    private func restore(expected: Int) {
        guard pending?.changeCount == expected else { return }
        restoreLease()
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
