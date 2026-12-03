import Foundation
import Testing
import VoiceCore
@testable import VoiceEngines

struct QwenCheckpointTests {
    enum Defect: CaseIterable {
        case empty
        case irrelevantTensor
        case missingWeight
        case wrongShape
    }

    @Test(arguments: EngineModel.supported, Defect.allCases)
    func 损坏权重无法就绪或识别(model: EngineModel, defect: Defect) async throws {
        let root = try fixture(model: model, defect: defect)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = QwenSpeechEngine(model: model, modelsRoot: root)
        #expect(QwenSpeechEngine.isInstalled(at: model.directory(in: root)))
        await #expect(throws: EngineError.loadFailed("本地模型权重的长度或张量布局不匹配")) {
            try await engine.prepare()
        }
        guard case .failed = await engine.state else {
            Issue.record("损坏权重必须进入失败态")
            return
        }
        await #expect(throws: EngineError.notReady) {
            try await engine.transcribe(TranscriptionRequest(samples: [0.1]))
        }
    }

    @Test(.enabled(if: QwenModelSmokeTests.enabled, "需要随包模型夹具"), arguments: EngineModel.supported)
    func 权重头内的单处变化和额外权重都会被拒绝(model: EngineModel) throws {
        let originalRoot = URL(filePath: try #require(QwenModelSmokeTests.environment["CYANO_MODELS_ROOT"]),
                               directoryHint: .isDirectory)
        let input = try FileHandle(forReadingFrom: model.directory(in: originalRoot).appending(path: QwenCheckpoint.weightsName))
        defer { try? input.close() }
        let layout = try #require(QwenCheckpoint.layout(for: model.id))
        try input.seek(toOffset: 8)
        let bytes = try input.read(upToCount: layout.headerSize)
        let data = try #require(bytes)
        let header = try #require(String(data: data, encoding: .utf8))
        let needle = "model.embed_tokens.weight"
        let keyRange = try #require(header.range(of: needle))
        let tail = header[keyRange.upperBound...]
        let packed = model == .qwen3ASR1_7B8bit ? 512 : 256
        let shapeRange = try #require(tail.range(of: "[151936,\(packed)]"))
        let badKey = header.replacingCharacters(in: keyRange, with: "model.embed_tokens.weighx")
        let badShape = header.replacingCharacters(in: shapeRange, with: "[\(packed),151936]")

        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let directory = model.directory(in: root)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for altered in [badKey, badShape] {
            #expect(altered.utf8.count == layout.headerSize)
            try write(to: directory.appending(path: QwenCheckpoint.weightsName),
                      header: Data(altered.utf8), fileSize: layout.fileSize)
            #expect(throws: EngineError.loadFailed("本地模型权重的长度或张量布局不匹配")) {
                try QwenCheckpoint.validate(model.id, in: directory)
            }
        }

        // 保持权重头合法，另放入加载器可能扫描的文件或索引。
        try write(to: directory.appending(path: QwenCheckpoint.weightsName), header: data, fileSize: layout.fileSize)
        let extra = directory.appending(path: "alternate.safetensors")
        try write(to: extra, header: Data("{}      ".utf8), fileSize: 16)
        #expect(throws: EngineError.loadFailed("本地模型权重的长度或张量布局不匹配")) {
            try QwenCheckpoint.validate(model.id, in: directory)
        }
        try FileManager.default.removeItem(at: extra)
        var index = Data(#"{"weight_map":{"fixture":"alternate.safetensors"}}"#.utf8)
        index.append(Data(repeating: 0x20, count: layout.indexSize - index.count))
        try index.write(to: directory.appending(path: "model.safetensors.index.json"))
        #expect(throws: EngineError.loadFailed("本地模型权重索引不匹配")) {
            try QwenCheckpoint.validate(model.id, in: directory)
        }
    }

    @MainActor
    @Test(arguments: Defect.allCases)
    func 损坏权重的会话不会送达(defect: Defect) async throws {
        let model = EngineModel.qwen3ASR1_7B8bit
        let root = try fixture(model: model, defect: defect)
        defer { try? FileManager.default.removeItem(at: root) }
        let delivery = DeliveryProbe()
        let engine = QwenSpeechEngine(model: model, modelsRoot: root)
        let settings = VoiceSettings(session: SessionSettings(previewEnabled: false, tailDuration: 0, idleUnloadAfter: nil))
        let controller = RecordingSessionController(engine: engine, audioSource: ScriptedAudioSource(speed: 20),
                                                    delivery: delivery, settings: settings)
        defer { controller.shutdown() }
        controller.start()
        try await waitFor { controller.recordedDuration > 0 }
        controller.stop()
        try await waitFor {
            if case .failed = controller.phase { return true }
            return controller.phase == .idle
        }
        guard case let .failed(failure) = controller.phase else {
            Issue.record("损坏权重的会话必须进入失败态")
            return
        }
        #expect(failure.kind == .engineLoad)
        #expect(await delivery.count == 0)
    }

    private func fixture(model: EngineModel, defect: Defect) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let directory = model.directory(in: root)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // 文件存在检查应通过。加载器需要在阅读词表或初始化 MLX 前拦住坏权重。
            for name in ["vocab.json", "merges.txt", "tokenizer_config.json"] {
                try Data("{}".utf8).write(to: directory.appending(path: name))
            }
            try writeWeights(to: directory.appending(path: QwenCheckpoint.weightsName), model: model, defect: defect)
            return root
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }

    private func writeWeights(to url: URL, model: EngineModel, defect: Defect) throws {
        if defect == .empty {
            try write(to: url, header: Data("{}      ".utf8), fileSize: 16)
            return
        }
        if defect == .irrelevantTensor {
            // 与独立复核的报错样本一致，有一个可解析但不参与推理的张量。
            var header = try JSONEncoder().encode(["fixture": Tensor(dtype: "F32", shape: [1], offsets: [0, 4])])
            while header.count % 8 != 0 { header.append(0x20) }
            try write(to: url, header: header, fileSize: UInt64(12 + header.count))
            return
        }
        let layout = try #require(QwenCheckpoint.layout(for: model.id))
        let convolutionShape = [480, 3, 3, 1]
        let packedWidth = model == .qwen3ASR1_7B8bit ? 512 : 256
        let first = convolutionShape.reduce(2, *)
        let embeddingShape = [151_936, packedWidth]
        let second = first + embeddingShape.reduce(4, *)
        let payloadSize = Int(layout.fileSize) - 8 - layout.headerSize
        var tensors = [
            "audio_tower.conv2d1.weight": Tensor(dtype: "BF16", shape: convolutionShape, offsets: [0, first]),
        ]
        let filled: Int
        if defect == .wrongShape {
            // 转置量化矩阵尺寸，但字节数相同，必须由张量布局校验拒绝。
            tensors["model.embed_tokens.weight"] = Tensor(dtype: "U32", shape: [packedWidth, 151_936],
                                                          offsets: [first, second])
            filled = second
        } else {
            filled = first
        }
        tensors["unused_padding"] = Tensor(dtype: "U8", shape: [payloadSize - filled], offsets: [filled, payloadSize])
        var header = try JSONEncoder().encode(tensors)
        header.append(Data(repeating: 0x20, count: layout.headerSize - header.count))
        // 稀疏文件只写头部。声明长度与偏移吻合，校验不能只靠文件大小。
        try write(to: url, header: header, fileSize: layout.fileSize)
    }

    private func write(to url: URL, header: Data, fileSize: UInt64) throws {
        var length = UInt64(header.count).littleEndian
        let lengthData = withUnsafeBytes(of: &length) { Data($0) }
        try (lengthData + header).write(to: url)
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.truncate(atOffset: fileSize)
    }

    @MainActor
    private func waitFor(_ condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }

    private struct Tensor: Encodable {
        let dtype: String
        let shape: [Int]
        let offsets: [Int]

        enum CodingKeys: String, CodingKey {
            case dtype, shape
            case offsets = "data_offsets"
        }
    }

    private actor DeliveryProbe: TextDelivering {
        private(set) var count = 0

        func deliver(_ text: String) async throws -> DeliveryMethod {
            count += 1
            return .inserted
        }
    }
}
