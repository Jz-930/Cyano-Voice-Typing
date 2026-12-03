import Foundation
import Testing
@testable import VoiceCore

/// 测试逐块决定何时送来 PCM，以及何时断开，不访问捕获设备。
actor SteppedAudioSource: AudioSource {
    private var writer: AsyncThrowingStream<AudioChunk, Error>.Continuation?
    var isOpen: Bool { writer != nil }

    func start() -> AsyncThrowingStream<AudioChunk, Error> {
        let (stream, writer) = AsyncThrowingStream<AudioChunk, Error>.makeStream()
        self.writer = writer
        return stream
    }

    func emit(_ samples: [Float]) {
        writer?.yield(AudioChunk(samples: samples))
    }

    func stop() {
        writer?.finish()
        writer = nil
    }

    func interrupt() {
        writer?.finish(throwing: AudioSourceError.interrupted(.deviceDisconnected))
        writer = nil
    }
}

@MainActor
struct PowerSavingSessionTests {
    @Test func 模式切换只影响下一场并保持尾音和单次送达() async {
        let source = SteppedAudioSource()
        let engine = SimulatedSpeechEngine(loadDelay: .zero, recognitionDelay: .zero)
        let delivery = RecordingDelivery()
        var settings = RecordingSessionControllerTests.fastSettings()
        settings.session.previewEnabled = false
        let controller = RecordingSessionController(engine: engine, audioSource: source, delivery: delivery,
                                                    settings: settings)
        defer { controller.shutdown() }
        let log = RecordingSessionControllerTests.EventLog()
        controller.onEvent = { log.events.append($0) }

        controller.start()
        #expect(controller.activePreviewEnabled == false)
        #expect(!controller.isCapturingAudio)
        controller.settings.session.previewEnabled = true
        #expect(controller.activePreviewEnabled == false)
        await waitUntil(3, "省电模式仍在准备模型并打开来源") {
            guard controller.engineState == .ready else { return false }
            return await source.isOpen
        }
        await source.emit(ScriptedAudioSource.tone(seconds: 0.3))
        await waitUntil(3, "收到省电模式录音") { controller.isCapturingAudio }
        try? await Task.sleep(for: .milliseconds(250))
        #expect(await engine.requests.isEmpty)

        controller.stop()
        #expect(controller.phase == .finishing)
        #expect(controller.isCapturingAudio)
        await source.emit(ScriptedAudioSource.tone(seconds: 0.12))
        await waitUntil(3, "送达后回到空闲") { log.events == [.delivered(.inserted)] }
        #expect(controller.recordedDuration == 0.42)
        #expect(await engine.requests == [.final])
        #expect(await delivery.texts.count == 1)
        #expect(controller.activePreviewEnabled == nil)
        #expect(!controller.isCapturingAudio)

        controller.start()
        #expect(controller.activePreviewEnabled == true)
        controller.settings.session.previewEnabled = false
        #expect(controller.activePreviewEnabled == true)
        await waitUntil(3, "新录音打开来源") { await source.isOpen }
        await source.emit(ScriptedAudioSource.tone(seconds: 0.3))
        await waitUntil(3, "切换前的场次仍有预览") { !controller.previewText.isEmpty }
        #expect(controller.cancel())
        #expect(controller.activePreviewEnabled == nil)
        #expect(!controller.isCapturingAudio)

        let requestsAfterNormalSession = await engine.requests
        #expect(requestsAfterNormalSession.contains(.preview))
        controller.start()
        #expect(controller.activePreviewEnabled == false)
        await waitUntil(3, "省电模式再次打开来源") { await source.isOpen }
        await source.emit(ScriptedAudioSource.tone(seconds: 0.3))
        await waitUntil(3, "取消前有非空音频") { controller.isCapturingAudio }
        #expect(controller.cancel())
        #expect(await engine.requests == requestsAfterNormalSession)
        #expect(await delivery.texts.count == 1)
        #expect(log.events == [.delivered(.inserted), .cancelled, .cancelled])
    }

    @Test func 空块不算收音_静音首块算收音_中断可重试() async {
        let source = SteppedAudioSource()
        let engine = SimulatedSpeechEngine(loadDelay: .zero, recognitionDelay: .zero)
        let delivery = RecordingDelivery()
        var settings = RecordingSessionControllerTests.fastSettings(idleUnloadAfter: 0.2)
        settings.session.previewEnabled = false
        let controller = RecordingSessionController(engine: engine, audioSource: source, delivery: delivery,
                                                    settings: settings)
        defer { controller.shutdown() }
        let log = RecordingSessionControllerTests.EventLog()
        controller.onEvent = { log.events.append($0) }

        controller.start()
        await waitUntil(3, "打开音频流") { await source.isOpen }
        await source.emit([])
        try? await Task.sleep(for: .milliseconds(50))
        #expect(!controller.isCapturingAudio)
        await source.emit(Array(repeating: 0, count: 1_600))
        await waitUntil(3, "静音首块证实已收音") { controller.isCapturingAudio }
        #expect(controller.audioLevel == 0)
        #expect(controller.recordedDuration == 0.1)

        await source.interrupt()
        await waitUntil(3, "设备中断") { !log.events.isEmpty }
        #expect(!controller.isCapturingAudio)
        #expect(controller.activePreviewEnabled == nil)
        guard case let .failed(failure) = controller.phase else {
            Issue.record("设备中断应进入失败态")
            return
        }
        #expect(failure.kind == .audioInterrupted)
        #expect(failure.audioReason == .deviceDisconnected)
        #expect(failure.canRetry)
        controller.retry()
        await waitUntil(3, "使用已录音频重试") { log.events.count == 2 }
        #expect(await engine.requests == [.final])
        #expect(await delivery.texts.count == 1)
        await waitUntil(3, "重试后释放闲置模型") { controller.engineState == .unloaded }
    }
}
