import Foundation

/// 一个可用的识别模型。只是描述，不含加载逻辑。
public struct EngineModel: Sendable, Hashable, Identifiable, Codable {
    /// Hugging Face 上的仓库名，同时是本地 `models/` 下的相对目录，例如 `aufklarer/Qwen3-ASR-1.7B-MLX-8bit`。
    public let id: String
    /// 给用户看的名字。
    public let displayName: String
    /// 磁盘上大约占用的字节数，用于下载前提示。
    public let approximateBytes: Int64

    public init(id: String, displayName: String, approximateBytes: Int64) {
        self.id = id
        self.displayName = displayName
        self.approximateBytes = approximateBytes
    }

    /// 相对模型根目录的子目录。
    public func directory(in modelsRoot: URL) -> URL {
        modelsRoot.appending(path: id, directoryHint: .isDirectory)
    }
}

public extension EngineModel {
    /// 主力模型：千问 1.7B 8 位。
    static let qwen3ASR1_7B8bit = EngineModel(
        id: "aufklarer/Qwen3-ASR-1.7B-MLX-8bit", displayName: "千问 1.7B（8 位）",
        approximateBytes: 2_470_000_000)

    /// 轻量模型：千问 0.6B 8 位。
    static let qwen3ASR0_6B8bit = EngineModel(
        id: "aufklarer/Qwen3-ASR-0.6B-MLX-8bit", displayName: "千问 0.6B（8 位）",
        approximateBytes: 1_010_000_000)

    /// 已支持的模型，主力在前。
    static let supported: [EngineModel] = [.qwen3ASR1_7B8bit, .qwen3ASR0_6B8bit]
}
