import SwiftUI

/// 从圆点一侧长出来的玻璃卡片。朝向圆点的那个角是 6，其余 16。
struct HUDCard: View {
    let content: HUDCardContent
    let freshStart: Int
    var copyReason: HUDCopyReason = .standard
    let growsUpward: Bool
    let actions: HUDActions
    var namespace: Namespace.ID?
    /// 省电模式的音量条用：当前音量（0…1）。
    var level: Double = 0

    @ReducedMotion private var reduceMotion
    @Environment(\.voiceUIMotionScale) private var motionScale

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack(alignment: .leading) {
                if let text = textPayload {
                    // 预览和处理中是同一个文字视图：切到处理时文字原地转灰，不重新淡入。
                    PreviewLabel(text: text.text,
                                 freshStart: text.processing ? text.text.count : freshStart,
                                 processing: text.processing)
                        .transition(crossfade)
                } else {
                    switch content {
                    case let .loading(percent):
                        Text(percent.map { Strings.HUD.loading(percent: String($0)) } ?? Strings.HUD.loading)
                            .font(Typography.detail)
                            .monospacedDigit()
                            .foregroundStyle(Palette.HUDInk.secondary)
                            .lineLimit(1)
                            .fixedSize()
                            .transition(crossfade)
                    case .emptyResult:
                        message(title: Strings.HUD.emptyResult, detail: nil, separator: "")
                            .transition(crossfade)
                    case .copied:
                        message(title: Strings.HUD.copied, detail: copyReason.hint, separator: "")
                            .transition(crossfade)
                    case let .failure(failure):
                        message(title: Self.title(for: failure), detail: Self.detail(for: failure), separator: " · ")
                            .transition(crossfade)
                    case .capture:
                        capture.transition(crossfade)
                    case .preview, .processing:
                        recognizing.transition(crossfade)
                    }
                }
            }
            .padding(.vertical, HUDMetrics.cardPaddingV)
            if case let .failure(failure) = content {
                HStack(spacing: 6) {
                    if failure.canRetry {
                        Button(action: actions.retry) {
                            Label(Strings.HUD.retry, systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(HUDPillButtonStyle(kind: .solid))
                    }
                    Button(action: actions.cancel) {
                        Image(systemName: "xmark").accessibilityLabel(Strings.HUD.discard)
                    }
                    .buttonStyle(HUDPillButtonStyle(kind: .ghostIcon))
                    .help(Strings.HUD.discard)
                }
                .transition(crossfade)
            }
        }
        .padding(.horizontal, HUDMetrics.cardPaddingH)
        .frame(minHeight: HUDMetrics.cardHeightOneLine)
        .glassSurface(shape, morph: namespace.map { ("card", $0) })
        .accessibilityElement(children: .contain)
    }

    /// 文字卡片（预览、处理中且有字）的内容；其余情形为 nil。
    private var textPayload: (text: String, processing: Bool)? {
        switch content {
        case let .preview(text): (text, false)
        case let .processing(text) where !text.isEmpty: (text, true)
        default: nil
        }
    }

    private var shape: UnevenRoundedRectangle {
        let r = HUDMetrics.cardCorner, p = HUDMetrics.cardPointerCorner
        return UnevenRoundedRectangle(topLeadingRadius: growsUpward ? r : p,
                                      bottomLeadingRadius: growsUpward ? p : r,
                                      bottomTrailingRadius: r,
                                      topTrailingRadius: r,
                                      style: .continuous)
    }

    /// 省电模式的收音反馈："正在听"加三根音量条。安静时音量条落回最低并停住，"正在听"一直在。
    private var capture: some View {
        HStack(spacing: HUDMetrics.captureSpacing) {
            Text(Strings.HUD.listening)
                .font(Typography.status)
                .foregroundStyle(Palette.HUDInk.primary)
                .lineLimit(1)
                .fixedSize()
            HUDLevelBars(level: level)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Strings.HUD.a11yListeningPowerSaving)
    }

    /// 没有预览就进了处理：给一句"正在识别…"。
    private var recognizing: some View {
        let base = Text(Strings.HUD.recognizing).font(Typography.detail).lineLimit(1).fixedSize()
        return base
            .foregroundStyle(Palette.HUDInk.secondary)
            .overlay { if !reduceMotion { Shimmer { base.foregroundStyle(Palette.accent) } } }
    }

