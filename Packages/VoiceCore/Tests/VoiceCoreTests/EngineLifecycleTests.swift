import Foundation
import Testing
@testable import VoiceCore

/// 手工放行加载和释放，可重现等待期间另一项操作进入的交错。
private actor GatedEngine: SpeechEngine {
    nonisolated let model: EngineModel
    private(set) var state: EngineState = .unloaded
    private(set) var prepareCount = 0
    private(set) var unloadCount = 0
    private var prepareGate: CheckedContinuation<Void, Never>?
    private var unloadGate: CheckedContinuation<Void, Never>?
    private let blockPrepare: Bool
    private let blockUnload: Bool
    private let preparationResult: EngineState

    init(_ id: String, blockPrepare: Bool = false, blockUnload: Bool = false, preparationResult: EngineState = .ready) {
        model = EngineModel(id: id, displayName: id, approximateBytes: 0)
        self.blockPrepare = blockPrepare
        self.blockUnload = blockUnload
        self.preparationResult = preparationResult
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        guard state != .ready else { return }
        prepareCount += 1
        state = .loading
        if blockPrepare { await withCheckedContinuation { prepareGate = $0 } }
        state = preparationResult
    }

    func allowPrepare() {
        prepareGate?.resume()
        prepareGate = nil
    }

    func transcribe(_ request: TranscriptionRequest) async throws -> Transcription {
        guard state == .ready else { throw EngineError.notReady }
        return Transcription(text: "新引擎文字", audioDuration: request.audioDuration, processingDuration: 0)
    }

    func unload() async {
        unloadCount += 1
        if blockUnload, unloadCount == 1 { await withCheckedContinuation { unloadGate = $0 } }
        state = .unloaded
    }

    func allowUnload() {
        unloadGate?.resume()
        unloadGate = nil
    }
}

@MainActor
struct EngineLifecycleTests {
    @Test func 旧加载完成时不会覆盖新引擎或清掉新任务() async {
        let old = GatedEngine("旧", blockPrepare: true, preparationResult: .failed("旧加载晚到"))
        let new = GatedEngine("新", blockPrepare: true)
        let controller = RecordingSessionController(engine: old, audioSource: ScriptedAudioSource(),
                                                    delivery: RecordingDelivery())
        controller.prepareEngine()
        await waitUntil(3, "旧引擎进入加载等待") { await old.prepareCount == 1 }
        await controller.replaceEngine(new)
        controller.prepareEngine()
        await waitUntil(3, "新引擎进入加载等待") { await new.prepareCount == 1 }
        await old.allowPrepare()
        await waitUntil(3, "旧引擎的迟到状态已产生") { await old.state == .failed("旧加载晚到") }

        controller.prepareEngine()
        #expect(controller.engineState == .loading)
        #expect(await new.prepareCount == 1)
        await new.allowPrepare()
        await waitUntil(3, "新引擎已就绪") { controller.engineState == .ready }
        controller.shutdown()
    }

    @Test func 等旧引擎释放期间已开始收音并交给新引擎() async {
        let old = GatedEngine("旧", blockUnload: true)
        let new = GatedEngine("新")
        let delivery = RecordingDelivery()
        let settings = RecordingSessionControllerTests.fastSettings()
        let controller = RecordingSessionController(engine: old, audioSource: ScriptedAudioSource(chunkDuration: 0.05),
                                                    delivery: delivery, settings: settings)
        let switching = Task { await controller.replaceEngine(new) }
        await waitUntil(3, "旧引擎开始释放") { await old.unloadCount == 1 }
        #expect(controller.engine.model == new.model)
        controller.start()
        await waitUntil(3, "切换时已经录音") { controller.recordedDuration > 0 }
        #expect(await new.prepareCount == 0)
        await old.allowUnload()
        await switching.value
        controller.stop()
        await waitUntil(3, "新引擎完成送达") { controller.phase == .idle }
        #expect(await delivery.texts == ["新引擎文字"])
        #expect(controller.engine.model == new.model)
        controller.shutdown()
    }

