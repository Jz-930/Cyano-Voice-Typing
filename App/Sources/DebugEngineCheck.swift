#if DEBUG
import VoiceCore

/// 人工放行测试用的加载、卸载和剪贴板步骤。回归用例不加载模型，不调用真实录音。
actor DebugStepGate {
    private var released = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    var hasWaiter: Bool { !waiting.isEmpty }

    func wait() async {
        guard !released else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func allow() {
        released = true
        waiting.forEach { $0.resume() }
        waiting.removeAll()
    }
}

actor DebugGatedEngine: SpeechEngine {
    static let firstSample: Float = 0.75
    nonisolated let model: EngineModel
    private(set) var state: VoiceCore.EngineState = .unloaded
    private(set) var keptFirstSample = false
    private let unloadGate: DebugStepGate?
    private let loadGate: DebugStepGate?

    init(model: EngineModel, unloadGate: DebugStepGate? = nil, loadGate: DebugStepGate? = nil) {
        self.model = model
        self.unloadGate = unloadGate
        self.loadGate = loadGate
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        state = .loading
        await loadGate?.wait()
        try Task.checkCancellation()
        state = .ready
    }

    func transcribe(_ request: TranscriptionRequest) async throws -> Transcription {
        if request.purpose == .final { keptFirstSample = request.samples.first == Self.firstSample }
        return Transcription(text: "隔离测试结果", audioDuration: request.audioDuration, processingDuration: 0)
    }

    func unload() async {
        await unloadGate?.wait()
        state = .unloaded
    }
}
#endif
