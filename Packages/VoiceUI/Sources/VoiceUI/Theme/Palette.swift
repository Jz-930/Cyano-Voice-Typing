import AppKit
import SwiftUI

/// 颜色集中定义。取值照 `Design/logo/README.md` 第 2 节和 `Design/samples/c/?part=spec`，不在别处写色值。
///
/// 黑白灰为主，墨绿只做小面积点睛：声波环、对勾、选中态、进度。不要用它铺大面积底色。
public enum Palette {
    /// 点睛色：浅色墨绿 #2D5350，深色浅墨绿 #87B5AF。
    public static let accent = dynamic(light: 0x2D5350, dark: 0x87B5AF)
    /// 点睛色的淡底（选中行、进度槽上的高亮）。
    public static let accentSoft = dynamic(light: 0x2D5350, lightAlpha: 0.12, dark: 0x87B5AF, darkAlpha: 0.16)
    /// 点睛色上面的文字：浅色用白，深色用暗底色。
    public static let onAccent = dynamic(light: 0xFFFFFF, dark: 0x1E2324)

    /// 正文：标题灰 / 暗色文字。
    public static let ink = dynamic(light: 0x303638, dark: 0xE8ECEC)
    /// 次要文字：标签灰；深色版由辅助灰提亮（D300 自定，保证深色玻璃上可读）。
    public static let ink2 = dynamic(light: 0x687277, dark: 0xA3ABAE)
    /// 弱化：浅色自定 / 辅助灰。
    public static let ink3 = dynamic(light: 0x9AA2A6, dark: 0x788084)

    /// 页面底色：浅灰底 / 暗底。
    public static let page = dynamic(light: 0xF3F4F4, dark: 0x1E2324)
    /// 卡片底色。也是"降低透明度"时玻璃的替代底色。
    public static let card = dynamic(light: 0xFFFFFF, dark: 0x262C2D)
    /// 分隔线。
    public static let separator = dynamic(light: 0x303638, lightAlpha: 0.10, dark: 0xE8ECEC, darkAlpha: 0.10)
    /// 控件底（弱）。
    public static let control = dynamic(light: 0x303638, lightAlpha: 0.06, dark: 0xE8ECEC, darkAlpha: 0.08)
    /// 控件底（强）：幽灵按钮、键帽槽。
    public static let controlStrong = dynamic(light: 0x303638, lightAlpha: 0.12, dark: 0xE8ECEC, darkAlpha: 0.15)

    /// 浮窗里的实心按钮：深色底浅字，不用彩色。
    public static let button = dynamic(light: 0x303638, dark: 0xE8ECEC)
    public static let onButton = dynamic(light: 0xFFFFFF, dark: 0x1E2324)

    /// 实底表面的描边（"降低透明度"时代替玻璃的边缘高光）。
    public static let surfaceEdge = dynamic(light: 0x000000, lightAlpha: 0.10, dark: 0xFFFFFF, darkAlpha: 0.14)

    // MARK: - 构造

    /// 随外观变化的颜色。
    static func dynamic(light: UInt32, lightAlpha: Double = 1, dark: UInt32, darkAlpha: Double = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return isDark ? NSColor(hex: dark, alpha: darkAlpha) : NSColor(hex: light, alpha: lightAlpha)
        })
    }
}

extension NSColor {
    /// 0xRRGGBB，sRGB。
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}
