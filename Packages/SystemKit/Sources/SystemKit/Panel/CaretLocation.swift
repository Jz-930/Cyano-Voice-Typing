import AppKit
import ApplicationServices
import Foundation
import os

// MARK: - 纯逻辑：光标位置 → 浮窗锚点

/// 浮窗放在哪（给用户的设置项）。
public enum PanelPositionPreference: String, Codable, CaseIterable, Sendable {
    /// 开始录音时取一次文字光标位置，摆在光标下方；取不到时放屏幕底部（默认）。
    case followCaret
    /// 固定在屏幕底部正中、程序坞上方。
    case bottom

    public static let `default` = PanelPositionPreference.followCaret
}

/// 一次取光标位置的结果。
public enum CaretLookup: Equatable, Sendable {
    /// 取到了光标（或选区）的屏幕矩形，全局坐标、原点在主屏左下角（与 NSWindow 一致）。
    case found(CGRect)
    /// 取不到：没有权限、没有焦点元素、对方应用不支持等。
    case unavailable
    /// 对方应用在时限内没有回应。
    case timedOut
}

/// 光标位置到浮窗锚点的选择（纯逻辑，有单元测试）。
public enum CaretPlacement {
    /// 光标矩形的高度上限（点）。超过它多半是整个输入框或整段选区的框，贴着它摆没有意义。
    public static let maximumCaretHeight: CGFloat = 200

    /// 拿不到光标时的固定位置：屏幕底部正中、程序坞上方。不跟鼠标（D17）。
    public static let fallbackAnchor = PanelAnchor.aboveDock()

    /// 按设置和取光标的结果选锚点。
    /// - Parameter screens: 各屏幕的完整框（全局坐标），用来排除不在任何屏幕上的矩形。
    public static func anchor(preference: PanelPositionPreference, lookup: CaretLookup,
                              screens: [CGRect]) -> PanelAnchor
    {
        guard preference == .followCaret, case let .found(rect) = lookup,
              isUsable(rect, screens: screens) else { return fallbackAnchor }
        return .near(rect: rect)
    }

    /// 矩形是否像一个真实的光标框：有高度、不过大、数值有限、落在某块屏幕上。
    /// 一些应用对空选区返回全零的框，也算不可用。
    public static func isUsable(_ rect: CGRect, screens: [CGRect]) -> Bool {
        guard hasUsableDimensions(rect) else { return false }
        // 宽为 0 的光标框用一个 1 点宽的框判断是否在屏幕上（零宽矩形与任何矩形都不相交）。
        let probe = CGRect(x: rect.minX, y: rect.minY, width: max(rect.width, 1), height: rect.height)
        return screens.contains { $0.intersects(probe) }
    }

    static func hasUsableDimensions(_ rect: CGRect) -> Bool {
        guard !rect.isNull, !rect.isInfinite, rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.size.width.isFinite, rect.size.height.isFinite,
              rect.size.height > 0, rect.size.width >= 0, rect.size.height <= maximumCaretHeight
        else { return false }
        return rect.origin != .zero || rect.size.width > 0
    }

    /// 辅助功能坐标（原点在主屏左上角、y 向下）换成全局坐标（原点在主屏左下角、y 向上）。
    public static func globalRect(fromAccessibility rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

// MARK: - 取光标位置

/// 通过辅助功能接口取前台应用焦点元素里文字光标（选区）的屏幕矩形。
///
/// 整体查询受时限约束。后台 AX 调用串行执行，已经超时或取消的查询跳过，
/// 避免对无响应应用不断创建线程并积压请求。
public enum CaretLocator {
    private static let queue = DispatchQueue(label: "com.cyano.voicetyping.caret-lookup", qos: .userInitiated)

    /// 指定进程时只查该进程，便于在隔离测试宿主中验证；默认查当前前台应用。
    @MainActor
    public static func lookup(timeout: Duration = .milliseconds(250), in processIdentifier: pid_t? = nil) async -> CaretLookup {
        guard AXIsProcessTrusted(), let primary = NSScreen.screens.first else { return .unavailable }
        guard let pid = processIdentifier ?? NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            return .unavailable
        }
        let initialScreenFrames = NSScreen.screens.map(\.frame)
        let primaryHeight = primary.frame.height
        let deadline = ContinuousClock.now + timeout
        let seconds = Float(Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18)
        guard seconds > 0, seconds.isFinite else { return .timedOut }

        let state = OSAllocatedUnfairLock(initialState: LookupState.waiting)
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let active = state.withLock { value in
                    guard case .waiting = value else { return false }
                    value = .running(continuation)
                    return true
                }
                guard active else { continuation.resume(returning: .unavailable); return }
                queue.async {
                    guard state.withLock({ if case .running = $0 { true } else { false } }) else { return }
                    guard ContinuousClock.now < deadline else { finish(.timedOut, state: state); return }
                    let rect = queryCaretRect(in: pid, deadline: deadline, timeout: seconds)
                    let outcome = rect.map {
                        CaretLookup.found(CaretPlacement.globalRect(fromAccessibility: $0, primaryScreenHeight: primaryHeight))
                    } ?? .unavailable
                    finish(ContinuousClock.now < deadline ? outcome : .timedOut, state: state)
                }
                // 截止后不等对方应用返回。
                Task.detached {
                    try? await ContinuousClock().sleep(until: deadline)
                    finish(.timedOut, state: state)
                }
            }
        } onCancel: {
            finish(.unavailable, state: state)
        }
        guard initialScreenFrames == NSScreen.screens.map(\.frame) else { return .unavailable }
        if processIdentifier == nil, NSWorkspace.shared.frontmostApplication?.processIdentifier != pid {
            return .unavailable
        }
        return result
    }

    private enum LookupState: Sendable {
        case waiting
        case running(CheckedContinuation<CaretLookup, Never>)
        case finished
    }

    private static func finish(_ result: CaretLookup, state: OSAllocatedUnfairLock<LookupState>) {
        let continuation = state.withLock { value -> CheckedContinuation<CaretLookup, Never>? in
            defer { value = .finished }
            if case let .running(continuation) = value { return continuation }
            return nil
        }
        continuation?.resume(returning: result)
    }

    /// 同步查询；只请求焦点、选区范围和屏幕矩形，不读正文。
    private static func queryCaretRect(in pid: pid_t, deadline: ContinuousClock.Instant, timeout: Float) -> CGRect? {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, timeout)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID(),
              ContinuousClock.now < deadline else { return nil }
        let element = focused as! AXUIElement // 类型已核对
        AXUIElementSetMessagingTimeout(element, timeout)

        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
              let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &range),
              range.location >= 0, range.length >= 0, range.location <= Int.max - range.length,
              ContinuousClock.now < deadline else { return nil }

        // 取选区首端的插入点，避免把长选区的整段矩形当作光标。
        let start = CFRange(location: range.location, length: 0)
        if let rect = bounds(of: start, in: element), CaretPlacement.hasUsableDimensions(rect) { return rect }
        // 一些应用不支持零长范围。只有选区本身能返回可用框时才使用，空选区回到屏幕底部。
        guard range.length > 0, ContinuousClock.now < deadline,
              let rect = bounds(of: range, in: element), CaretPlacement.hasUsableDimensions(rect) else { return nil }
        return rect
    }

    private static func bounds(of range: CFRange, in element: AXUIElement) -> CGRect? {
        var range = range
        guard let param = AXValueCreate(.cfRange, &range) else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, kAXBoundsForRangeParameterizedAttribute as CFString, param, &result) == .success,
            let result, CFGetTypeID(result) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(result as! AXValue, .cgRect, &rect) else { return nil }
        return rect
    }
}
