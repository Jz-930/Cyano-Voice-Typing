import SwiftUI

/// 玻璃圆点：直径 30，里面是一个很小的状态图形。
struct HUDDot: View {
    let glyph: HUDGlyph
    let level: Double
    /// 省电模式的麦克风：设备是否已真正开始收音。
    var captureStarted = true
    var namespace: Namespace.ID?

    @ReducedMotion private var reduceMotion
    @Environment(\.voiceUIMotionScale) private var motionScale

    var body: some View {
        ZStack {
            switch glyph {
            case .loadingRing:
                LoadingRing().transition(swap)
            case .listeningRing:
                // 先分档：档位不变就不动；落回 0 档时慢慢落定再停住。
                let ringLevel = HUDLevel.ringLevel(level)
                ListeningRing(level: ringLevel)
                    .animation(reduceMotion ? nil : ringLevel == 0 ? HUDMotion.levelSettle.animation(scale: motionScale) : HUDMotion.levelFollow,
                               value: ringLevel)
                    .transition(swap)
            case .microphone:
                symbol("microphone")
                    .foregroundStyle(captureStarted ? Palette.HUDInk.primary : Palette.HUDInk.tertiary)
                    .animation(HUDMotion.captureStart.animation(scale: motionScale), value: captureStarted)
                    .transition(swap)
            case .spinner:
                SpinnerArc().transition(swap)
            case .check:
                symbol("checkmark", weight: .bold).foregroundStyle(Palette.accent).transition(pop)
            case .clipboard:
                symbol("list.clipboard").foregroundStyle(Palette.HUDInk.secondary).transition(swap)
            case .alert:
                symbol("exclamationmark.circle").foregroundStyle(Palette.HUDInk.secondary).transition(swap)
            case .micOff:
                symbol("microphone.slash").foregroundStyle(Palette.HUDInk.secondary).transition(swap)
            }
        }
        .frame(width: HUDMetrics.dotDiameter, height: HUDMetrics.dotDiameter)
        .glassSurface(Circle(), morph: namespace.map { ("dot", $0) })
        .accessibilityHidden(true)
    }

    private func symbol(_ name: String, weight: Font.Weight = .medium) -> some View {
        Image(systemName: name).font(.system(size: 14, weight: weight))
    }

    /// 图形互换：同一位置交叉淡入，带一点缩放和模糊；跟随外层这次衔接的时长和曲线。
    private var swap: AnyTransition {
        reduceMotion ? .opacity : .modifier(
            active: MaterializeModifier(scale: 0.6, blur: HUDMotion.contentCrossfadeBlur, opacity: 0, anchor: .center),
            identity: MaterializeModifier(scale: 1, blur: 0, opacity: 1, anchor: .center)
        )
    }

    /// 对勾弹出：从 0.5 倍，300ms 过冲。
    private var pop: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .modifier(
                active: MaterializeModifier(scale: HUDMotion.checkPopScale, blur: 0, opacity: 0, anchor: .center),
                identity: MaterializeModifier(scale: 1, blur: 0, opacity: 1, anchor: .center)
            ).animation(HUDMotion.checkPop.animation(scale: motionScale)),
            removal: .opacity
        )
    }
}

/// 缩放、模糊、透明度一起变的过渡用修饰器。
struct MaterializeModifier: ViewModifier {
    var scale: CGFloat
    var blur: CGFloat
    var opacity: Double
    var anchor: UnitPoint

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale, anchor: anchor)
            .blur(radius: blur)
            .opacity(opacity)
    }
}

// MARK: - 圆点里的图形

/// 加载中：灰色虚线环，2.4 秒一圈。
private struct LoadingRing: View {
    @ReducedMotion private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: HUDFrameLoop.loadingSpin.minimumInterval, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Circle()
                .inset(by: HUDMetrics.ringLineWidth / 2)
                .stroke(Palette.HUDInk.tertiary, style: StrokeStyle(lineWidth: HUDMetrics.ringLineWidth, dash: [3.2, 2.56]))
                .frame(width: HUDMetrics.ringDiameter, height: HUDMetrics.ringDiameter)
                .rotationEffect(.degrees(reduceMotion ? 0 : t / HUDMotion.loadingSpinPeriod * 360))
        }
    }
}

/// 聆听：墨绿细环。安静时静止在 0.1.1 呼吸的中间样子；有声音时随音量放大、线变粗。墨绿只用在这种小图形上。
///
/// 0.2 起不再逐帧重绘：外形只由（分好档的）音量决定，音量档位变了才由外层动画补间过去，安静时一帧都不画。
private struct ListeningRing: View, @MainActor Animatable {
    var level: Double
    @ReducedMotion private var reduceMotion

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    var body: some View {
        let shape = Self.shape(level: level, reduceMotion: reduceMotion)
        Circle()
            .inset(by: shape.lineWidth / 2)
            .stroke(Palette.accent, lineWidth: shape.lineWidth)
            .frame(width: HUDMetrics.ringDiameter, height: HUDMetrics.ringDiameter)
            .scaleEffect(shape.scale)
            .opacity(shape.opacity)
    }

    /// 细环在某个音量下的样子。安静（音量 0）停在安静的样子；音量上来后改由音量决定。
    static func shape(level: Double, reduceMotion: Bool) -> (scale: CGFloat, lineWidth: CGFloat, opacity: Double) {
        HUDRingShape.at(level: level, reduceMotion: reduceMotion)
    }
}

/// 细环外形的算法，拿出来单测。
enum HUDRingShape {
    static func at(level: Double, reduceMotion: Bool) -> (scale: CGFloat, lineWidth: CGFloat, opacity: Double) {
        let level = min(max(level, 0), 1)
        if reduceMotion {
            // 保留很小幅度的音量反馈，让人知道在收音。
            return (0.95 + 0.12 * level, HUDMetrics.ringLineWidth, 1)
        }
        let talkScale = HUDMotion.talkMinScale + (HUDMotion.talkMaxScale - HUDMotion.talkMinScale) * level
        let k = min(1, level * 5) // 音量到 0.2 就完全由音量说了算（和 0.1.1 一样）
        let scale = HUDMotion.quietRingScale * (1 - k) + talkScale * k
        let opacity = HUDMotion.quietRingOpacity * (1 - k) + k
        let lineWidth = HUDMetrics.ringLineWidth + (HUDMotion.talkMaxLineWidth - HUDMetrics.ringLineWidth) * level
        return (scale, lineWidth, opacity)
    }
}

/// 处理中：墨绿旋转弧，0.8 秒一圈。"减弱动态效果"下照转——它是进度指示，不是装饰。
private struct SpinnerArc: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: HUDFrameLoop.processingSpin.minimumInterval)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Circle()
                .inset(by: HUDMetrics.arcLineWidth / 2)
                .trim(from: 0, to: HUDMetrics.arcFraction)
                .stroke(Palette.accent, style: StrokeStyle(lineWidth: HUDMetrics.arcLineWidth, lineCap: .round))
                .frame(width: HUDMetrics.arcDiameter + HUDMetrics.arcLineWidth, height: HUDMetrics.arcDiameter + HUDMetrics.arcLineWidth)
                .rotationEffect(.degrees(t / HUDMotion.arcSpinPeriod * 360))
        }
    }
}
