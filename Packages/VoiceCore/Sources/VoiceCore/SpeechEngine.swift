import Foundation

/// 识别引擎接口。
///
/// 实现要求：
/// - 加载和识别都不占主线程（引擎是 actor，具体实现可以把执行器放到专用队列上）。
/// - 识别要响应任务取消：调用方取消任务后尽快抛出 `CancellationError`，不返回半截结果。
/// - `prepare` 可以重复调用：已就绪时立即返回，正在加载时等待同一次加载。
/// - `unload` 之后迟到的加载结果要丢弃，不得把引擎重新置为就绪。
public protocol SpeechEngine: Actor {
    /// 引擎使用的模型。
    nonisolated var model: EngineModel { get }

    /// 当前状态。
    var state: EngineState { get }

    /// 加载模型。`progress` 取值 0...1，可能在任意线程回调。
    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws

    /// 识别一段 16 kHz 单声道音频。
    func transcribe(_ request: TranscriptionRequest) async throws -> Transcription

    /// 释放模型占用的内存，并取消正在进行的加载。
    func unload() async
}

public extension SpeechEngine {
    /// 不关心进度时的加载入口。
    func prepare() async throws {
        try await prepare(progress: { _ in })
    }
}

/// 引擎状态。
public enum EngineState: Sendable, Equatable {
    /// 没有加载，或已释放。
    case unloaded
    /// 正在加载。
    case loading
    /// 可以识别。
    case ready
    /// 上一次加载失败，附原因。可以再次 `prepare` 重试。
    case failed(String)
}

/// 识别引擎的错误。
public enum EngineError: Error, Sendable, Equatable {
    /// 模型目录不存在或缺少必需文件。
    case modelNotInstalled(path: String)
    /// 还没加载完成就调用了识别。
    case notReady
    /// 音频为空。
    case emptyAudio
    /// 加载失败。
    case loadFailed(String)
    /// 识别失败。
    case recognitionFailed(String)
}

extension EngineError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .modelNotInstalled(path): "识别模型未安装或不完整：\(path)"
        case .notReady: "识别模型尚未就绪"
        case .emptyAudio: "没有可识别的音频"
        case let .loadFailed(reason): "识别模型加载失败：\(reason)"
        case let .recognitionFailed(reason): "识别失败：\(reason)"
        }
    }
}
