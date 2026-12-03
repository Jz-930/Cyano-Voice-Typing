import SwiftUI

/// 一段动效的时长和曲线（三次贝塞尔的两个控制点，和 CSS `cubic-bezier` 同一种写法）。
public struct MotionSpec: Equatable, Sendable {
    public var duration: Double
    public var c1x: Double, c1y: Double, c2x: Double, c2y: Double

    public init(_ duration: Double, _ c1x: Double, _ c1y: Double, _ c2x: Double, _ c2y: Double) {
        self.duration = duration
        self.c1x = c1x; self.c1y = c1y; self.c2x = c2x; self.c2y = c2y
    }

    /// CSS 的 `ease-out`。
    public static func easeOut(_ duration: Double) -> MotionSpec { MotionSpec(duration, 0, 0, 0.58, 1) }

    /// 是否带过冲（控制点纵坐标超出 0…1）。
    public var overshoots: Bool { c1y > 1 || c2y > 1 || c1y < 0 || c2y < 0 }

    /// - Parameter scale: 速度倍数，演示里放慢看动效用；1 为原速。
    public func animation(scale: Double = 1) -> Animation {
        Animation.timingCurve(c1x, c1y, c2x, c2y, duration: duration).speed(max(scale, 0.01))
    }
}

/// 浮窗每一次状态衔接的时长和曲线。取值照 `Design/samples/c/?part=spec`《状态衔接动效》，一行对一条。
public enum HUDMotion {
    /// 出现（按下快捷键）：圆点从 0.3 倍弹出，原点在光标处。
    public static let appear = MotionSpec(0.34, 0.34, 1.56, 0.64, 1)
    public static let appearScale: CGFloat = 0.3
    /// 加载 → 聆听：虚线环停转、变成墨绿实线环；"加载中"卡片缩回圆点。
    public static let modelReady = MotionSpec.easeOut(0.18)
    /// 无字 → 有字；出错 / 麦克风中断同此：卡片从圆点一侧长出（0.5→1、去模糊）。
    public static let cardGrow = MotionSpec(0.26, 0.34, 1.3, 0.64, 1)
    public static let cardGrowScale: CGFloat = 0.5
    public static let cardGrowBlur: CGFloat = 4
    /// 每出一个字：字立刻上屏，只做 140ms 透明度（从 0.25 起）。
    public static let freshText = MotionSpec.easeOut(0.14)
    public static let freshTextStartOpacity: Double = 0.25
    /// 一行 → 两行、卡片换内容时外形过渡：240ms 弹性。
    public static let cardResize = MotionSpec(0.24, 0.34, 1.3, 0.64, 1)
    /// 同一行里出新字时卡片宽度跟上：140ms，略带一点过冲。
    /// 规格表写的是 240ms，样张的实际代码是 70ms；真机上 240ms 会让字明显先于卡片边缘出来，取中间值保证跟手。
    public static let textFollow = MotionSpec(0.14, 0.3, 1.15, 0.5, 1)
    /// 一出现就带卡片时，卡片比圆点晚这么久再长出。
    public static let appearCardDelay: Double = 0.09
    /// 聆听 → 处理：细环换成旋转弧，文字转灰、光带扫过。
    public static let toProcessing = MotionSpec.easeOut(0.18)
    /// 处理 → 完成：卡片缩回圆点并淡出，圆点里对勾弹出。
    public static let toDone = MotionSpec(0.24, 0.34, 1.3, 0.64, 1)
    /// 卡片缩回圆点：缩到 0.4 倍、淡出、带 3 的模糊。
    public static let cardRetract = MotionSpec(0.22, 0.4, 0, 1, 1)
    public static let cardRetractScale: CGFloat = 0.4
    public static let cardRetractBlur: CGFloat = 3
    /// 对勾弹出：从 0.5 倍。
    public static let checkPop = MotionSpec(0.30, 0.2, 1.4, 0.4, 1)
    public static let checkPopScale: CGFloat = 0.5
    /// 完成 → 消失：停 600ms 后圆点缩到 0.4 倍淡出。
    public static let doneHold: Double = 0.6
    public static let leave = MotionSpec(0.22, 0.4, 0, 1, 1)
    public static let leaveScale: CGFloat = 0.4
    /// 换状态时卡片内容交叉淡入：从透明、带 3 的模糊。
    public static let contentCrossfade = MotionSpec.easeOut(0.18)
    public static let contentCrossfadeBlur: CGFloat = 3

    /// "已复制"提示停留多久再收起（样张未写，自定；出错不自动消失）。
    public static let copiedHold: Double = 2.4

    // 跟着音量动（0.2 起：只在音量档位变了时动，安静时停住，不再逐帧呼吸）
    /// 安静时细环停在这个样子：0.1.1 呼吸的中间值（当时在 0.8↔1 倍、不透明度 0.7↔1 之间来回）。
    public static let quietRingScale: CGFloat = 0.9
    public static let quietRingOpacity: Double = 0.85
    /// 音量上来时细环、音量条跟手：和 0.1.1 细环同一条弹簧。
    public static let levelFollow = Animation.spring(response: 0.16, dampingFraction: 0.62)
    /// 声音停了：慢慢落回安静的样子再停住，不是一下子掉下去。
    public static let levelSettle = MotionSpec(0.6, 0.25, 0.1, 0.25, 1)
    /// 省电模式的麦克风从"还没开始收音"变成"已在收音"：淡变。
    public static let captureStart = MotionSpec.easeOut(0.2)

    // 循环动效（每种都有刷新率上限，见 `HUDFrameLoop`）
    /// 慢的循环（加载环、光带）每秒最多刷新 30 次。
    public static let slowLoopFrameRate: Double = 30
    /// 快的循环（处理中旋转弧）每秒最多刷新 60 次。
    public static let fastLoopFrameRate: Double = 60
    /// 说话时细环随音量放大到最多 1.25 倍、线宽到 2.5。
    public static let talkMaxScale: CGFloat = 1.25
    public static let talkMinScale: CGFloat = 0.85
    public static let talkMaxLineWidth: CGFloat = 2.5
    /// 加载中虚线环：2.4 秒一圈。
    public static let loadingSpinPeriod: Double = 2.4
    /// 处理中旋转弧：0.8 秒一圈。
    public static let arcSpinPeriod: Double = 0.8
    /// 处理中文字上的光带：1.4 秒扫一遍。
    public static let shimmerPeriod: Double = 1.4

    /// "减弱动态效果"打开时，所有衔接改成这一条：只做透明度，不位移、不缩放、不过冲。
    public static let reduced = MotionSpec.easeOut(0.15)
}
