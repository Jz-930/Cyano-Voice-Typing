import CoreGraphics
import Testing
@testable import VoiceUI

// 浮窗的纯逻辑：状态 → 画面、画面之间走哪条衔接、文字处理、窗口几何。

private func present(_ phase: HUDPhase, text: String = "", model: HUDModelStatus = .ready,
                     placement: HUDPlacement = .caretBelow) -> HUDPresentation
{
    HUDPresentation(HUDState(phase: phase, previewText: text, model: model, placement: placement))
}

@Suite("浮窗：状态 → 画面")
struct HUDPresentationTests {
    @Test("隐藏时不显示")
    func hidden() {
        let p = present(.hidden)
        #expect(!p.isVisible)
        #expect(!p.acceptsMouse)
        #expect(p.autoDismissDelay == nil)
    }

    @Test("模型加载中：虚线环加进度卡片")
    func loading() {
        let p = present(.listening, model: .loading(progress: 0.62))
        #expect(p.glyph == .loadingRing)
        #expect(p.card == .loading(percent: 62))
        #expect(present(.listening, model: .loading(progress: nil)).card == .loading(percent: nil))
    }

    @Test("加载中即使已有预览文字也只报进度")
    func loadingIgnoresPreview() {
        #expect(present(.listening, text: "你好", model: .loading(progress: 0.5)).card == .loading(percent: 50))
    }

    @Test("聆听、还没说话：只有圆点")
    func idle() {
        let p = present(.listening)
        #expect(p.isVisible)
        #expect(p.glyph == .listeningRing)
        #expect(p.card == nil)
    }

    @Test("只有空白的预览当作没有")
    func whitespacePreview() {
        #expect(present(.listening, text: "  \n\t ").card == nil)
    }

    @Test("聆听、有预览：卡片里是整理后的文字")
    func preview() {
        #expect(present(.listening, text: " 第一行\n第二行 ").card == .preview("第一行 第二行"))
    }

    @Test("处理中：旋转弧，文字保留；没有文字时给空串")
    func processing() {
        #expect(present(.processing, text: "你好").glyph == .spinner)
        #expect(present(.processing, text: "你好").card == .processing("你好"))
        #expect(present(.processing).card == .processing(""))
    }

    @Test("说完了模型还没好：旋转弧加加载进度")
    func processingWhileLoading() {
        let p = present(.processing, text: "你好", model: .loading(progress: 0.9))
        #expect(p.glyph == .spinner)
        #expect(p.card == .loading(percent: 90))
    }

    @Test("已输入：只有对勾，停 600ms 自动收起")
    func typed() {
        let p = present(.delivered(.typed))
        #expect(p.glyph == .check)
        #expect(p.card == nil)
        #expect(p.autoDismissDelay == 0.6)
    }

    @Test("已复制：剪贴板图标加提示，停 2.4 秒自动收起")
    func copied() {
        let p = present(.delivered(.copiedToClipboard))
        #expect(p.glyph == .clipboard)
        #expect(p.card == .copied)
        #expect(p.autoDismissDelay == 2.4)
        #expect(!p.acceptsMouse)
    }

    @Test("失败：不自动收起，要接收鼠标；图标按原因分")
    func failure() {
        let failure = HUDFailure(reason: .recognitionFailed)
        let p = present(.failed(failure))
        #expect(p.glyph == .alert)
        #expect(p.card == .failure(failure))
        #expect(p.autoDismissDelay == nil)
        #expect(p.acceptsMouse)
        #expect(present(.failed(HUDFailure(reason: .microphoneInterrupted))).glyph == .micOff)
        #expect(present(.failed(HUDFailure(reason: .microphoneUnavailable))).glyph == .micOff)
        #expect(present(.failed(HUDFailure(reason: .modelUnavailable))).glyph == .alert)
        #expect(present(.failed(HUDFailure(reason: .other(title: "磁盘已满")))).glyph == .alert)
    }

