import SwiftUI

/// 浮窗（方向 C · 光标气泡）：一粒玻璃圆点，需要时从它一侧长出卡片。
///
/// 尺寸恒为 `HUDMetrics.canvasSize`，内容在画布里按 `HUDPlacement` 对齐：跟随光标时贴左上（或左下），
/// 固定位置时水平居中。状态变化只在画布里做动画，窗口不用跟着改大小。
/// 窗口怎么摆见 `HUDLayout.windowFrame`；窗口何时该对鼠标透明见 `HUDPresentation.acceptsMouse`。
public struct HUDView: View {
    private let model: HUDModel

    /// 正在显示的画面。比 `model.state` 晚一步：在 `onChange` 里带着对应的动画换过去。
    @State private var shown: HUDPresentation
    /// 预览文字里从第几个字起是刚出来的。
    @State private var freshStart = 0
    @ReducedMotion private var reduceMotion

    public init(model: HUDModel) {
        self.model = model
        _shown = State(initialValue: HUDPresentation(model.state))
    }

    public var body: some View {
        let target = HUDPresentation(model.state)
        let placement = shown.placement
        ZStack(alignment: Self.alignment(for: placement)) {
            Color.clear
            if shown.isVisible {
                HUDBody(presentation: shown,
                        level: model.state.inputLevel,
                        captureStarted: model.state.captureStarted,
                        freshStart: freshStart,
                        actions: model.actions)
                    .transition(appearTransition(placement))
            }
        }
        .padding(HUDMetrics.canvasMargin)
        .frame(width: HUDMetrics.canvasSize.width, height: HUDMetrics.canvasSize.height)
        .environment(\.voiceUIMotionScale, model.motionScale)
        .onChange(of: target) { _, new in apply(new) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Self.accessibilityLabel(for: shown))
    }

    /// 带着这次衔接对应的时长和曲线换到新画面。
    private func apply(_ new: HUDPresentation) {
        let transition = HUDTransition.between(shown, new)
        if let line = Self.announcement(from: shown, to: new) {
            AccessibilityNotification.Announcement(line).post()
        }
        var newFresh = freshStart
        if case let .preview(text) = new.card {
            let old: String = if case let .preview(was) = shown.card { was } else { "" }
            newFresh = HUDText.freshStart(old: old, new: text)
        }
        guard let motion = transition.motion else {
            freshStart = newFresh
            shown = new
            return
        }
        let spec = reduceMotion ? HUDMotion.reduced : motion
        // 一出现就带卡片时（比如模型还在加载）：圆点先弹出来，卡片晚一拍再从圆点里长出。
        if transition == .appear, new.card != nil, !reduceMotion {
            var dotOnly = new
            dotOnly.card = nil
            withAnimation(spec.animation(scale: model.motionScale)) { shown = dotOnly }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(HUDMotion.appearCardDelay / max(model.motionScale, 0.01)))
                let latest = HUDPresentation(model.state)
                if latest != shown { apply(latest) }
            }
            return
        }
        withAnimation(spec.animation(scale: model.motionScale)) {
            freshStart = newFresh
            shown = new
        }
    }

    /// 出现：从 0.3 倍弹出；消失：缩到 0.4 倍淡出。原点在圆点（也就是光标）那一角。
    private func appearTransition(_ placement: HUDPlacement) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        let anchor = Self.dotAnchor(for: placement)
        return .asymmetric(
            insertion: .scale(scale: HUDMotion.appearScale, anchor: anchor).combined(with: .opacity),
            removal: .scale(scale: HUDMotion.leaveScale, anchor: anchor).combined(with: .opacity)
        )
    }

    /// 内容在画布里的对齐。
    static func alignment(for placement: HUDPlacement) -> Alignment {
        switch placement {
        case .caretBelow: .topLeading
        case .caretAbove: .bottomLeading
        case .aboveDock: .bottom
        }
    }

    /// 出现和消失时缩放的原点：跟随光标时是靠光标的那一角，固定位置时是底边中点。
    static func dotAnchor(for placement: HUDPlacement) -> UnitPoint {
        switch placement {
        case .caretBelow: .topLeading
        case .caretAbove: .bottomLeading
        case .aboveDock: .bottom
        }
    }

    /// 阶段变了时让旁白念一句（出现、加载好、开始处理、送达、出错）。只在圆点里的图形换了时念：
    /// 音量变化、出字、加载进度都不念，免得旁白一直在说话。旁白没开时系统会忽略。
    static func announcement(from old: HUDPresentation, to new: HUDPresentation) -> String? {
        guard new.isVisible, !old.isVisible || old.glyph != new.glyph else { return nil }
        let line = accessibilityLabel(for: new)
        return line.isEmpty ? nil : line
    }

    static func accessibilityLabel(for presentation: HUDPresentation) -> String {
        guard presentation.isVisible else { return "" }
        switch presentation.glyph {
        case .loadingRing: return Strings.HUD.a11yLoading
        case .listeningRing: return Strings.HUD.a11yListening
        case .microphone: return Strings.HUD.a11yListeningPowerSaving
        case .spinner: return Strings.HUD.a11yProcessing
        case .check: return Strings.HUD.a11yTyped
        case .clipboard: return Strings.HUD.copied + presentation.copyReason.hint
        case .alert, .micOff:
            if presentation.card == .emptyResult { return Strings.HUD.emptyResult }
            if case let .failure(failure) = presentation.card { return HUDCard.title(for: failure) }
            return ""
        }
    }
}

