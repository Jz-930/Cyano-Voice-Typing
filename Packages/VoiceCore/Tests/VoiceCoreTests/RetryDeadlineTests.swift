import Foundation
import Testing
@testable import VoiceCore

private actor LateRetryEngine: SpeechEngine {
    nonisolated let model = EngineModel(id: "迟到结果", displayName: "迟到结果", approximateBytes: 0)
    private(set) var state: EngineState = .unloaded
    private(set) var attempts = 0
    private var resumeRecognition: CheckedContinuation<Void, Never>?

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws { state = .ready }
    func unload() { state = .unloaded }

    func transcribe(_ request: TranscriptionRequest) async throws -> Transcription {
        attempts += 1
        if attempts == 1 { throw EngineError.recognitionFailed("首次模拟失败") }
        await withCheckedContinuation { resumeRecognition = $0 }
        return Transcription(text: "迟到的合成文字", audioDuration: request.audioDuration, processingDuration: 0)
    }

    func finishRecognition() {
        resumeRecognition?.resume()
        resumeRecognition = nil
    }
}

private actor LateRetryDelivery: TextDelivering {
    private var completeDelivery: CheckedContinuation<Bool, Never>?
    private(set) var attempts = 0

    func deliver(_ text: String) async throws -> DeliveryMethod {
        attempts += 1
        guard attempts > 1 else { throw EngineError.recognitionFailed(text) }
        let succeeded = await withCheckedContinuation { completeDelivery = $0 }
        guard succeeded else { throw EngineError.recognitionFailed(text) }
        return .inserted
    }

    func finishDelivery(succeeded: Bool) {
        completeDelivery?.resume(returning: succeeded)
        completeDelivery = nil
    }
}

@MainActor
struct RetryDeadlineTests {
    private static var settings: VoiceSettings {
        var settings = RecordingSessionControllerTests.fastSettings()
        settings.session.previewEnabled = false
        settings.session.tailDuration = 0
        return settings
    }

    @Test(arguments: [false, true])
    func 重试再次失败不能延长同一份内容的期限(deliveryFails: Bool) async {
        let engine = SimulatedSpeechEngine(loadDelay: .zero, recognitionDelay: .zero)
        if !deliveryFails { await engine.failNextRecognitions(2) }
        let (rig, events) = RecordingSessionControllerTests.makeRig(engine: engine,
            delivery: RecordingDelivery(failures: deliveryFails ? 2 : 0), settings: Self.settings,
            retryRetention: .milliseconds(800))
        let controller = rig.controller
        await firstFailure(controller)
        try? await Task.sleep(for: .milliseconds(400))
        controller.retry()
        await waitUntil(0.25, "重试再次失败") { events.events.count == 2 }
        await waitUntil(0.65, "按首次期限更新失败态") {
            if case .failed(let failure) = controller.phase { return !failure.canRetry }
            return false
        }
        #expect(controller.recordedDuration == 0)
        controller.retry()
        #expect(await rig.delivery.texts.isEmpty)
        controller.shutdown()
    }

    @Test func 过期时取消正在重识别并隔离故意晚到的结果() async {
        let engine = LateRetryEngine()
        let delivery = RecordingDelivery()
        let controller = RecordingSessionController(engine: engine, audioSource: ScriptedAudioSource(),
                                                    delivery: delivery, settings: Self.settings,
                                                    retryRetention: .milliseconds(450))
        await firstFailure(controller)
        controller.retry()
        await waitUntil(3, "正在等待模拟重试结果") { await engine.attempts == 2 }
        await waitUntil(3, "识别尚未返回时过期") {
            if case .failed(let failure) = controller.phase { return !failure.canRetry }
            return false
        }
        #expect(controller.recordedDuration == 0)
        await engine.finishRecognition()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await delivery.texts.isEmpty)
        controller.shutdown()
    }

    @Test(arguments: [false, true])
    func 已调用送达后跨过期限会等待真实送达结果(succeeded: Bool) async {
        let delivery = LateRetryDelivery()
        let engine = SimulatedSpeechEngine(loadDelay: .zero, recognitionDelay: .zero)
        let controller = RecordingSessionController(engine: engine, audioSource: ScriptedAudioSource(),
                                                    delivery: delivery, settings: Self.settings,
                                                    retryRetention: .milliseconds(400))
        await firstFailure(controller)
        controller.retry()
        await waitUntil(3, "重送适配器已实际被调用") { await delivery.attempts == 2 }
        try? await Task.sleep(for: .milliseconds(500))
        #expect(controller.phase == .delivering)
        await delivery.finishDelivery(succeeded: succeeded)
        if succeeded {
            await waitUntil(3, "报告送达完成") { controller.phase == .idle }
        } else {
            await waitUntil(3, "报告失败且不会再次保留重送文字") {
                if case .failed(let failure) = controller.phase { return !failure.canRetry }
                return false
            }
            #expect(controller.recordedDuration == 0)
        }
        controller.retry()
        #expect(await delivery.attempts == 2)
        controller.shutdown()
    }

    private func firstFailure(_ controller: RecordingSessionController) async {
        controller.start()
        await waitUntil(3, "已收到合成音频") { controller.recordedDuration > 0 }
        controller.stop()
        await waitUntil(3, "首次失败可以重试") {
            if case .failed(let failure) = controller.phase { return failure.canRetry }
            return false
        }
    }
}