    @Test("失败说明：有时长写时长，能重试写“录音已保留”，否则不写")
    func failureDetail() {
        #expect(HUDCard.detail(for: HUDFailure(reason: .microphoneInterrupted, retainedSeconds: 9)) == "已保留 0:09")
        #expect(HUDCard.detail(for: HUDFailure(reason: .recognitionFailed)) == "录音已保留")
        #expect(HUDCard.detail(for: HUDFailure(reason: .microphoneUnavailable, canRetry: false)) == nil)
        #expect(HUDCard.title(for: .other(title: "磁盘已满")) == "磁盘已满")
        // 有具体原因时显示具体原因，图标仍按失败的种类。
        let specific = HUDFailure(reason: .microphoneInterrupted, title: "输入设备已断开")
        #expect(HUDCard.title(for: specific) == "输入设备已断开")
        #expect(HUDCard.title(for: HUDFailure(reason: .microphoneInterrupted)) == HUDCard.title(for: .microphoneInterrupted))
        #expect(HUDPresentation(HUDState(phase: .failed(specific))).glyph == .micOff)
    }

    @Test("摆法带进画面")
    func placement() {
        #expect(present(.listening, placement: .aboveDock).placement == .aboveDock)
    }

    @Test("摆法的三个性质")
    func placementTraits() {
        #expect(HUDPlacement.caretBelow.followsCaret && !HUDPlacement.caretBelow.growsUpward && !HUDPlacement.caretBelow.isCentered)
        #expect(HUDPlacement.caretAbove.followsCaret && HUDPlacement.caretAbove.growsUpward)
        #expect(!HUDPlacement.aboveDock.followsCaret && HUDPlacement.aboveDock.growsUpward && HUDPlacement.aboveDock.isCentered)
        // 固定位置只有屏幕底部一种，没有放在屏幕上方的摆法。
        #expect(HUDPlacement.allCases == [.caretBelow, .caretAbove, .aboveDock])
    }
}

@Suite("浮窗：衔接")
struct HUDTransitionTests {
    private let long = HUDSamples.long

    @Test("出现与消失")
    func appearAndLeave() {
        #expect(HUDTransition.between(present(.hidden), present(.listening)) == .appear)
        #expect(HUDTransition.between(present(.delivered(.typed)), present(.hidden)) == .leave)
        #expect(HUDTransition.between(present(.hidden), present(.hidden)) == .none)
    }

    @Test("加载 → 聆听")
    func modelReady() {
        #expect(HUDTransition.between(present(.listening, model: .loading(progress: 1)), present(.listening)) == .modelReady)
    }

    @Test("加载进度变化不做衔接动画")
    func loadingProgress() {
        let a = present(.listening, model: .loading(progress: 0.1)), b = present(.listening, model: .loading(progress: 0.2))
        #expect(HUDTransition.between(a, b) == .none)
    }

    @Test("无字 → 有字、出错：卡片长出")
    func cardGrow() {
        #expect(HUDTransition.between(present(.listening), present(.listening, text: "把")) == .cardGrow)
        #expect(HUDTransition.between(present(.listening), present(.failed(HUDFailure(reason: .microphoneInterrupted)))) == .cardGrow)
    }

    @Test("同一行出新字是出字跟随，一行变两行是行数变化")
    func stream() {
        #expect(HUDTransition.between(present(.listening, text: "把"), present(.listening, text: "把明天")) == .textStream)
        #expect(HUDTransition.between(present(.listening, text: "把"), present(.listening, text: long)) == .lineChange)
        #expect(HUDTransition.between(present(.listening, text: long), present(.listening, text: long + "好")) == .textStream)
    }

    @Test("聆听 → 处理")
    func toProcessing() {
        #expect(HUDTransition.between(present(.listening, text: "你好"), present(.processing, text: "你好")) == .toProcessing)
        #expect(HUDTransition.between(present(.listening), present(.processing)) == .cardGrow) // 没有预览：长出"正在识别…"
    }

    @Test("处理 → 完成")
    func toDone() {
        #expect(HUDTransition.between(present(.processing, text: "你好"), present(.delivered(.typed))) == .toDone)
    }

