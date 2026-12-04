import Foundation
import Testing
@testable import VoiceCore

@MainActor
struct PreviewActivityTests {
    @Test func 无新音频和背景底噪不重算_停顿仅收尾一次_轻声短词恢复() async {
        let source = SteppedAudioSource()
        let engine = SimulatedSpeechEngine(loadDelay: .zero, recognitionDelay: .zero)
        let mutingNoise: [Float] = (0..<6_400).map { $0.isMultiple(of: 2) ? 0.001 : -0.001 }
        let controller = RecordingSessionController(
            engine: engine, audioSource: source, delivery: RecordingDelivery(),
            settings: RecordingSessionControllerTests.fastSettings(), continuousPreviewInterval: 1.5)
        defer { controller.shutdown() }

        controller.start()
        await waitUntil(3, "打开合成音频流") { await source.isOpen }
        await source.emit(Array(repeating: 0, count: 6_400))
        await source.emit(mutingNoise)
        await waitUntil(3, "确认已收到安静段") { controller.recordedDuration == 0.8 }
        try? await Task.sleep(for: .milliseconds(150))
        #expect(await engine.requests.isEmpty)

        await source.emit(ScriptedAudioSource.tone(seconds: 0.1))
        await waitUntil(1, "第一次有声音频触发预览") { await engine.requests.count == 1 }
        try? await Task.sleep(for: .milliseconds(240))
        #expect(await engine.requests.count == 1, "没有新音频不能重识别同一批样本")

        await source.emit(mutingNoise)
        await waitUntil(1, "停顿允许一次收尾") { await engine.requests.count == 2 }
        await source.emit(mutingNoise)
        try? await Task.sleep(for: .milliseconds(240))
        #expect(await engine.requests.count == 2)

        var shortWord = mutingNoise
        let weakPulse = ScriptedAudioSource.tone(seconds: 0.035, amplitude: 0.005)
        for index in weakPulse.indices { shortWord[30 + index] += weakPulse[index] }
        await source.emit(Array(shortWord.prefix(1_600)))
        await waitUntil(0.8, "轻声短词应优先恢复，绕开普通候选节奏") { await engine.requests.count == 3 }
        #expect(await engine.requests == [.preview, .preview, .preview])
    }

    @Test func 稳定底噪只允许初始保守判定() async {
        let source = SteppedAudioSource()
        let engine = SimulatedSpeechEngine(loadDelay: .zero, recognitionDelay: .zero)
        let controller = RecordingSessionController(engine: engine, audioSource: source, delivery: RecordingDelivery(),
                                                    settings: RecordingSessionControllerTests.fastSettings())
        defer { controller.shutdown() }

        controller.start()
        await waitUntil(3, "打开合成音频流") { await source.isOpen }
        let noise: [Float] = (0..<1_600).map { $0.isMultiple(of: 2) ? 0.0026 : -0.0026 }
        for _ in 0..<8 {
            await source.emit(noise)
            try? await Task.sleep(for: .milliseconds(45))
        }
        await waitUntil(1, "稳定噪声完整送达") { controller.recordedDuration == 0.8 }
        let pending = await engine.requests.count
        #expect(pending <= 2)
        for _ in 0..<8 {
            await source.emit(noise)
            try? await Task.sleep(for: .milliseconds(45))
        }
        await waitUntil(1, "第二段噪声完整送达") { controller.recordedDuration == 1.6 }
        #expect(await engine.requests.count == pending)
    }

    @Test func 模型准备期间的短词可在就绪后预览() async {
        let source = SteppedAudioSource()
        let engine = SimulatedSpeechEngine(loadDelay: .milliseconds(350), recognitionDelay: .zero)
        let controller = RecordingSessionController(
            engine: engine, audioSource: source, delivery: RecordingDelivery(),
            settings: RecordingSessionControllerTests.fastSettings())
        defer { controller.shutdown() }

        controller.start()
        await waitUntil(3, "打开合成音频流") { await source.isOpen }
        await source.emit(ScriptedAudioSource.tone(seconds: 0.08, amplitude: 0.007))
        await source.emit(Array(repeating: 0, count: 6_400))
        await waitUntil(1, "模型准备完成后补预览") { !controller.previewText.isEmpty }
        try? await Task.sleep(for: .milliseconds(250))
        #expect(await engine.requests == [.preview])
    }

