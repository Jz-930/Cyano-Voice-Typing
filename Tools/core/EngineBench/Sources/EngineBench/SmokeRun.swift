import Foundation
import MLX
import VoiceCore
import VoiceEngines

/// 冒烟测量：加载 → 识别几句 → 释放 → 重新加载 → 再识别一句。只给量级，不做统计。
///   engine-bench smoke --model 1.7b|0.6b --models-root <目录> --corpus <json> --samples <目录> --ids zh-01,en-01
struct SmokeRun {
    let model: EngineModel
    let engine: QwenSpeechEngine
    let items: [Sample]

    init(options: [String: String]) throws {
        switch options["model"] {
        case "1.7b": model = .qwen3ASR1_7B8bit
        case "0.6b": model = .qwen3ASR0_6B8bit
        default: throw BenchError("--model 取 1.7b 或 0.6b")
        }
        guard let root = options["models-root"], let corpusPath = options["corpus"],
              let samplesPath = options["samples"], let ids = options["ids"] else {
            throw BenchError("缺少 --models-root / --corpus / --samples / --ids")
        }
        let corpus = try EngineBench.loadCorpus(corpusPath)
        let directory = URL(filePath: samplesPath, directoryHint: .isDirectory)
        items = try ids.split(separator: ",").map { id in
            guard let item = corpus.allItems.first(where: { $0.id == id }) else { throw BenchError("语料里没有 \(id)") }
            return Sample(item: item, samples: try SampleStore.readWAV(directory.appending(path: "\(id).wav")))
        }
        engine = QwenSpeechEngine(model: model, modelsRoot: URL(filePath: root, directoryHint: .isDirectory))
    }

    func execute() async throws {
        let sampler = MemorySampler()
        print("模型 \(model.id)")
        print(String(format: "进程起始内存 %.2f GiB", gib(ProcessMemory.footprintBytes())))

        let load = try await seconds { try await engine.prepare() }
        print(String(format: "首次加载 %.2f 秒，加载峰值 %.2f GiB，加载后 %.2f GiB",
                     load, gib(sampler.takePeak()), gib(ProcessMemory.footprintBytes())))

        for (index, sample) in items.enumerated() {
            let language: RecognitionLanguage = sample.item.category == "en" ? .english : .chinese
            let result = try await engine.transcribe(TranscriptionRequest(samples: sample.samples, language: language))
            let score = ErrorRate.compare(reference: sample.item.text, hypothesis: result.text)
            print(String(format: "%@ 第 %d 句 %@：音频 %.2f 秒，识别 %.3f 秒（RTF %.3f），错误 %d/%d",
                         index == 0 ? "【首次识别】" : "", index + 1, sample.item.id, result.audioDuration,
                         result.processingDuration, result.realTimeFactor, score.edits, score.referenceLength))
            print("  参考：\(sample.item.text)")
            print("  识别：\(result.text)")
        }
        print(String(format: "识别阶段峰值 %.2f GiB，MLX 峰值 %.2f GiB，当前 %.2f GiB",
                     gib(sampler.takePeak()), gib(MLX.Memory.peakMemory), gib(ProcessMemory.footprintBytes())))

        let unload = try await seconds { await engine.unload() }
        try await Task.sleep(for: .milliseconds(500))
        print(String(format: "释放 %.3f 秒，释放后 %.2f GiB", unload, gib(ProcessMemory.footprintBytes())))

        let reload = try await seconds { try await engine.prepare() }
        print(String(format: "重新加载 %.2f 秒，加载后 %.2f GiB", reload, gib(ProcessMemory.footprintBytes())))
        if let first = items.first {
            let result = try await engine.transcribe(TranscriptionRequest(samples: first.samples))
            print(String(format: "重新加载后首次识别 %@：%.3f 秒", first.item.id, result.processingDuration))
        }
        sampler.stop()
        print(String(format: "进程峰值（内核记账）%.2f GiB", gib(ProcessMemory.lifetimePeakBytes())))
    }

    private func seconds(_ body: () async throws -> Void) async throws -> Double {
        let start = ContinuousClock.now
        try await body()
        return elapsedSeconds(since: start)
    }
}