    @Test func 释放中开始录音会等待重载且保留开头() async {
        let engine = GatedEngine("同一个引擎", blockUnload: true)
        var settings = RecordingSessionControllerTests.fastSettings()
        settings.session.previewEnabled = false
        let delivery = RecordingDelivery()
        let controller = RecordingSessionController(engine: engine,
                                                    audioSource: ScriptedAudioSource(chunkDuration: 0.05),
                                                    delivery: delivery, settings: settings)
        controller.prepareEngine()
        await waitUntil(3, "起始模型已加载") { controller.engineState == .ready }
        let unloading = Task { await controller.unloadEngine() }
        await waitUntil(3, "正在释放") { await engine.unloadCount == 1 }
        controller.start()
        await waitUntil(3, "释放期间开始录音") { controller.recordedDuration > 0 }
        #expect(await engine.prepareCount == 1)
        controller.stop()
        try? await Task.sleep(for: .milliseconds(300))
        #expect(await delivery.texts.isEmpty)
        await engine.allowUnload()
        await unloading.value
        await waitUntil(3, "重载后送达") { controller.phase == .idle }
        #expect(await engine.prepareCount == 2)
        #expect(await delivery.texts.count == 1)
        controller.shutdown()
    }

    @Test func 等同一引擎释放的请求共用一次卸载() async {
        let engine = GatedEngine("释放去重", blockUnload: true)
        let controller = RecordingSessionController(engine: engine, audioSource: ScriptedAudioSource(),
            delivery: RecordingDelivery(), settings: RecordingSessionControllerTests.fastSettings())
        controller.prepareEngine()
        await waitUntil(3, "已有可释放的模型") { controller.engineState == .ready }
        let first = Task { await controller.unloadEngine() }
        await waitUntil(3, "第一次卸载等待中") { await engine.unloadCount == 1 }
        let second = Task { await controller.unloadEngine() }
        try? await Task.sleep(for: .milliseconds(30))
        await engine.allowUnload()
        await first.value
        await second.value
        #expect(await engine.unloadCount == 1)
        #expect(controller.engineState == .unloaded)
        controller.shutdown()
    }

    @Test func 修改闲置时长会撤掉旧计时并按新设置释放() async {
        let settings = RecordingSessionControllerTests.fastSettings(idleUnloadAfter: 0.2)
        let (rig, _) = RecordingSessionControllerTests.makeRig(settings: settings)
        let controller = rig.controller
        controller.prepareEngine()
        await waitUntil(3, "预加载完成") { controller.engineState == .ready }
        controller.settings.session.idleUnloadAfter = nil
        try? await Task.sleep(for: .milliseconds(300))
        #expect(controller.engineState == .ready)
        controller.settings.session.idleUnloadAfter = 0.05
        await waitUntil(3, "按新设置释放") { controller.engineState == .unloaded }
        controller.shutdown()
    }

    @Test func 录音时内存压力延后到失败闲置且仍可重试() async {
        let engine = SimulatedSpeechEngine(loadDelay: .milliseconds(10))
        let source = ScriptedAudioSource(chunkDuration: 0.05, interruptAfterChunks: 5)
        let (rig, _) = RecordingSessionControllerTests.makeRig(engine: engine, source: source)
        let controller = rig.controller
        controller.start()
        await waitUntil(3, "录音中模型就绪") { controller.engineState == .ready && controller.recordedDuration > 0 }
        controller.handleMemoryPressure()
        #expect(controller.engineState == .ready)
        await waitUntil(3, "录音中断后模型已提前释放") {
            if case .failed(let failure) = controller.phase {
                return failure.canRetry && controller.engineState == .unloaded
            }
            return false
        }
        controller.retry()
        await waitUntil(3, "重新加载后送达") { controller.phase == .idle }
        #expect(await rig.delivery.texts.count == 1)
        controller.shutdown()
    }

    @Test func 失败重试到期后模型按闲置设置释放() async {
        let source = ScriptedAudioSource(chunkDuration: 0.05, interruptAfterChunks: 3)
        let settings = RecordingSessionControllerTests.fastSettings(idleUnloadAfter: 0.25)
        let (rig, _) = RecordingSessionControllerTests.makeRig(source: source, settings: settings,
                                                                retryRetention: .milliseconds(80))
        rig.controller.start()
        await waitUntil(3, "重试期限已过且模型释放") {
            if case .failed(let failure) = rig.controller.phase {
                return !failure.canRetry && rig.controller.engineState == .unloaded
            }
            return false
        }
        #expect(rig.controller.recordedDuration == 0)
        rig.controller.shutdown()
    }
}
