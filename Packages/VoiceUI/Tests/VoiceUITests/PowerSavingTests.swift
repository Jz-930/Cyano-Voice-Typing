import Foundation
import Testing
@testable import VoiceUI

// 0.2 能效版：省电模式的聆听样式、音量分档、何时停止重绘、菜单和设置里的开关。

private func powerSaving(_ phase: HUDPhase, text: String = "", model: HUDModelStatus = .ready,
                         level: Double = 0) -> HUDPresentation
{
    HUDPresentation(HUDState(phase: phase, previewText: text, model: model, inputLevel: level, powerSaving: true))
}

@Suite("省电模式：状态 → 画面")
struct PowerSavingPresentationTests {
    @Test("聆听：麦克风加\"正在听\"卡片，预览文字不显示")
    func listening() {
        let p = powerSaving(.listening, text: "这段预览不该出现")
        #expect(p.glyph == .microphone)
        #expect(p.card == .capture)
        #expect(!p.acceptsMouse)
        #expect(p.autoDismissDelay == nil)
    }

    @Test("模型还在加载：圆点是虚线环，卡片照样报收音")
    func loading() {
        let p = powerSaving(.listening, model: .loading(progress: 0.3))
        #expect(p.glyph == .loadingRing)
        #expect(p.card == .capture)
    }

    @Test("音量不进画面：说话和安静是同一个画面")
    func levelNotInPresentation() {
        #expect(powerSaving(.listening, level: 0) == powerSaving(.listening, level: 0.2))
    }

    @Test("处理中：不带预览文字，直接\"正在识别…\"；模型没好时报加载")
    func processing() {
        #expect(powerSaving(.processing, text: "残留文字").card == .processing(""))
        #expect(powerSaving(.processing, model: .loading(progress: nil)).card == .loading(percent: nil))
    }

    @Test("送达、复制、失败、隐藏和普通模式一样")
    func otherPhasesUnchanged() {
        let phases: [HUDPhase] = [.hidden, .emptyResult, .delivered(.typed), .delivered(.copiedToClipboard),
                                  .failed(HUDFailure(reason: .microphoneInterrupted, retainedSeconds: 3))]
        for phase in phases {
            #expect(powerSaving(phase) == HUDPresentation(HUDState(phase: phase)))
        }
    }

    @Test("普通模式不受新字段影响")
    func normalModeUnchanged() {
        let p = HUDPresentation(HUDState(phase: .listening, previewText: "你好", captureStarted: false))
        #expect(p.glyph == .listeningRing)
        #expect(p.card == .preview("你好"))
    }
}

@Suite("省电模式：衔接")
struct PowerSavingTransitionTests {
    @Test("出现：先弹圆点再长卡片（和普通模式加载中一样）")
    func appear() {
        #expect(HUDTransition.between(HUDPresentation(.hidden), powerSaving(.listening)) == .appear)
    }

    @Test("加载 → 就绪：只换圆点图形，走\"模型就绪\"")
    func modelReady() {
        let t = HUDTransition.between(powerSaving(.listening, model: .loading(progress: 0.5)), powerSaving(.listening))
        #expect(t == .modelReady)
    }

    @Test("说完 → 处理：走\"进入处理\"")
    func toProcessing() {
        #expect(HUDTransition.between(powerSaving(.listening), powerSaving(.processing)) == .toProcessing)
        #expect(HUDTransition.between(powerSaving(.listening, model: .loading(progress: nil)),
                                      powerSaving(.processing, model: .loading(progress: nil))) == .toProcessing)
    }

    @Test("处理 → 完成：和普通模式同一条")
    func toDone() {
        #expect(HUDTransition.between(powerSaving(.processing), powerSaving(.delivered(.typed))) == .toDone)
    }

    @Test("麦克风中断：卡片换成失败说明")
    func interrupted() {
        let t = HUDTransition.between(powerSaving(.listening),
                                      powerSaving(.failed(HUDFailure(reason: .microphoneInterrupted))))
        #expect(t == .contentSwap)
    }
}

