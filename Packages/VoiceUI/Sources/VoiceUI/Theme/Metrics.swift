import CoreGraphics
import SwiftUI

/// 浮窗的尺寸、圆角、字号。取值照 `Design/samples/c/?part=spec`《尺寸与圆角》《字号》。
public enum HUDMetrics {
    /// 圆点直径。
    public static let dotDiameter: CGFloat = 30
    /// 圆点里细环的直径和线宽。
    public static let ringDiameter: CGFloat = 13
    public static let ringLineWidth: CGFloat = 2
    /// 处理中的旋转弧：直径 15（半径 7.5）、线宽 2.4、弧长占整圈约 36%。
    public static let arcDiameter: CGFloat = 15
    public static let arcLineWidth: CGFloat = 2.4
    public static let arcFraction: CGFloat = 0.36

    /// 省电模式的音量条：三根，宽 3、间距 2.5，最低 4（安静时停在这里）、最高 14。
    public static let barWidth: CGFloat = 3
    public static let barSpacing: CGFloat = 2.5
    public static let barMinHeight: CGFloat = 4
    public static let barMaxHeight: CGFloat = 14
    /// "正在听"和音量条之间的距离。
    public static let captureSpacing: CGFloat = 8

    /// 圆点与卡片的间距。
    public static let dotCardSpacing: CGFloat = 6
    /// 卡片高：一行 36，两行 59。
    public static let cardHeightOneLine: CGFloat = 36
    public static let cardHeightTwoLines: CGFloat = 59
    /// 卡片最宽 420（含左右内边距）。
    public static let cardMaxWidth: CGFloat = 420
    public static let cardPaddingH: CGFloat = 12
    public static let cardPaddingV: CGFloat = 6.5
    /// 卡片圆角：朝向圆点的那个角 6，其余 16，像从圆点里冒出。
    public static let cardCorner: CGFloat = 16
    public static let cardPointerCorner: CGFloat = 6

    /// 预览文字 17 pt / 行高 23，最多两行；两行时文字区宽 380。
    public static let previewFontSize: CGFloat = 17
    public static let previewLineHeight: CGFloat = 23
    public static let previewMaxLines = 2
    public static let previewMaxTextWidth: CGFloat = 380
    /// 超过两行时，最早一行从上沿淡出的渐变高度。
    public static let previewFadeHeight: CGFloat = 14

    /// 状态文字、辅助说明、按钮：13 pt。
    public static let statusFontSize: CGFloat = 13
    /// 浮窗按钮（胶囊）：高 27（13 pt 字加上下各 7）、左右 12；只有图标的按钮是 27 的圆。
    public static let buttonHeight: CGFloat = 27
    public static let buttonPaddingH: CGFloat = 12

    /// 跟随光标时，浮窗在光标框下方（或上方）留的空。
    public static let caretGap: CGFloat = 6
    /// 固定位置时离程序坞的距离（与 SystemKit `PanelAnchor.aboveDock` 的默认值一致）。
    public static let dockGap: CGFloat = 48

    /// 画布四周留给阴影和弹性过冲的空。
    public static let canvasMargin: CGFloat = 18
    /// 浮窗画布的固定尺寸：窗口用这个尺寸，内容在里面按 `HUDPlacement` 对齐，状态变化时窗口不用改大小。
    public static let canvasSize = CGSize(
        width: canvasMargin * 2 + dotDiameter + dotCardSpacing + cardMaxWidth,
        height: canvasMargin * 2 + cardHeightTwoLines
    )
}

/// 字号集中定义。
public enum Typography {
    /// 预览文字：17 pt 常规。
    public static let preview = Font.system(size: HUDMetrics.previewFontSize, weight: .regular)
    /// 状态文字：13 pt 中等（"已复制""识别失败"）。
    public static let status = Font.system(size: HUDMetrics.statusFontSize, weight: .medium)
    /// 辅助说明：13 pt 常规，配次要文字色。
    public static let detail = Font.system(size: HUDMetrics.statusFontSize, weight: .regular)
    /// 浮窗按钮：13 pt 中等。
    public static let button = Font.system(size: HUDMetrics.statusFontSize, weight: .medium)
    /// 设置与引导里的小字说明。
    public static let caption = Font.system(size: 11.5)
}
