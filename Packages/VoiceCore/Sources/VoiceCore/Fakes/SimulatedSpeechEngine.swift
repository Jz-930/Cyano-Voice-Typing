import Foundation

/// 模拟引擎：不加载模型，按音频时长返回一段固定文字的前缀，耗时可调。
/// 用于自动测试、界面开发和没有模型时的演示。行为遵守 `SpeechEngine` 的全部约定（取消、迟到结果丢弃）。
public actor SimulatedSpeechEngine: SpeechEngine {
    /// 每秒音频输出几个字，模拟边说边变长的预览。
    public static let charactersPerSecond = 4.0
    public static let defaultScript = "这是模拟识别的结果，用来在没有模型的时候演示预览和最终文字的效果。说得越久，文字越长，结束后整段一次输入。"

    public nonisolated let model = EngineModel(id: "simulated", displayName: "模拟引擎", approximateBytes: 0)

    public private(set) var state: EngineState = .unloaded
    /// 收到过的识别请求的用途，按顺序记录，测试用。
    public private(set) var requests: [TranscriptionRequest.Purpose] = []

    private let loadDelay: Duration
    private let recognitionDelay: Duration
    private let script: String
    private var loadFailure: EngineError?
    private var recognitionFailures: Int = 0
    private var loadTask: Task<Void, Error>?
    private var generation = 0

    /// - Parameters:
    ///   - loadDelay: 模拟加载耗时。
    ///   - recognitionDelay: 每次识别的耗时。
    ///   - script: 输出文字的来源，按音频时长截取前缀。
    public init(loadDelay: Duration = .milliseconds(300), recognitionDelay: Duration = .milliseconds(80),
                script: String = SimulatedSpeechEngine.defaultScript) {
        self.loadDelay = loadDelay
        self.recognitionDelay = recognitionDelay
        self.script = script
    }

    /// 让下一次加载失败。
    public func failNextLoad(with error: EngineError = .loadFailed("模拟加载失败")) {
        loadFailure = error
    }

    /// 让接下来 `count` 次识别失败。
    public func failNextRecognitions(_ count: Int = 1) {
        recognitionFailures = count
    }

    public func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        try Task.checkCancellation()
        if state == .ready { return }
        let task: Task<Void, Error>
        if let loadTask {
            task = loadTask
        } else {
            generation += 1
            let current = generation
            state = .loading
            task = Task { try await self.load(generation: current, progress: progress) }
            loadTask = task
        }
        try await task.value
    }

    private func load(generation current: Int, progress: @escaping @Sendable (Double) -> Void) async throws {
        defer { if generation == current { loadTask = nil } }
        do {
            progress(0)
            try await Task.sleep(for: loadDelay)
            if let failure = loadFailure {
                loadFailure = nil
                throw failure
            }
            guard generation == current else { throw CancellationError() }
            progress(1)
            state = .ready
        } catch {
            if generation == current {
                state = error is CancellationError ? .unloaded : .failed(error.localizedDescription)
            }
            throw error
        }
    }

    public func transcribe(_ request: TranscriptionRequest) async throws -> Transcription {
        guard state == .ready else { throw EngineError.notReady }
        guard !request.samples.isEmpty else { throw EngineError.emptyAudio }
        requests.append(request.purpose)
        let started = ContinuousClock.now
        try await Task.sleep(for: recognitionDelay)
        if recognitionFailures > 0 {
            recognitionFailures -= 1
            throw EngineError.recognitionFailed("模拟识别失败")
        }
        let count = Int((request.audioDuration * Self.charactersPerSecond).rounded(.up))
        let text = String(repeating: script, count: count / max(1, script.count) + 1).prefix(count)
        let elapsed = started.duration(to: .now)
        return Transcription(text: String(text), audioDuration: request.audioDuration,
                             processingDuration: Double(elapsed.components.seconds)
                                 + Double(elapsed.components.attoseconds) / 1e18)
    }

    public func unload() {
        generation += 1
        loadTask?.cancel()
        loadTask = nil
        state = .unloaded
    }
}