@Suite("音量分档")
struct HUDLevelTests {
    @Test("细环：1/40 一档，底噪当 0，越界和非数字不出错")
    func ringSteps() {
        #expect(HUDLevel.ringStep(0) == 0)
        #expect(HUDLevel.ringStep(0.01) == 0) // -40 dB 左右的底噪
        #expect(HUDLevel.ringStep(0.025) == 1)
        #expect(HUDLevel.ringStep(1) == HUDLevel.ringSteps)
        #expect(HUDLevel.ringStep(3) == HUDLevel.ringSteps)
        #expect(HUDLevel.ringStep(-1) == 0)
        #expect(HUDLevel.ringStep(.nan) == 0)
        #expect(HUDLevel.ringLevel(0.5) == 0.5)
    }

    @Test("响度按分贝换算：-48 dB 为 0，-12 dB 为 1")
    func loudness() {
        #expect(HUDLevel.loudness(0) == 0)
        #expect(HUDLevel.loudness(pow(10, -48.0 / 20)) < 1e-9)
        #expect(abs(HUDLevel.loudness(pow(10, -30.0 / 20)) - 0.5) < 1e-9)
        #expect(HUDLevel.loudness(1) == 1)
        #expect(HUDLevel.loudness(.infinity) == 0)
    }

    @Test("音量条：安静全 0；说话时亮起、中间最高；大声满格")
    func bars() {
        #expect(HUDLevel.barLevels(0) == [0, 0, 0])
        #expect(HUDLevel.barLevels(0.003) == [0, 0, 0]) // 安静房间
        let speech = HUDLevel.barLevels(0.05)
        #expect(speech.allSatisfy { $0 > 0 })
        #expect(speech[1] == speech.max())
        #expect(HUDLevel.barLevels(1) == [3, 4, 3])
        #expect(HUDLevel.barLevels(1).allSatisfy { (0 ... HUDLevel.barSteps).contains($0) })
    }

    @Test("越大声档位越高（不会倒退）")
    func monotonic() {
        var last = [0, 0, 0]
        for i in 0 ... 200 {
            let bars = HUDLevel.barLevels(Double(i) / 200)
            #expect(zip(bars, last).allSatisfy { $0 >= $1 })
            last = bars
        }
    }

    @Test("安静判断和是否要重绘")
    func redraw() {
        #expect(HUDLevel.isQuiet(0))
        #expect(HUDLevel.isQuiet(0.004))
        #expect(!HUDLevel.isQuiet(0.1))
        // 底噪抖动看不出差别：不重绘。
        #expect(!HUDLevel.needsRedraw(from: 0.001, to: 0.004))
        // 同一档里的小变化：不重绘。
        #expect(!HUDLevel.needsRedraw(from: 0.2, to: 0.201))
        // 开口说话：要重绘。
        #expect(HUDLevel.needsRedraw(from: 0, to: 0.1))
    }
}

@Suite("何时有逐帧动画")
struct HUDFrameLoopTests {
    @Test("看不见时一个都没有")
    func hidden() {
        #expect(HUDPresentation(.hidden).frameLoops.isEmpty)
    }

    @Test("聆听时没有（普通模式不论有没有声音、有没有预览；省电模式也没有）")
    func listening() {
        for level in [0.0, 0.3] {
            #expect(HUDPresentation(HUDState(phase: .listening, inputLevel: level)).frameLoops.isEmpty)
            #expect(HUDPresentation(HUDState(phase: .listening, previewText: "你好", inputLevel: level)).frameLoops.isEmpty)
            #expect(powerSaving(.listening, level: level).frameLoops.isEmpty)
        }
    }

    @Test("送达、复制、失败、空结果都静止")
    func staticPhases() {
        let phases: [HUDPhase] = [.delivered(.typed), .delivered(.copiedToClipboard), .emptyResult,
                                  .failed(HUDFailure(reason: .recognitionFailed))]
        for phase in phases { #expect(HUDPresentation(HUDState(phase: phase)).frameLoops.isEmpty) }
    }

    @Test("加载环、旋转弧、光带各在该在的时候")
    func loops() {
        #expect(HUDPresentation(HUDState(phase: .listening, model: .loading(progress: nil))).frameLoops == [.loadingSpin])
        #expect(powerSaving(.listening, model: .loading(progress: nil)).frameLoops == [.loadingSpin])
        #expect(HUDPresentation(HUDState(phase: .processing, previewText: "你好")).frameLoops == [.processingSpin, .shimmer])
        #expect(powerSaving(.processing).frameLoops == [.processingSpin, .shimmer])
    }

    @Test("每种循环都有刷新率上限，不超过 60")
    func frameRateCap() {
        for loop in HUDFrameLoop.allCases {
            #expect(loop.frameRate > 0 && loop.frameRate <= 60)
            #expect(abs(loop.minimumInterval * loop.frameRate - 1) < 1e-9)
        }
    }
}

@Suite("细环外形")
struct HUDRingShapeTests {
    @Test("安静时停在 0.1.1 呼吸的中间样子，和时间无关")
    func quiet() {
        let s = HUDRingShape.at(level: 0, reduceMotion: false)
        #expect(s.scale == HUDMotion.quietRingScale)
        #expect(s.opacity == HUDMotion.quietRingOpacity)
        #expect(s.lineWidth == HUDMetrics.ringLineWidth)
    }

