import CryptoKit
import Foundation
import VoiceCore

/// 只接受构建清单中固定的两款量化模型。文件头摘要覆盖张量名、量化类型、形状和数据区偏移。
/// 构建期的完整文件哈希和应用签名仍负责数据区完整性。
enum QwenCheckpoint {
    struct Layout {
        let fileSize: UInt64
        let headerSize: Int
        let headerSHA256: String
        let indexSize: Int
        let indexSHA256: String
    }

    static func layout(for modelID: String) -> Layout? {
        // 从 Tools/integration/models.sha256 校验过的权重读取文件头，不从待加载目录推导预期值。
        switch modelID {
        case EngineModel.qwen3ASR1_7B8bit.id:
            Layout(fileSize: 2_463_307_541, headerSize: 125_453,
                   headerSHA256: "81354d5ef7fe74303f1d2e05d0264f5f5dde4a96ffb0f143712fc5def89a6e6f",
                   indexSize: 78_968, indexSHA256: "0a5d0ec11188602242ff81a9969883d0fdeb98cd5d85cd1413089d897c201af5")
        case EngineModel.qwen3ASR0_6B8bit.id:
            Layout(fileSize: 1_006_229_426, headerSize: 112_554,
                   headerSHA256: "93f2f7fc1b2053abd1d0dbaf0c45dc4813be342ca18bcba61deda656cbe12786",
                   indexSize: 71_815, indexSHA256: "caa32ece76c395ba241533eb4aceb0efbc72488ef3d8d2fd3c677ce068dad57d")
        default: nil
        }
    }

    static let weightsName = "model.safetensors"
    private static let indexName = "model.safetensors.index.json"

    static func validate(_ modelID: String, in directory: URL) throws {
        guard let layout = layout(for: modelID) else {
            throw EngineError.loadFailed("不支持此识别模型的权重布局")
        }
        do {
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            let weightFiles = files.filter { $0.pathExtension == "safetensors" }
            guard weightFiles.count == 1, let weights = weightFiles.first, weights.lastPathComponent == weightsName,
                  try validWeights(weights, layout: layout) else {
                throw EngineError.loadFailed("本地模型权重的长度或张量布局不匹配")
            }
            // 开发镜像可省略单文件索引。有索引时必须指向发布的那一个文件。
            if let index = files.first(where: { $0.lastPathComponent == indexName }) {
                guard try matches(index, size: layout.indexSize, sha256: layout.indexSHA256) else {
                    throw EngineError.loadFailed("本地模型权重索引不匹配")
                }
            }
        } catch let error as EngineError {
            throw error
        } catch {
            throw EngineError.loadFailed("无法读取本地模型权重")
        }
    }

    private static func validWeights(_ url: URL, layout: Layout) throws -> Bool {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { return false }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard try file.seekToEnd() == layout.fileSize else { return false }
        try file.seek(toOffset: 0)
        // safetensors 以八字节小端长度开头。只按发布清单中的固定长度读取。
        guard let length = try file.read(upToCount: MemoryLayout<UInt64>.size),
              length.count == MemoryLayout<UInt64>.size,
              UInt64(littleEndian: length.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }) == layout.headerSize,
              let header = try file.read(upToCount: layout.headerSize), header.count == layout.headerSize else {
            return false
        }
        return digest(header) == layout.headerSHA256
    }

    private static func matches(_ url: URL, size: Int, sha256: String) throws -> Bool {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { return false }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard try file.seekToEnd() == size else { return false }
        try file.seek(toOffset: 0)
        guard let data = try file.read(upToCount: size), data.count == size else { return false }
        return digest(data) == sha256
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