    @Test func 短停复声沿用原拍点() async {
        let source = SteppedAudioSource()
        let engine = SimulatedSpeechEngine(loadDelay: .zero, recognitionDelay: .zero)
        var settings = RecordingSessionControllerTests.fastSettings()
        settings.session.previewInterval = 0.5
        let controller = RecordingSessionController(engine: engine, audioSource: source, delivery: RecordingDelivery(),
                                                    settings: settings)
        defer { controller.shutdown() }

        controller.start()
        await waitUntil(3, "打开合成音频流") { await source.isOpen }
        let tone = ScriptedAudioSource.tone(seconds: 0.25)
        await source.emit(tone)
        try? await Task.sleep(for: .milliseconds(180))
        #expect(await engine.requests.isEmpty)
        await waitUntil(1, "首个普通拍点") { await engine.requests.count == 1 }

        await source.emit(Array(repeating: 0, count: 6_400))
        await waitUntil(1, "短停收尾") { await engine.requests.count == 2 }
        await source.emit(tone)
        try? await Task.sleep(for: .milliseconds(140))
        #expect(await engine.requests.count == 2, "短停复声应保留下一普通拍点")
        await waitUntil(1, "短停复声得到普通预览") { await engine.requests.count == 3 }
    }

    @Test func 长停复声临近普通拍点仍立刻请求_跳过占用的拍点() async {
        let source = SteppedAudioSource()
        let engine = SimulatedSpeechEngine(loadDelay: .zero, recognitionDelay: .milliseconds(300))
        let delivery = RecordingDelivery()
        var settings = RecordingSessionControllerTests.fastSettings()
        settings.session.previewInterval = 0.5
        let controller = RecordingSessionController(engine: engine, audioSource: source, delivery: delivery,
                                                    settings: settings)
        defer { controller.shutdown() }

        controller.start()
        await waitUntil(3, "打开合成音频流") { await source.isOpen }
        let tone = ScriptedAudioSource.tone(seconds: 0.25)
        await source.emit(tone)
        await waitUntil(2, "首个普通预览完成") { !controller.previewText.isEmpty }
        let firstText = controller.previewText

        await source.emit(Array(repeating: 0, count: 14_400))
        await waitUntil(1, "长静音只提交一次收尾") { await engine.requests.count == 2 }
        let closingStarted = ContinuousClock.now
        await waitUntil(1, "收尾完成后复声，只剩约 200 毫秒到下一拍") {
            controller.previewText != firstText
        }
        await source.emit(tone)
        await waitUntil(0.14, "首个复声块应立即触发预览") { await engine.requests.count == 3 }

        // 下一批声音在抢先识别期间到达，应该等下一个空闲拍点。
        await source.emit(tone)
        try? await ContinuousClock().sleep(until: closingStarted + .milliseconds(800))
        #expect(await engine.requests == [.preview, .preview, .preview])
        await waitUntil(0.4, "保留的普通拍点应识别待处理的新声音") { await engine.requests.count == 4 }

        controller.stop()
        await source.emit(ScriptedAudioSource.tone(seconds: 0.1))
        await waitUntil(2, "尾音后仅送达一次") { controller.phase == .idle }
        #expect(controller.recordedDuration == 1.75)
        #expect(await engine.requests == [.preview, .preview, .preview, .preview, .final])
        #expect(await delivery.texts.count == 1)
    }

    @Test func 较慢候选只延长连续活动时的请求间隔() async {
        let source = SteppedAudioSource()
        let engine = SimulatedSpeechEngine(loadDelay: .zero, recognitionDelay: .zero)
        let controller = RecordingSessionController(
            engine: engine, audioSource: source, delivery: RecordingDelivery(),
            settings: RecordingSessionControllerTests.fastSettings(), continuousPreviewInterval: 0.7)
        defer { controller.shutdown() }

        controller.start()
        await waitUntil(3, "打开合成音频流") { await source.isOpen }
        let tone = ScriptedAudioSource.tone(seconds: 0.25)
        await source.emit(tone)
        await waitUntil(1, "首个请求") { await engine.requests.count == 1 }
        let first = ContinuousClock.now
        await source.emit(tone)
        try? await Task.sleep(for: .milliseconds(250))
        #expect(await engine.requests.count == 1)
        await waitUntil(2, "持续活动按候选节奏请求") { await engine.requests.count == 2 }
        #expect(first.duration(to: .now) >= .milliseconds(600))
    }
}