    @Test("说话时和 0.1.1 一样由音量决定")
    func talking() {
        let s = HUDRingShape.at(level: 1, reduceMotion: false)
        #expect(s.scale == HUDMotion.talkMaxScale)
        #expect(s.opacity == 1)
        #expect(s.lineWidth == HUDMotion.talkMaxLineWidth)
    }
}

@Suite("浮窗：音量只在看得出时才重绘")
@MainActor
struct HUDModelLevelTests {
    @Test("同一档里的音量变化不改状态；换档才改")
    func filtersInvisibleChanges() {
        let model = HUDModel()
        model.update(HUDState(phase: .listening, inputLevel: 0.2, powerSaving: true))
        model.update { $0.inputLevel = 0.2004 }
        #expect(model.state.inputLevel == 0.2)
        model.update { $0.inputLevel = 0.001 }
        #expect(model.state.inputLevel == 0.001)
        model.update { $0.inputLevel = 0.003 }
        #expect(model.state.inputLevel == 0.001)
    }

    @Test("别的字段变了照常更新")
    func otherFieldsStillUpdate() {
        let model = HUDModel()
        model.update(HUDState(phase: .listening, powerSaving: true, captureStarted: false))
        model.update { $0.captureStarted = true }
        #expect(model.state.captureStarted)
        model.update { $0.phase = .processing }
        #expect(model.state.phase == .processing)
    }
}

@Suite("旁白")
@MainActor
struct HUDAnnouncementTests {
    @Test("出现、换阶段时念一句；只是音量或出字时不念")
    func announcements() {
        let hidden = HUDPresentation(.hidden)
        let listening = powerSaving(.listening)
        #expect(HUDView.announcement(from: hidden, to: listening) == Strings.HUD.a11yListeningPowerSaving)
        #expect(HUDView.announcement(from: listening, to: powerSaving(.listening, level: 0.3)) == nil)
        #expect(HUDView.announcement(from: listening, to: powerSaving(.processing)) == Strings.HUD.a11yProcessing)
        let a = HUDPresentation(HUDState(phase: .listening, previewText: "你"))
        let b = HUDPresentation(HUDState(phase: .listening, previewText: "你好"))
        #expect(HUDView.announcement(from: a, to: b) == nil)
        #expect(HUDView.announcement(from: listening, to: hidden) == nil)
    }
}

@Suite("菜单：省电模式")
struct MenuPowerSavingTests {
    @Test("平时的小字是\"说完后一次出字\"")
    func idle() {
        var state = MenuBarSamples.idle
        #expect(!state.powerSaving)
        #expect(state.powerSavingNote == Strings.Menu.powerSavingNote)
        state.powerSaving = true
        #expect(state.powerSavingNote == Strings.Menu.powerSavingNote)
    }

    @Test("录音途中改了开关：提示下次听写生效；没改不提示")
    func nextTime() {
        #expect(MenuBarSamples.powerSavingNextTime.powerSavingTakesEffectNextTime)
        #expect(MenuBarSamples.powerSavingNextTime.powerSavingNote == Strings.Menu.powerSavingNextTime)
        var same = MenuBarSamples.state(.listening)
        same.powerSaving = true
        same.sessionPowerSaving = true
        #expect(!same.powerSavingTakesEffectNextTime)
        same.sessionPowerSaving = nil
        #expect(!same.powerSavingTakesEffectNextTime)
    }

    @Test("设置里新安装默认关")
    func settingsDefault() {
        #expect(!SettingsValues().powerSaving)
        #expect(SettingsValues(powerSaving: true).powerSaving)
    }
}
