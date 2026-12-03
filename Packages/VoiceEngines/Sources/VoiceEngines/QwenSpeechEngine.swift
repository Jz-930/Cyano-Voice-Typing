import Foundation
import MLX
import MLXNN
import Qwen3ASR
import VoiceCore

/// 千问 Qwen3-ASR 识别引擎，只从本地模型目录加载，不联网。
///
/// actor 的执行器是一条专用串行队列：MLX 的推理是长时间的同步调用，
/// 放在专用队列上不占主线程，也不占 Swift 并发的协作线程池。
public actor QwenSpeechEngine: SpeechEngine {
    /// MLX 缓存默认上限 1 GiB。依赖库对 1.7B 自带的上限是 min(4 GiB, 物理内存 1/4)，
    /// 加载前设好这里的值，依赖库会取两者中较小的。
    public static let defaultCacheLimitBytes = 1 << 30

    public nonisolated let model: EngineModel
    private let directory: URL
    private let cacheLimitBytes: Int
    private let queue: DispatchSerialQueue

    public private(set) var state: EngineState = .unloaded
    private var recognizer: Qwen3ASRModel?
    private var loadTask: Task<Void, Error>?
    /// 每次开始加载或释放都加一，迟到的加载结果凭它识别并丢弃。
    private var generation = 0

    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    /// - Parameters:
    ///   - model: 要加载的模型。
    ///   - modelsRoot: 模型根目录，模型在 `modelsRoot/<model.id>/` 下。
    ///   - cacheLimitBytes: MLX 缓存上限。
    public init(model: EngineModel, modelsRoot: URL, cacheLimitBytes: Int = defaultCacheLimitBytes) {
        self.model = model
        directory = model.directory(in: modelsRoot)
        self.cacheLimitBytes = cacheLimitBytes
        queue = DispatchSerialQueue(label: "com.cyano.voicetyping.engine.qwen", qos: .userInitiated)
    }

    /// 模型目录里是否有加载必需的文件。只查文件是否存在，不校验内容。
    public nonisolated static func isInstalled(at directory: URL) -> Bool {
        let fm = FileManager.default
        func exists(_ name: String) -> Bool { fm.fileExists(atPath: directory.appending(path: name).path) }
        let weights = exists("model.safetensors") || exists("model.safetensors.index.json")
        return weights && exists("vocab.json") && exists("merges.txt") && exists("tokenizer_config.json")
    }

    public func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        if recognizer != nil { return }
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
        defer {
            if generation == current { loadTask = nil }
        }
        do {
            guard Self.isInstalled(at: directory) else {
                throw EngineError.modelNotInstalled(path: directory.path)
            }
            try Task.checkCancellation()
            MLX.Memory.cacheLimit = cacheLimitBytes
            let loaded = try await Qwen3ASRModel.fromPretrained(
                modelId: model.id, cacheDir: directory, offlineMode: true
            ) { fraction, _ in progress(fraction) }
            // 依赖库加载后权重仍是惰性的（实测加载 0.45 秒、内存只涨 0.07 GiB），真正读盘落到第一次识别上。
            // 这里强制把权重算出来，让"就绪"名副其实。只实体化权重，不做推理预热（预热会抬高内存峰值，见 D106）。
            try Task.checkCancellation()
            var weights = loaded.audioEncoder.parameters().flattened().map(\.1)
            if let decoder = loaded.textDecoder {
                weights += decoder.parameters().flattened().map(\.1)
            }
            MLX.eval(weights)
            progress(1)
            // 加载期间被释放或被新一轮加载取代：结果作废。
            guard generation == current, !Task.isCancelled else {
                loaded.unload()
                throw CancellationError()
            }
            recognizer = loaded
            state = .ready
        } catch {
            if generation == current {
                state = error is CancellationError ? .unloaded : .failed(error.localizedDescription)
            }
            if error is CancellationError || error is EngineError { throw error }
            throw EngineError.loadFailed(error.localizedDescription)
        }
    }

    public func transcribe(_ request: TranscriptionRequest) async throws -> Transcription {
        guard let recognizer else { throw EngineError.notReady }
        guard !request.samples.isEmpty else { throw EngineError.emptyAudio }
        try Task.checkCancellation()
        let options = QwenDecoding.options(for: request)
        let started = ContinuousClock.now
        let text: String
        do {
            text = try recognizer.transcribeCheckingCancellation(
                audio: request.samples, sampleRate: SpeechAudio.sampleRate, options: options)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw EngineError.recognitionFailed(error.localizedDescription)
        }
        let elapsed = started.duration(to: .now)
        return Transcription(text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                             audioDuration: request.audioDuration,
                             processingDuration: Double(elapsed.components.seconds)
                                 + Double(elapsed.components.attoseconds) / 1e18)
    }

    public func unload() {
        generation += 1
        loadTask?.cancel()
        loadTask = nil
        recognizer?.unload()
        recognizer = nil
        MLX.Memory.clearCache()
        state = .unloaded
    }
}
