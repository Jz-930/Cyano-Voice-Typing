import Foundation
import Testing
@testable import VoiceCore

/// 记录送达的文字；可以让前几次送达失败，可以指定报告的送达方式。
actor RecordingDelivery: TextDelivering {
    private(set) var texts: [String] = []
    private var failures: Int
    private let method: DeliveryMethod

    init(failures: Int = 0, method: DeliveryMethod = .inserted) {
        self.failures = failures
        self.method = method
    }

    func deliver(_ text: String) async throws -> DeliveryMethod {
        if failures > 0 {
            failures -= 1
            throw EngineError.recognitionFailed(text)
        }
        texts.append(text)
        return method
    }
}

/// 轮询等待条件成立，超时记一条失败。
@MainActor
func waitUntil(_ timeout: Double = 5, _ description: String = "",
               _ condition: @MainActor () async -> Bool) async {
    let deadline = ContinuousClock.now + .seconds(timeout)
    while ContinuousClock.now < deadline {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("等待超时：\(description)")
}

@MainActor
struct RecordingSessionControllerTests {
    /// 测试用的快节奏设置：预览每 0.1 秒一次，尾音 0.2 秒。
    static func fastSettings(idleUnloadAfter: Double? = nil) -> VoiceSettings {
        VoiceSettings(engine: .simulated,
                      session: SessionSettings(previewInterval: 0.1, minimumPreviewAudio: 0.2, tailDuration: 0.2,
                                               idleUnloadAfter: idleUnloadAfter))
    }

    struct Rig {
        let engine: SimulatedSpeechEngine
        let source: ScriptedAudioSource
        let delivery: RecordingDelivery
        let controller: RecordingSessionController
        var events: [SessionEvent] = []
    }

    static func makeRig(engine: SimulatedSpeechEngine = SimulatedSpeechEngine(loadDelay: .milliseconds(50)),
                        source: ScriptedAudioSource = ScriptedAudioSource(chunkDuration: 0.05),
                        delivery: RecordingDelivery = RecordingDelivery(),
                        settings: VoiceSettings = fastSettings(),
                        retryRetention: Duration = .seconds(60)) -> (Rig, EventLog) {
        let controller = RecordingSessionController(engine: engine, audioSource: source, delivery: delivery,
                                                    settings: settings, retryRetention: retryRetention)
        let log = EventLog()
        controller.onEvent = { log.events.append($0) }
        return (Rig(engine: engine, source: source, delivery: delivery, controller: controller), log)
    }

    @MainActor final class EventLog {
        var events: [SessionEvent] = []
    }

    @Test func 完整流程_预览后送达一次() async {
        let (rig, log) = Self.makeRig()
        let controller = rig.controller
        controller.start()
        #expect(controller.phase == .recording)
        await waitUntil(3, "出现预览") { !controller.previewText.isEmpty }
        controller.stop()
        #expect(controller.phase == .finishing, "按结束后应立刻进入收尾")
        await waitUntil(3, "回到空闲") { controller.phase == .idle }

        let texts = await rig.delivery.texts
        #expect(texts.count == 1)
        #expect(texts.first?.isEmpty == false)
        #expect(log.events == [.delivered(.inserted)])
        #expect(controller.previewText.isEmpty)
        let requests = await rig.engine.requests
        #expect(requests.contains(.preview))
        #expect(requests.last == .final)
        #expect(requests.filter { $0 == .final }.count == 1)
    }

    @Test func 模型未就绪时先录音_就绪后补送() async {
        let engine = SimulatedSpeechEngine(loadDelay: .milliseconds(600))
        let (rig, _) = Self.makeRig(engine: engine)
        let controller = rig.controller
        controller.start()
        try? await Task.sleep(for: .milliseconds(250))
        #expect(controller.engineState == .loading)
        #expect(controller.recordedDuration > 0.1, "模型加载期间也要在录音")
        controller.stop()
        await waitUntil(3, "回到空闲") { controller.phase == .idle }
        #expect(await rig.delivery.texts.count == 1)
        #expect(controller.engineState == .ready)
    }

    @Test func 尾音计入最终识别() async {
        let (rig, _) = Self.makeRig()
        let controller = rig.controller
        controller.start()
        try? await Task.sleep(for: .milliseconds(400))
        let atStop = controller.recordedDuration
        controller.stop()
        await waitUntil(3, "回到空闲") { controller.phase == .idle }
        // 尾音 0.2 秒，允许调度误差。
        #expect(controller.recordedDuration >= atStop + 0.12)
        let text = await rig.delivery.texts.first ?? ""
        let expected = Int((controller.recordedDuration * SimulatedSpeechEngine.charactersPerSecond).rounded(.up))
        #expect(text.count == expected, "最终文字应覆盖含尾音的全部录音")
    }

    @Test func 取消后迟到结果不影响下一次() async {
        let engine = SimulatedSpeechEngine(loadDelay: .milliseconds(10), recognitionDelay: .milliseconds(400))
        let settings = VoiceSettings(engine: .simulated,
                                     session: SessionSettings(previewEnabled: false, tailDuration: 0.05,
                                                              idleUnloadAfter: nil))
        let (rig, log) = Self.makeRig(engine: engine, settings: settings)
        let controller = rig.controller
        controller.start()
        try? await Task.sleep(for: .milliseconds(200))
        controller.stop()
        await waitUntil(3, "进入识别") { controller.phase == .transcribing }
        #expect(controller.cancel())
        #expect(controller.phase == .idle)
        try? await Task.sleep(for: .milliseconds(600))
        #expect(await rig.delivery.texts.isEmpty, "取消后不应送达")

        controller.start()
        try? await Task.sleep(for: .milliseconds(200))
        controller.stop()
        await waitUntil(3, "第二次回到空闲") { controller.phase == .idle && log.events.count == 2 }
        #expect(await rig.delivery.texts.count == 1)
        #expect(log.events.first == .cancelled)
    }

    @Test func 识别失败保留录音_可重试() async {
        let engine = SimulatedSpeechEngine(loadDelay: .milliseconds(10))
        await engine.failNextRecognitions(1)
        var settings = Self.fastSettings()
        settings.session.previewEnabled = false
        let (rig, _) = Self.makeRig(engine: engine, settings: settings)
        let controller = rig.controller
        controller.start()
        try? await Task.sleep(for: .milliseconds(300))
        controller.stop()
        await waitUntil(3, "进入失败") { if case .failed = controller.phase { true } else { false } }
        guard case let .failed(failure) = controller.phase else { return }
        #expect(failure.kind == .recognition)
        #expect(failure.canRetry)
        controller.retry()
        await waitUntil(3, "重试后回到空闲") { controller.phase == .idle }
        #expect(await rig.delivery.texts.count == 1)
    }

    @Test func 麦克风中断保留录音_可重试() async {
        let source = ScriptedAudioSource(chunkDuration: 0.05, interruptAfterChunks: 6)
        let (rig, _) = Self.makeRig(source: source)
        let controller = rig.controller
        controller.start()
        await waitUntil(3, "进入失败") { if case .failed = controller.phase { true } else { false } }
        guard case let .failed(failure) = controller.phase else { return }
        #expect(failure.kind == .audioInterrupted)
        #expect(failure.audioReason == .deviceDisconnected)
        #expect(failure.canRetry)
        controller.retry()
        await waitUntil(3, "重试后回到空闲") { controller.phase == .idle }
        let text = await rig.delivery.texts.first ?? ""
        #expect(text.count == Int((0.3 * SimulatedSpeechEngine.charactersPerSecond).rounded(.up)))
    }

    @Test func 收尾阶段设备断开也保留音频供重试() async {
        let source = ScriptedAudioSource(chunkDuration: 0.05, interruptAfterChunks: 4)
        let (rig, log) = Self.makeRig(source: source)
        rig.controller.start()
        await waitUntil(3, "收到首块音频") { rig.controller.recordedDuration > 0 }
        rig.controller.stop()
        await waitUntil(3, "报告收尾中断") { !log.events.isEmpty }
        guard case let .failed(failure) = rig.controller.phase else {
            Issue.record("设备在尾音阶段断开后应进入失败态")
            return
        }
        #expect(failure.kind == .audioInterrupted)
        #expect(failure.canRetry)
        rig.controller.retry()
        await waitUntil(3, "重试后送达") { rig.controller.phase == .idle }
        #expect(await rig.delivery.texts.count == 1)
    }

    @Test func 麦克风打不开时不能重试() async {
        let source = ScriptedAudioSource()
        await source.failNextStart(with: .permissionDenied)
        let (rig, _) = Self.makeRig(source: source)
        rig.controller.start()
        await waitUntil(3, "进入失败") { if case .failed = rig.controller.phase { true } else { false } }
        guard case let .failed(failure) = rig.controller.phase else { return }
        #expect(failure.kind == .audioStart)
        #expect(failure.audioReason == .permissionDenied)
        #expect(!failure.canRetry)
    }

    @Test func 麦克风打不开时带上具体原因() async {
        let source = ScriptedAudioSource()
        await source.failNextStart(with: .deviceUnavailable(.deviceNotFound))
        let (rig, _) = Self.makeRig(source: source)
        rig.controller.start()
        await waitUntil(3, "进入失败") { if case .failed = rig.controller.phase { true } else { false } }
        guard case let .failed(failure) = rig.controller.phase else { return }
        #expect(failure.kind == .audioStart)
        #expect(failure.audioReason == .deviceNotFound)
        #expect(!failure.canRetry)
    }

    @Test func 送达失败重试时不再识别() async {
        let (rig, _) = Self.makeRig(delivery: RecordingDelivery(failures: 1))
        let controller = rig.controller
        controller.start()
        try? await Task.sleep(for: .milliseconds(300))
        controller.stop()
        await waitUntil(3, "进入失败") { if case .failed = controller.phase { true } else { false } }
        guard case let .failed(failure) = controller.phase else { return }
        #expect(failure.kind == .delivery)
        #expect(failure.message == "文字送达失败")
        #expect(controller.previewText.isEmpty)
        let finalsBefore = await rig.engine.requests.filter { $0 == .final }.count
        controller.retry()
        controller.retry()
        await waitUntil(3, "重试后回到空闲") { controller.phase == .idle }
        #expect(await rig.delivery.texts.count == 1)
        #expect(await rig.engine.requests.filter { $0 == .final }.count == finalsBefore)
    }

    @Test func 退回剪贴板时事件带上送达方式() async {
        let (rig, log) = Self.makeRig(delivery: RecordingDelivery(method: .copiedToClipboard))
        let controller = rig.controller
        controller.start()
        try? await Task.sleep(for: .milliseconds(300))
        controller.stop()
        await waitUntil(3, "回到空闲") { controller.phase == .idle }
        let text = await rig.delivery.texts.first ?? ""
        #expect(!text.isEmpty)
        #expect(log.events == [.delivered(.copiedToClipboard)])
    }

    @Test func 连续三次预览失败时停止预览并继续出最终文字() async {
        let engine = SimulatedSpeechEngine(loadDelay: .zero, recognitionDelay: .zero)
        await engine.failNextRecognitions(3)
        let (rig, _) = Self.makeRig(engine: engine)
        rig.controller.start()
        await waitUntil(3, "第三次预览失败") { await engine.requests.count == 3 }
        try? await Task.sleep(for: .milliseconds(300))
        #expect(await engine.requests == [.preview, .preview, .preview])
        #expect(rig.controller.previewText.isEmpty)
        #expect(rig.controller.phase == .recording)
        rig.controller.stop()
        await waitUntil(3, "最终识别结束") { rig.controller.phase == .idle }
        #expect(await rig.delivery.texts.count == 1)
    }

    @Test func 清理后的预览缓存不会被晚到结果重建() {
        let context = PreviewTranscriptionContext()
        context.advance(.init(endSample: 100, text: "合成前缀"), after: 0)
        #expect(context.snapshot()?.endSample == 100)
        context.discard()
        context.advance(.init(endSample: 200, text: "合成迟到前缀"), after: 100)
        #expect(context.snapshot() == nil)
    }

    @Test func 后处理对预览和最终结果一致生效() async {
        var settings = Self.fastSettings()
        settings.textProcessing.replacements = [.init(from: "模拟", to: "仿真")]
        let (rig, _) = Self.makeRig(settings: settings)
        let controller = rig.controller
        controller.start()
        await waitUntil(3, "预览出现替换后的词") { controller.previewText.contains("仿真") }
        controller.stop()
        await waitUntil(3, "回到空闲") { controller.phase == .idle }
        let text = await rig.delivery.texts.first ?? ""
        #expect(text.contains("仿真"))
        #expect(!text.contains("模拟"))
    }

    @Test func 闲置后释放引擎() async {
        let (rig, _) = Self.makeRig(settings: Self.fastSettings(idleUnloadAfter: 0.2))
        let controller = rig.controller
        controller.start()
        try? await Task.sleep(for: .milliseconds(200))
        controller.stop()
        await waitUntil(3, "回到空闲") { controller.phase == .idle }
        #expect(controller.engineState == .ready)
        await waitUntil(3, "引擎被释放") { controller.engineState == .unloaded }
        #expect(await rig.engine.state == .unloaded)
    }

    @Test func 重试期限到时丢弃录音或文字() async {
        for deliveryFails in [false, true] {
            let engine = SimulatedSpeechEngine(loadDelay: .milliseconds(10))
            if !deliveryFails { await engine.failNextRecognitions(1) }
            var settings = Self.fastSettings()
            settings.session.previewEnabled = false
            let (rig, log) = Self.makeRig(engine: engine, delivery: RecordingDelivery(failures: deliveryFails ? 1 : 0),
                                          settings: settings, retryRetention: .milliseconds(150))
            let controller = rig.controller
            controller.start()
            await waitUntil(3, "已有录音") { controller.recordedDuration > 0 }
            controller.stop()
            await waitUntil(3, "重试已过期") { log.events.count == 2 }
            guard case let .failed(failure) = controller.phase else {
                Issue.record("到期后应留在失败态")
                continue
            }
            #expect(!failure.canRetry)
            #expect(controller.recordedDuration == 0)
            #expect(controller.previewText.isEmpty)
            controller.retry()
            #expect(controller.phase == .failed(failure))
            #expect(await rig.delivery.texts.isEmpty)
        }
    }

    @Test func 退出立即清理并隔离迟到结果() async {
        let (rig, log) = Self.makeRig()
        let controller = rig.controller
        controller.start()
        await waitUntil(3, "已录音并预览") { controller.recordedDuration > 0 && !controller.previewText.isEmpty }
        controller.stop()
        controller.shutdown()
        controller.shutdown()
        #expect(controller.phase == .idle)
        #expect(controller.previewText.isEmpty)
        #expect(controller.recordedDuration == 0)
        #expect(controller.audioLevel == 0)
        controller.start()
        try? await Task.sleep(for: .milliseconds(300))
        #expect(controller.phase == .idle)
        #expect(log.events.isEmpty)
        #expect(await rig.delivery.texts.isEmpty)
    }

    @Test func 同一轮取消后马上开始仍能录音() async {
        let (rig, _) = Self.makeRig()
        rig.controller.start()
        #expect(rig.controller.cancel())
        rig.controller.start()
        await waitUntil(3, "第二次启动录到音频") { rig.controller.recordedDuration > 0 }
        #expect(rig.controller.cancel())
    }

    @Test func 空闲时取消无效() {
        let (rig, log) = Self.makeRig()
        #expect(!rig.controller.cancel())
        #expect(log.events.isEmpty)
    }
}
