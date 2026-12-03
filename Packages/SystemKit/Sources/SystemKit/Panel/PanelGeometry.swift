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

// MARK: - 摄像头开孔（"岛"）

/// 浮窗的两种摆放方式。
public enum PanelPlacementMode: String, Codable, Sendable {
    /// 贴在有摄像头开孔的屏幕顶部正中，和开孔融为一体。
    case island
    /// 程序坞上方的悬浮胶囊，可拖动并记住位置；用于没有开孔的屏幕。
    case capsule
}

/// 一块屏幕上的摄像头开孔。
public struct NotchInfo: Equatable, Sendable {
    public var screenID: String
    /// 开孔矩形，全局坐标（原点在主屏左下角）。
    public var rect: CGRect
    /// 整块屏幕的框，全局坐标。
    public var screenFrame: CGRect

    public init(screenID: String, rect: CGRect, screenFrame: CGRect) {
        self.screenID = screenID
        self.rect = rect
        self.screenFrame = screenFrame
    }
}

public enum NotchGeometry {
    /// 由屏幕框、顶部安全区高度和开孔两侧辅助区域的宽度算出开孔矩形。没有开孔时返回 nil。
    /// 只用两侧区域的宽度，不依赖它们的坐标口径（屏幕局部还是全局）。
    public static func notchRect(screenFrame: CGRect, safeAreaTop: CGFloat,
                                 leftAreaWidth: CGFloat?, rightAreaWidth: CGFloat?) -> CGRect?
    {
        guard safeAreaTop > 0, let l = leftAreaWidth, let r = rightAreaWidth else { return nil }
        let width = screenFrame.width - l - r
        guard width > 0 else { return nil }
        return CGRect(x: screenFrame.minX + l, y: screenFrame.maxY - safeAreaTop, width: width, height: safeAreaTop)
    }

    /// 岛窗口的框：顶边贴屏幕顶边，水平中心对准开孔中心；宽度不小于开孔宽度，并挪回屏幕内。
    public static func islandFrame(contentSize: CGSize, notch: NotchInfo) -> CGRect {
        let width = min(max(contentSize.width, notch.rect.width), notch.screenFrame.width)
        let height = max(contentSize.height, notch.rect.height)
        var x = notch.rect.midX - width / 2
        x = min(max(x, notch.screenFrame.minX), notch.screenFrame.maxX - width)
        return CGRect(x: x, y: notch.screenFrame.maxY - height, width: width, height: height).integral
    }
}