/// 圆点加卡片。
struct HUDBody: View {
    let presentation: HUDPresentation
    let level: Double
    var captureStarted = true
    let freshStart: Int
    let actions: HUDActions

    @ReducedMotion private var reduceMotion
    @Environment(\.voiceUIMotionScale) private var motionScale
    @Namespace private var glass

    var body: some View {
        let up = presentation.placement.growsUpward
        GlassEffectContainer(spacing: HUDMetrics.dotCardSpacing) {
            HStack(alignment: up ? .bottom : .top, spacing: HUDMetrics.dotCardSpacing) {
                HUDDot(glyph: presentation.glyph, level: level, captureStarted: captureStarted, namespace: glass)
                if let card = presentation.card {
                    HUDCard(content: card, freshStart: freshStart, copyReason: presentation.copyReason,
                            growsUpward: up, actions: actions, namespace: glass, level: level)
                        .transition(cardTransition(anchor: up ? .bottomLeading : .topLeading))
                }
            }
        }
    }

    /// 卡片长出：从朝向圆点的那一角 0.5→1、去模糊；缩回：玻璃缩向圆点（0.4 倍）、内容带着模糊化开。
    /// 两个方向都跟外层这次衔接的动画走，不单独挂动画（见 `GlassSurface` 里的实测说明）。
    private func cardTransition(anchor: UnitPoint) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .modifier(
                active: MaterializeModifier(scale: HUDMotion.cardGrowScale, blur: HUDMotion.cardGrowBlur, opacity: 0, anchor: anchor),
                identity: MaterializeModifier(scale: 1, blur: 0, opacity: 1, anchor: anchor)
            ),
            removal: .modifier(
                active: MaterializeModifier(scale: HUDMotion.cardRetractScale, blur: HUDMotion.cardRetractBlur, opacity: 0, anchor: anchor),
                identity: MaterializeModifier(scale: 1, blur: 0, opacity: 1, anchor: anchor)
            )
        )
    }
}

// MARK: - 预览

#Preview("浮窗 · 各状态") {
    HUDGallery()
        .padding(20)
        .background(Palette.page)
}

/// 把九个状态各摆一份，供预览和演示里的"状态一览"用。
public struct HUDGallery: View {
    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(HUDSamples.gallery, id: \.name) { sample in
                HStack(spacing: 12) {
                    Text(sample.name)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.ink2)
                        .frame(width: 130, alignment: .trailing)
                    HUDView(model: HUDModel(state: sample.state))
                }
            }
        }
    }
}
