import CoreGraphics
import Foundation

/// 浮窗位置的保存格式：哪块屏幕、浮窗中心在该屏幕可见区域里的相对位置（0…1）。
/// 用相对位置而不是绝对坐标，换分辨率、换排列后仍落在相近的地方。
public struct PanelPlacement: Codable, Equatable, Sendable {
    public var screenID: String
    public var relativeCenterX: Double
    public var relativeCenterY: Double

    public init(screenID: String, relativeCenterX: Double, relativeCenterY: Double) {
        self.screenID = screenID
        self.relativeCenterX = relativeCenterX
        self.relativeCenterY = relativeCenterY
    }
}

/// 一块屏幕的摘要（与 NSScreen 解耦，便于测试）。
public struct ScreenInfo: Equatable, Sendable {
    public var id: String
    /// 去掉菜单栏和 Dock 之后的区域，全局坐标（原点在主屏左下角）。
    public var visibleFrame: CGRect

    public init(id: String, visibleFrame: CGRect) {
        self.id = id
        self.visibleFrame = visibleFrame
    }
}

/// 浮窗位置计算（纯逻辑）。
public enum PanelGeometry {
    /// 默认位置：屏幕下方居中，中心离可见区域底边约 12%。
    public static let defaultRelativeCenter = CGPoint(x: 0.5, y: 0.12)
    /// 浮窗离可见区域边缘的最小距离。
    public static let margin: CGFloat = 8

    /// 把矩形整体挪进可见区域；比可见区域还大时贴左上。
    public static func clamp(_ rect: CGRect, into visible: CGRect, margin: CGFloat = margin) -> CGRect {
        let area = visible.insetBy(dx: margin, dy: margin)
        var r = rect
        if r.width > area.width { r.origin.x = area.minX } else {
            r.origin.x = min(max(r.minX, area.minX), area.maxX - r.width)
        }
        if r.height > area.height { r.origin.y = area.maxY - r.height } else {
            r.origin.y = min(max(r.minY, area.minY), area.maxY - r.height)
        }
        return r.integral
    }

    /// 由保存的位置算出浮窗框。保存的屏幕不在了就放到 `fallback` 屏幕的默认位置。
    public static func frame(size: CGSize, placement: PanelPlacement?, screens: [ScreenInfo],
                             fallback: ScreenInfo) -> CGRect
    {
        let screen: ScreenInfo
        let rel: CGPoint
        if let placement, let saved = screens.first(where: { $0.id == placement.screenID }) {
            screen = saved
            rel = CGPoint(x: placement.relativeCenterX, y: placement.relativeCenterY)
        } else {
            screen = fallback
            rel = defaultRelativeCenter
        }
        let v = screen.visibleFrame
        let center = CGPoint(x: v.minX + v.width * rel.x, y: v.minY + v.height * rel.y)
        let rect = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                          width: size.width, height: size.height)
        return clamp(rect, into: v)
    }

    /// 由浮窗当前框算出要保存的位置：归到重叠面积最大的屏幕；都不重叠时归到中心最近的屏幕。
    public static func placement(for frame: CGRect, screens: [ScreenInfo]) -> PanelPlacement? {
        guard !screens.isEmpty else { return nil }
        func overlap(_ s: ScreenInfo) -> CGFloat {
            let i = s.visibleFrame.intersection(frame)
            return i.isNull ? 0 : i.width * i.height
        }
        func distance(_ s: ScreenInfo) -> CGFloat {
            hypot(s.visibleFrame.midX - frame.midX, s.visibleFrame.midY - frame.midY)
        }
        let best = screens.max { a, b in
            let oa = overlap(a), ob = overlap(b)
            return oa != ob ? oa < ob : distance(a) > distance(b)
        }!
        let v = best.visibleFrame
        let rx = min(max((frame.midX - v.minX) / v.width, 0), 1)
        let ry = min(max((frame.midY - v.minY) / v.height, 0), 1)
        return PanelPlacement(screenID: best.id, relativeCenterX: rx, relativeCenterY: ry)
    }
}

// MARK: - 锚点

/// 浮窗放在屏幕上的哪个位置。界面线在出三套位置方案（程序坞上方、菜单栏下方正中、跟随文字光标），
/// 宿主只认锚点，不写死位置。
public enum PanelAnchor: Codable, Equatable, Sendable {
    /// 可见区域底部居中，底边离程序坞 `gap` 点（默认）。
    case aboveDock(gap: Double = 48)
    /// 可见区域顶部居中，顶边离菜单栏 `gap` 点。
    case belowMenuBar(gap: Double = 8)
    /// 贴着一个矩形（全局坐标，例如文字光标的框）：优先放在它下方，放不下就放上方；水平居中对准它。
    case near(rect: CGRect, gap: Double = 6)

    public static let `default` = PanelAnchor.aboveDock()
}

extension PanelGeometry {
    /// 由锚点算出浮窗框，并挪回可见区域内。
    /// - Parameter visible: 锚点所在屏幕的可见区域（`near` 用矩形所在的屏幕，其余用鼠标所在的屏幕）。
    public static func frame(size: CGSize, anchor: PanelAnchor, visible: CGRect) -> CGRect {
        var r = CGRect(origin: .zero, size: size)
        switch anchor {
        case let .aboveDock(gap):
            r.origin = CGPoint(x: visible.midX - size.width / 2, y: visible.minY + gap)
        case let .belowMenuBar(gap):
            r.origin = CGPoint(x: visible.midX - size.width / 2, y: visible.maxY - gap - size.height)
        case let .near(rect, gap):
            r.origin.x = rect.midX - size.width / 2
            let below = rect.minY - gap - size.height
            r.origin.y = below >= visible.minY + margin ? below : rect.maxY + gap
        }
        return clamp(r, into: visible)
    }
}