    @Test("处理 → 失败 / 已复制：卡片还在，内容换一类")
    func contentSwap() {
        #expect(HUDTransition.between(present(.processing, text: "你好"), present(.failed(HUDFailure(reason: .recognitionFailed)))) == .contentSwap)
        #expect(HUDTransition.between(present(.processing, text: "你好"), present(.delivered(.copiedToClipboard))) == .contentSwap)
        #expect(HUDTransition.between(present(.failed(HUDFailure(reason: .recognitionFailed))), present(.processing, text: "你好")) == .contentSwap)
    }

    @Test("预览被清空：卡片缩回")
    func retract() {
        #expect(HUDTransition.between(present(.listening, text: "你好"), present(.listening)) == .cardRetract)
    }

    @Test("画面没变不做动画")
    func unchanged() {
        #expect(HUDTransition.between(present(.listening, text: "你好"), present(.listening, text: "你好")) == .none)
    }

    @Test("每条衔接的时长和曲线照规格")
    func motionMatchesSpec() {
        #expect(HUDTransition.appear.motion == MotionSpec(0.34, 0.34, 1.56, 0.64, 1))
        #expect(HUDTransition.modelReady.motion == MotionSpec.easeOut(0.18))
        #expect(HUDTransition.cardGrow.motion == MotionSpec(0.26, 0.34, 1.3, 0.64, 1))
        #expect(HUDTransition.lineChange.motion == MotionSpec(0.24, 0.34, 1.3, 0.64, 1))
        #expect(HUDTransition.toProcessing.motion == MotionSpec.easeOut(0.18))
        #expect(HUDTransition.toDone.motion == MotionSpec(0.24, 0.34, 1.3, 0.64, 1))
        #expect(HUDTransition.leave.motion == MotionSpec(0.22, 0.4, 0, 1, 1))
        #expect(HUDTransition.none.motion == nil)
        #expect(HUDMotion.freshText == MotionSpec.easeOut(0.14))
        #expect(HUDMotion.doneHold == 0.6)
        #expect(HUDMotion.appear.overshoots)
        #expect(!HUDMotion.leave.overshoots)
        #expect(!HUDMotion.reduced.overshoots)
    }
}

@Suite("浮窗：文字")
struct HUDTextTests {
    @Test("显示前的整理")
    func display() {
        #expect(HUDText.display("  你好\n世界\t! ") == "你好 世界 !")
        #expect(HUDText.display("") == "")
    }

    @Test("新字从哪里开始")
    func freshStart() {
        #expect(HUDText.freshStart(old: "", new: "你好") == 0)
        #expect(HUDText.freshStart(old: "你好", new: "你好世界") == 2)
        #expect(HUDText.freshStart(old: "你好世界", new: "你好时间") == 2) // 重识别改了后半
        #expect(HUDText.freshStart(old: "你好", new: "你好") == 2)
        #expect(HUDText.freshStart(old: "你好世界", new: "你") == 1)
    }

    @Test("很长时前面丢多少字：按档切，不是每个字都动")
    func tail() {
        #expect(HUDText.tailDropCount(200) == 0)
        #expect(HUDText.tailDropCount(201) == 60)
        #expect(HUDText.tailDropCount(260) == 60)
        #expect(HUDText.tailDropCount(261) == 120)
        #expect(HUDText.tailDropCount(10000) % 60 == 0)
        #expect(10000 - HUDText.tailDropCount(10000) <= 200)
    }

    @Test("进度换算")
    func percent() {
        #expect(HUDText.percent(0.624) == 62)
        #expect(HUDText.percent(1.7) == 100)
        #expect(HUDText.percent(-1) == 0)
        #expect(HUDText.percent(nil) == nil)
        #expect(HUDText.percent(.nan) == nil)
    }

    @Test("时长写法")
    func duration() {
        #expect(HUDText.duration(seconds: 9.8) == "0:09")
        #expect(HUDText.duration(seconds: 65) == "1:05")
        #expect(HUDText.duration(seconds: -3) == "0:00")
    }

    @Test("一行放不下才转两行；很长才算溢出")
    func lines() {
        #expect(!HUDText.needsTwoLines(HUDSamples.short))
        #expect(HUDText.needsTwoLines(HUDSamples.medium))
        #expect(HUDText.wrappedLineCount(HUDSamples.short) == 1)
        #expect(HUDText.wrappedLineCount(HUDSamples.long) > HUDMetrics.previewMaxLines)
        // 样张的短句一行排得下，卡片不超过最宽 420。
        #expect(HUDText.singleLineWidth(HUDSamples.short) + HUDMetrics.cardPaddingH * 2 <= HUDMetrics.cardMaxWidth)
    }
}