    private func message(title: String, detail: String?, separator: String) -> some View {
        HStack(spacing: 0) {
            Text(title).font(Typography.status).foregroundStyle(Palette.HUDInk.primary)
            if let detail {
                Text(separator + detail).font(Typography.detail).foregroundStyle(Palette.HUDInk.secondary)
            }
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    /// 换状态时卡片内容交叉淡入：180ms，从透明、带 3 的模糊。
    private var crossfade: AnyTransition {
        let fade = HUDMotion.contentCrossfade.animation(scale: motionScale)
        guard !reduceMotion else { return .opacity.animation(fade) }
        return .asymmetric(
            insertion: .modifier(
                active: MaterializeModifier(scale: 1, blur: HUDMotion.contentCrossfadeBlur, opacity: 0, anchor: .leading),
                identity: MaterializeModifier(scale: 1, blur: 0, opacity: 1, anchor: .leading)
            ).animation(fade),
            removal: .opacity.animation(.easeOut(duration: 0.08 / max(motionScale, 0.01)))
        )
    }

    /// 有具体原因就显示具体原因，没有才用这一类失败的默认说法。
    static func title(for failure: HUDFailure) -> String {
        if let title = failure.title, !title.isEmpty { return title }
        return title(for: failure.reason)
    }

    static func title(for reason: HUDFailureReason) -> String {
        switch reason {
        case .recognitionFailed: Strings.HUD.recognitionFailed
        case .microphoneInterrupted: Strings.HUD.microphoneInterrupted
        case .microphoneUnavailable: Strings.HUD.microphoneUnavailable
        case .modelUnavailable: Strings.HUD.modelUnavailable
        case let .other(title): title
        }
    }

    static func detail(for failure: HUDFailure) -> String? {
        if let seconds = failure.retainedSeconds {
            return Strings.HUD.recordingKept(duration: HUDText.duration(seconds: seconds))
        }
        return failure.canRetry ? Strings.HUD.recordingKept : nil
    }
}

/// 浮窗里的按钮：胶囊，深色底浅字；不用彩色。
struct HUDPillButtonStyle: ButtonStyle {
    enum Kind { case solid, ghostIcon }
    let kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        PillBody(kind: kind, configuration: configuration)
    }

    struct PillBody: View {
        let kind: Kind
        let configuration: Configuration
        @State private var hovering = false
        @ReducedMotion private var reduceMotion

        var body: some View {
            configuration.label
                .labelStyle(TightLabelStyle())
                .font(kind == .solid ? Typography.button : .system(size: 11, weight: .semibold))
                .foregroundStyle(kind == .solid ? AnyShapeStyle(Palette.onButton) : AnyShapeStyle(Palette.HUDInk.secondary))
                .padding(.horizontal, kind == .solid ? HUDMetrics.buttonPaddingH : 0)
                .frame(minWidth: kind == .ghostIcon ? HUDMetrics.buttonHeight : nil, minHeight: HUDMetrics.buttonHeight)
                .background(kind == .solid ? AnyShapeStyle(Palette.button) : AnyShapeStyle(Palette.HUDInk.control), in: Capsule())
                .overlay(Capsule().fill(.white.opacity(hovering ? 0.12 : 0)))
                .contentShape(Capsule())
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
                .opacity(configuration.isPressed ? 0.8 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

/// 图标和字挨得近一点的标签样式。
private struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 11, weight: .semibold))
            configuration.title
        }
    }
}

/// 省电模式的音量条：三根细胶囊，跟着真实音量分档升降。
///
/// 只在档位变了时动：说话时跟手弹到新高度、亮成墨绿；声音停了慢慢落回最低、转灰，然后停住不再重绘。
struct HUDLevelBars: View {
    let level: Double
    @ReducedMotion private var reduceMotion
    @Environment(\.voiceUIMotionScale) private var motionScale

    var body: some View {
        let steps = HUDLevel.barLevels(level)
        let quiet = steps.allSatisfy { $0 == 0 }
        HStack(alignment: .center, spacing: HUDMetrics.barSpacing) {
            ForEach(steps.indices, id: \.self) { i in
                Capsule()
                    .fill(steps[i] > 0 ? Palette.accent : Palette.HUDInk.tertiary)
                    .frame(width: HUDMetrics.barWidth, height: Self.height(step: steps[i]))
            }
        }
        .frame(height: HUDMetrics.barMaxHeight)
        .animation(reduceMotion ? nil : quiet ? HUDMotion.levelSettle.animation(scale: motionScale) : HUDMotion.levelFollow,
                   value: steps)
        .accessibilityHidden(true)
    }

    /// 某一档的高度：0 档是最低的 4，满档 14。
    static func height(step: Int) -> CGFloat {
        let t = CGFloat(min(max(step, 0), HUDLevel.barSteps)) / CGFloat(HUDLevel.barSteps)
        return HUDMetrics.barMinHeight + (HUDMetrics.barMaxHeight - HUDMetrics.barMinHeight) * t
    }
}
