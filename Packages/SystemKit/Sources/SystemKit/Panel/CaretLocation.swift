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
        guard !rect.isNull, !rect.isInfinite,
              rect.origin.x.isFinite, rect.origin.y.isFinite, rect.width.isFinite, rect.height.isFinite,
              rect.height > 0, rect.width >= 0, rect.height <= maximumCaretHeight
        else { return false }
        if rect.origin == .zero, rect.width == 0 { return false }
        // 宽为 0 的光标框用一个 1 点宽的框判断是否在屏幕上（零宽矩形与任何矩形都不相交）。
        let probe = CGRect(x: rect.minX, y: rect.minY, width: max(rect.width, 1), height: rect.height)
        return screens.contains { $0.intersects(probe) }
    }

    /// 辅助功能坐标（原点在主屏左上角、y 向下）换成全局坐标（原点在主屏左下角、y 向上）。
    public static func globalRect(fromAccessibility rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

// MARK: - 取光标位置

/// 通过辅助功能接口取前台应用焦点元素里文字光标（选区）的屏幕矩形。
///
/// 查询在后台线程做，单次跨进程调用的超时压到 `timeout`，整体也按 `timeout` 截止；
/// 截止时直接返回 `.timedOut`，后台那次调用自己结束后结果丢弃。不抛错、不卡主线程。
// TODO(实现方): 各应用取光标位置的兼容性实测见交接说明《交给实现方的活》；
//   Electron、终端、部分网页输入框可能只给零框或不给，可考虑退到焦点元素自身的框（kAXPosition/kAXSize）。
public enum CaretLocator {
    @MainActor
    public static func lookup(timeout: Duration = .milliseconds(250)) async -> CaretLookup {
        guard AXIsProcessTrusted() else { return .unavailable }
        // 主屏高度用于坐标换算，在主线程取。
        guard let primaryHeight = NSScreen.screens.first?.frame.height else { return .unavailable }
        let seconds = Float(Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18)

        let resumed = OSAllocatedUnfairLock(initialState: false)
        return await withCheckedContinuation { (continuation: CheckedContinuation<CaretLookup, Never>) in
            @Sendable func finish(_ result: CaretLookup) {
                let first = resumed.withLock { done in
                    defer { done = true }
                    return !done
                }
                if first { continuation.resume(returning: result) }
            }
            Thread.detachNewThread {
                let rect = queryCaretRect(messagingTimeout: seconds)
                finish(rect.map { .found(CaretPlacement.globalRect(fromAccessibility: $0, primaryScreenHeight: primaryHeight)) }
                    ?? .unavailable)
            }
            Task.detached {
                try? await Task.sleep(for: timeout)
                finish(.timedOut)
            }
        }
    }

    /// 同步查询，返回辅助功能坐标下的矩形。会阻塞，只在后台线程调用。
    nonisolated static func queryCaretRect(messagingTimeout: Float) -> CGRect? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, messagingTimeout)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement // 类型已核对
        AXUIElementSetMessagingTimeout(element, messagingTimeout)

        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
              let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &range) else { return nil }

        if let rect = bounds(of: range, in: element), rect.height > 0 { return rect }
        // 空选区时不少应用给零框：改问光标前一个字的框，取它的右边缘当光标。
        guard range.length == 0, range.location > 0,
              let previous = bounds(of: CFRange(location: range.location - 1, length: 1), in: element),
              previous.height > 0 else { return nil }
        return CGRect(x: previous.maxX, y: previous.minY, width: 0, height: previous.height)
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