@Suite("浮窗：窗口几何")
struct HUDLayoutTests {
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 944)
    private let canvas = HUDMetrics.canvasSize
    private let m = HUDMetrics.canvasMargin

    @Test("画布大小：圆点加间距加最宽卡片，四周留白")
    func canvasSize() {
        #expect(canvas.width == 30 + 6 + 420 + m * 2)
        #expect(canvas.height == 59 + m * 2)
    }

    @Test("拿不到光标：退到屏幕底部、程序坞上方（D17）")
    func fallback() {
        #expect(HUDLayout.placement(caretRect: nil, visibleFrame: screen) == .aboveDock)
        #expect(HUDLayout.placement(caretRect: .null, visibleFrame: screen) == .aboveDock)
        #expect(HUDLayout.placement(caretRect: .infinite, visibleFrame: screen) == .aboveDock)
    }

    @Test("光标下方放得下就在下方，否则到上方")
    func belowOrAbove() {
        #expect(HUDLayout.placement(caretRect: CGRect(x: 300, y: 500, width: 2, height: 18), visibleFrame: screen) == .caretBelow)
        #expect(HUDLayout.placement(caretRect: CGRect(x: 300, y: 40, width: 2, height: 18), visibleFrame: screen) == .caretAbove)
    }

    @Test("光标下方：内容左缘对齐光标，顶边在光标底下 6")
    func caretBelowFrame() {
        let caret = CGRect(x: 300, y: 500, width: 2, height: 18)
        let frame = HUDLayout.windowFrame(placement: .caretBelow, caretRect: caret, visibleFrame: screen)
        #expect(frame.size == canvas)
        #expect(frame.minX + m == caret.minX)
        #expect(frame.maxY - m == caret.minY - HUDMetrics.caretGap)
    }

    @Test("光标上方：内容底边在光标顶上 6")
    func caretAboveFrame() {
        let caret = CGRect(x: 300, y: 40, width: 2, height: 18)
        let frame = HUDLayout.windowFrame(placement: .caretAbove, caretRect: caret, visibleFrame: screen)
        #expect(frame.minY + m == caret.maxY + HUDMetrics.caretGap)
    }

    @Test("靠近屏幕右边：整体左移，内容不出屏幕")
    func clampRight() {
        let caret = CGRect(x: 1500, y: 500, width: 2, height: 18)
        let frame = HUDLayout.windowFrame(placement: .caretBelow, caretRect: caret, visibleFrame: screen)
        #expect(frame.maxX - m <= screen.maxX)
        #expect(frame.minX + m >= screen.minX)
    }

    @Test("固定位置：屏幕底部水平居中，离程序坞 48")
    func fixedFrame() {
        let dock = HUDLayout.windowFrame(placement: .aboveDock, caretRect: nil, visibleFrame: screen)
        #expect(dock.midX == screen.midX)
        #expect(dock.minY + m == screen.minY + HUDMetrics.dockGap)
    }
}

@Suite("浮窗：演示时间线")
struct HUDTimelineTests {
    @Test("每条时间线从出现开始、以收起结束，间隔不为负")
    func shape() {
        for timeline in HUDDemoTimeline.allCases {
            let steps = timeline.steps()
            #expect(!steps.isEmpty)
            #expect(HUDPresentation(steps.first!.state).isVisible, "\(timeline.title)")
            #expect(!HUDPresentation(steps.last!.state).isVisible, "\(timeline.title)")
            #expect(steps.allSatisfy { $0.delay >= 0 })
        }
    }

    @Test("全部连播覆盖所有圆点图形和所有卡片种类")
    func coverage() {
        let shown = HUDDemoTimeline.everything().map { HUDPresentation($0.state) }.filter(\.isVisible)
        let glyphs = Set(shown.map { "\($0.glyph)" })
        #expect(glyphs == ["loadingRing", "listeningRing", "spinner", "check", "clipboard", "alert", "micOff", "microphone"])
        let kinds = shown.compactMap { $0.card?.kind }
        for kind in [HUDCardContent.Kind.loading, .text, .copied, .failure, .capture] { #expect(kinds.contains(kind)) }
        #expect(shown.contains { $0.card == .processing("") })
        #expect(shown.contains { if case let .preview(t) = $0.card { HUDText.wrappedLineCount(t) > 2 } else { false } })
    }

    @Test("时间线按所选摆法生成")
    func placement() {
        #expect(HUDDemoTimeline.dictation.steps(placement: .aboveDock).allSatisfy { $0.state.placement == .aboveDock })
    }

    @Test("样张九个状态加省电四个齐全")
    func gallery() {
        #expect(HUDSamples.gallery.count == 13)
        #expect(HUDSamples.gallery.allSatisfy { HUDPresentation($0.state).isVisible })
    }
}

@Suite("浮窗：状态持有者")
@MainActor
struct HUDModelTests {
    /// 把动效放快 50 倍，自动收起的等待随之缩短。
    private func fastModel() -> HUDModel {
        let model = HUDModel()
        model.motionScale = 50
        return model
    }

    @Test("已输入后自动收起，收起动画放完才报告窗口可撤")
    func autoDismiss() async throws {
        let model = fastModel()
        var events: [Bool] = []
        var closed = 0
        model.onScreenChange = { events.append($0) }
        model.actions = HUDActions(closed: { closed += 1 })

        model.update(HUDState(phase: .listening))
        #expect(model.isOnScreen)
        model.update { $0.phase = .delivered(.typed) }
        #expect(model.state.phase == .delivered(.typed))
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.state.phase == .hidden)
        #expect(!model.isOnScreen)
        #expect(events == [true, false])
        #expect(closed == 1)
    }

    @Test("收起前又开始了新的一次：旧的自动收起作废")
    func staleDismissIgnored() async throws {
        let model = fastModel()
        model.update(HUDState(phase: .delivered(.typed)))
        model.update(HUDState(phase: .listening))
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.state.phase == .listening)
        #expect(model.isOnScreen)
    }

    @Test("失败不自动收起")
    func failureStays() async throws {
        let model = fastModel()
        model.update(HUDState(phase: .failed(HUDFailure(reason: .recognitionFailed))))
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.isOnScreen)
        #expect(HUDPresentation(model.state).acceptsMouse)
    }

    @Test("只有音量变化不打断已排好的自动收起")
    func levelDoesNotReset() async throws {
        let model = fastModel()
        model.update(HUDState(phase: .delivered(.copiedToClipboard)))
        model.update { $0.inputLevel = 0.5 }
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.state.phase == .hidden)
    }

    @Test("关掉自动收起后由调用方掌握")
    func manual() async throws {
        let model = fastModel()
        model.autoDismiss = false
        model.update(HUDState(phase: .delivered(.typed)))
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.state.phase == .delivered(.typed))
    }
}


@Test("空识别提示可被旁白读出，停留后自动收起且不接管鼠标")
@MainActor
func emptyResultPresentation() {
    let result = HUDPresentation(HUDState(phase: .emptyResult))
    #expect(result.card == .emptyResult)
    #expect(!result.acceptsMouse)
    #expect(result.autoDismissDelay != nil)
    #expect(!HUDView.accessibilityLabel(for: result).isEmpty)
}


@Test("临时复制按原因提示确认位置或结束组字，均说明 30 秒期限")
@MainActor
func temporaryClipboardInstructions() {
    let composing = HUDPresentation(HUDState(phase: .delivered(.copiedToClipboard), copyReason: .finishComposing))
    let changed = HUDPresentation(HUDState(phase: .delivered(.copiedToClipboard), copyReason: .confirmLocation))
    let composingLabel = HUDView.accessibilityLabel(for: composing)
    let changedLabel = HUDView.accessibilityLabel(for: changed)
    #expect(composingLabel.contains("结束组字"))
    #expect(changedLabel.contains("确认输入位置"))
    #expect(composingLabel.contains("30 秒"))
    #expect(changedLabel.contains("30 秒"))
}
