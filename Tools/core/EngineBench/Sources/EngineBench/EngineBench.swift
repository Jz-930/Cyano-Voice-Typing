import Foundation
import MLX
import VoiceCore
import VoiceEngines

/// 用法：
///   engine-bench synth <corpus.json> <样本目录>
///   engine-bench smoke --model 1.7b|0.6b --models-root <目录> --corpus <json> --samples <目录> --ids zh-01,en-01
///   engine-bench run --model 1.7b|0.6b --models-root <目录> --corpus <json> --samples <目录> --runs <次数> --out <结果.json>
@main
struct EngineBench {
    static func main() async {
        do {
            let arguments = Array(CommandLine.arguments.dropFirst())
            switch arguments.first {
            case "synth":
                guard arguments.count == 3 else { throw BenchError("用法：synth <corpus.json> <样本目录>") }
                let corpus = try loadCorpus(arguments[1])
                try SampleStore.synthesize(corpus: corpus, into: URL(filePath: arguments[2], directoryHint: .isDirectory))
            case "run":
                try await BenchRun(options: parseOptions(Array(arguments.dropFirst()))).execute()
            case "smoke":
                try await SmokeRun(options: parseOptions(Array(arguments.dropFirst()))).execute()
            default:
                throw BenchError("第一个参数应为 synth、run 或 smoke")
            }
        } catch {
            FileHandle.standardError.write(Data("错误：\(error)\n".utf8))
            exit(1)
        }
    }

    static func loadCorpus(_ path: String) throws -> Corpus {
        try JSONDecoder().decode(Corpus.self, from: Data(contentsOf: URL(filePath: path)))
    }

    static func parseOptions(_ arguments: [String]) throws -> [String: String] {
        var result: [String: String] = [:]
        var index = 0
        while index + 1 < arguments.count {
            guard arguments[index].hasPrefix("--") else { throw BenchError("参数格式不对：\(arguments[index])") }
            result[String(arguments[index].dropFirst(2))] = arguments[index + 1]
            index += 2
        }
        return result
    }
}

// MARK: - 结果

struct TimingResult: Codable {
    var label: String
    var audioSeconds: Double
    var seconds: [Double]
    var text: String

    var median: Double { seconds.sorted()[seconds.count / 2] }
    var minimum: Double { seconds.min() ?? 0 }
}

struct AccuracyResult: Codable {
    var id: String
    var category: String
    var language: String
    var withVocabulary: Bool
    var reference: String
    var hypothesis: String
    var edits: Int
    var referenceLength: Int
    var termHits: [String]
}

struct ReloadCycle: Codable {
    var unloadSeconds: Double
    var footprintAfterUnloadGiB: Double
    var reloadSeconds: Double
    var footprintAfterReloadGiB: Double
}

struct BenchReport: Codable {
    var model: String
    var runs: Int
    var date: String
    var baselineFootprintGiB: Double
    var coldLoadSeconds: Double
    var loadPeakGiB: Double
    var footprintAfterLoadGiB: Double
    var firstRecognition: TimingResult
    var durations: [TimingResult]
    var recognitionPeakGiB: Double
    var mlxPeakGiB: Double
    var footprintAfterRecognitionGiB: Double
    var longform: [AccuracyResult]
    var growingPreview: [TimingResult]
    var growingFinal: [TimingResult]
    var accuracy: [AccuracyResult]
    var bias: [AccuracyResult]
    var cancelLatencySeconds: [Double]
    var reloadCycles: [ReloadCycle]
    var firstRecognitionAfterReload: TimingResult
    var lifetimePeakGiB: Double
}

// MARK: - 测量流程

struct BenchRun {
    let model: EngineModel
    let modelsRoot: URL
    let corpus: Corpus
    let samples: [String: Sample]
    let runs: Int
    let output: URL
    let engine: QwenSpeechEngine
    let sampler = MemorySampler()

    init(options: [String: String]) throws {
        switch options["model"] {
        case "1.7b": model = .qwen3ASR1_7B8bit
        case "0.6b": model = .qwen3ASR0_6B8bit
        default: throw BenchError("--model 取 1.7b 或 0.6b")
        }
        guard let root = options["models-root"], let corpusPath = options["corpus"],
              let samplesPath = options["samples"], let out = options["out"] else {
            throw BenchError("缺少 --models-root / --corpus / --samples / --out")
        }
        modelsRoot = URL(filePath: root, directoryHint: .isDirectory)
        corpus = try EngineBench.loadCorpus(corpusPath)
        samples = try SampleStore.load(corpus: corpus, from: URL(filePath: samplesPath, directoryHint: .isDirectory))
        runs = Int(options["runs"] ?? "3") ?? 3
        output = URL(filePath: out)
        engine = QwenSpeechEngine(model: model, modelsRoot: modelsRoot)
    }

    func execute() async throws {
        log("模型 \(model.id)，每项 \(runs) 次")
        let baseline = ProcessMemory.footprintBytes()

        // 1. 冷加载（本进程第一次加载；磁盘缓存是否已热不受控，报告里注明）
        _ = sampler.takePeak()
        let coldLoad = try await seconds { try await engine.prepare() }
        let loadPeak = sampler.takePeak()
        let afterLoad = ProcessMemory.footprintBytes()
        log(String(format: "冷加载 %.2f 秒，加载峰值 %.2f GiB，加载后 %.2f GiB", coldLoad, gib(loadPeak), gib(afterLoad)))

        // 2. 加载后第一次识别（3 秒），看有没有首次开销
        let passage = passageAudio()
        let first = try await timing("首次识别 3 秒", truncate(passage, 3), times: 1)

        // 3. 各时长识别
        MLX.Memory.peakMemory = 0
        var durations: [TimingResult] = []
        for target in [3.0, 10, 30, 60] {
            durations.append(try await timing("\(Int(target)) 秒", truncate(passage, target), times: runs))
        }
        let recognitionPeak = sampler.takePeak()
        let mlxPeak = MLX.Memory.peakMemory
        let afterRecognition = ProcessMemory.footprintBytes()
        log(String(format: "识别阶段峰值 %.2f GiB（MLX 峰值 %.2f GiB），识别后 %.2f GiB",
                   gib(recognitionPeak), gib(mlxPeak), gib(afterRecognition)))

        // 4. 整段长音频的准确率（按句拼接到约 10/30/60 秒）
        var longform: [AccuracyResult] = []
        for target in [10.0, 30, 60] {
            let (audio, text) = sentencePrefix(target)
            let result = try await recognize(audio, language: .chinese)
            longform.append(score(id: "passage-\(Int(target))s", category: "passage", language: .chinese,
                                  vocabulary: false, reference: text, hypothesis: result.text))
            log(String(format: "整段 %.1f 秒：错误率 %.2f%%", Double(audio.count) / 16_000,
                       100 * longform.last!.rate))
        }

        // 5. 预览：逐步变长的录音各重识别一次
        var growingPreview: [TimingResult] = []
        var growingFinal: [TimingResult] = []
        for target in [5.0, 10, 15, 20, 25] {
            let audio = truncate(passage, target)
            growingPreview.append(try await timing("预览 \(Int(target)) 秒", audio, times: runs, purpose: .preview))
            growingFinal.append(try await timing("最终 \(Int(target)) 秒", audio, times: runs, purpose: .final))
        }

        // 6. 三类语料的准确率：指定语言、自动判断各一遍
        var accuracy: [AccuracyResult] = []
        for item in corpus.accuracy {
            let specified: RecognitionLanguage = item.category == "en" ? .english : .chinese
            for language in [specified, .automatic] {
                let result = try await recognize(samples[item.id]!.samples, language: language)
                accuracy.append(score(id: item.id, category: item.category, language: language, vocabulary: false,
                                      reference: item.text, hypothesis: result.text))
            }
        }
        // 术语表对无关语句的影响：中文和夹杂两类再带术语表跑一遍
        for item in corpus.accuracy where item.category != "en" {
            let result = try await recognize(samples[item.id]!.samples, language: .chinese, vocabulary: corpus.biasTerms)
            accuracy.append(score(id: item.id, category: item.category, language: .chinese, vocabulary: true,
                                  reference: item.text, hypothesis: result.text))
        }
        summarizeAccuracy(accuracy)

        // 7. 提示词偏向
        var bias: [AccuracyResult] = []
        for item in corpus.bias {
            for vocabulary in [false, true] {
                let result = try await recognize(samples[item.id]!.samples, language: .chinese,
                                                 vocabulary: vocabulary ? corpus.biasTerms : [])
                bias.append(score(id: item.id, category: "bias", language: .chinese, vocabulary: vocabulary,
                                  reference: item.text, hypothesis: result.text))
            }
        }
        for vocabulary in [false, true] {
            let picked = bias.filter { $0.withVocabulary == vocabulary }
            log("术语\(vocabulary ? "带" : "不带")提示词：命中 \(picked.reduce(0) { $0 + $1.termHits.count })/\(picked.count) 句，"
                + String(format: "错误率 %.2f%%", 100 * total(picked).rate))
        }

        // 8. 取消：60 秒识别开始 0.3 秒后取消，量多久返回
        var cancelLatency: [Double] = []
        for _ in 0..<runs {
            let audio = truncate(passage, 60)
            let engine = engine
            let task = Task { try await engine.transcribe(TranscriptionRequest(samples: audio)) }
            try await Task.sleep(for: .milliseconds(300))
            let start = ContinuousClock.now
            task.cancel()
            let outcome = await task.result
            let latency = elapsedSeconds(since: start)
            if case .success = outcome { log("取消没生效，识别已完成") }
            cancelLatency.append(latency)
        }
        log("取消后返回耗时：\(cancelLatency.map { String(format: "%.3f", $0) }.joined(separator: " / ")) 秒")

        // 9. 释放与重新加载
        var cycles: [ReloadCycle] = []
        for _ in 0..<runs {
            let unloadTime = try await seconds { await engine.unload() }
            try await Task.sleep(for: .milliseconds(500))
            let afterUnload = ProcessMemory.footprintBytes()
            let reloadTime = try await seconds { try await engine.prepare() }
            let afterReload = ProcessMemory.footprintBytes()
            cycles.append(ReloadCycle(unloadSeconds: unloadTime, footprintAfterUnloadGiB: gib(afterUnload),
                                      reloadSeconds: reloadTime, footprintAfterReloadGiB: gib(afterReload)))
            log(String(format: "释放 %.3f 秒，释放后 %.2f GiB；重新加载 %.2f 秒，加载后 %.2f GiB",
                       unloadTime, gib(afterUnload), reloadTime, gib(afterReload)))
        }
        let afterReloadFirst = try await timing("重新加载后首次识别 3 秒", truncate(passage, 3), times: 1)

        sampler.stop()
        let report = BenchReport(
            model: model.id, runs: runs, date: ISO8601DateFormatter().string(from: Date()),
            baselineFootprintGiB: gib(baseline), coldLoadSeconds: coldLoad, loadPeakGiB: gib(loadPeak),
            footprintAfterLoadGiB: gib(afterLoad), firstRecognition: first, durations: durations,
            recognitionPeakGiB: gib(recognitionPeak), mlxPeakGiB: gib(mlxPeak),
            footprintAfterRecognitionGiB: gib(afterRecognition), longform: longform,
            growingPreview: growingPreview, growingFinal: growingFinal, accuracy: accuracy, bias: bias,
            cancelLatencySeconds: cancelLatency, reloadCycles: cycles,
            firstRecognitionAfterReload: afterReloadFirst, lifetimePeakGiB: gib(ProcessMemory.lifetimePeakBytes()))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(report).write(to: output)
        log("结果已写入 \(output.path)")
    }

    // MARK: 工具

    private func recognize(_ audio: [Float], language: RecognitionLanguage = .chinese, vocabulary: [String] = [],
                           purpose: TranscriptionRequest.Purpose = .final) async throws -> Transcription {
        try await engine.transcribe(TranscriptionRequest(samples: audio, language: language,
                                                         vocabulary: vocabulary, purpose: purpose))
    }

    private func timing(_ label: String, _ audio: [Float], times: Int,
                        purpose: TranscriptionRequest.Purpose = .final) async throws -> TimingResult {
        var values: [Double] = []
        var text = ""
        for _ in 0..<times {
            let result = try await recognize(audio, purpose: purpose)
            values.append(result.processingDuration)
            text = result.text
        }
        let timing = TimingResult(label: label, audioSeconds: Double(audio.count) / 16_000, seconds: values, text: text)
        log(String(format: "%@：中位 %.3f 秒（RTF %.3f），各次 %@，输出 %d 字", label, timing.median,
                   timing.median / timing.audioSeconds, values.map { String(format: "%.3f", $0) }.joined(separator: "/"),
                   text.count))
        return timing
    }

    private func passageAudio() -> [Float] {
        let gap = [Float](repeating: 0, count: SpeechAudio.sampleRate / 4)
        return corpus.passage.flatMap { samples[$0.id]!.samples + gap }
    }

    private func truncate(_ audio: [Float], _ seconds: Double) -> [Float] {
        Array(audio.prefix(Int(seconds * Double(SpeechAudio.sampleRate))))
    }

    /// 按句拼接，取时长最接近目标的前缀。
    private func sentencePrefix(_ target: Double) -> ([Float], String) {
        let gap = [Float](repeating: 0, count: SpeechAudio.sampleRate / 4)
        var best: ([Float], String) = ([], "")
        var audio: [Float] = []
        var text = ""
        for item in corpus.passage {
            audio += samples[item.id]!.samples + gap
            text += item.text
            if abs(Double(audio.count) / 16_000 - target) < abs(Double(best.0.count) / 16_000 - target) {
                best = (audio, text)
            }
        }
        return best
    }

    private func score(id: String, category: String, language: RecognitionLanguage, vocabulary: Bool,
                       reference: String, hypothesis: String) -> AccuracyResult {
        let result = ErrorRate.compare(reference: reference, hypothesis: hypothesis)
        let expectedTerms = corpus.biasTerms.filter { !ErrorRate.termHits([$0], in: reference).isEmpty }
        return AccuracyResult(id: id, category: category, language: language.rawValue, withVocabulary: vocabulary,
                              reference: reference, hypothesis: hypothesis, edits: result.edits,
                              referenceLength: result.referenceLength,
                              termHits: ErrorRate.termHits(expectedTerms, in: hypothesis))
    }

    private func total(_ results: [AccuracyResult]) -> ErrorRate.Result {
        results.reduce(.zero) { $0 + ErrorRate.Result(edits: $1.edits, referenceLength: $1.referenceLength) }
    }

    private func summarizeAccuracy(_ results: [AccuracyResult]) {
        for category in ["zh", "en", "mixed"] {
            for language in ["chinese", "english", "automatic"] {
                for vocabulary in [false, true] {
                    let picked = results.filter {
                        $0.category == category && $0.language == language && $0.withVocabulary == vocabulary
                    }
                    guard !picked.isEmpty else { continue }
                    let sum = total(picked)
                    log(String(format: "准确率 %@ / %@%@：%d/%d，错误率 %.2f%%", category, language,
                               vocabulary ? " / 带术语表" : "", sum.edits, sum.referenceLength, 100 * sum.rate))
                }
            }
        }
    }

    private func seconds(_ body: () async throws -> Void) async throws -> Double {
        let start = ContinuousClock.now
        try await body()
        return elapsedSeconds(since: start)
    }

    private func log(_ message: String) {
        print(message)
        fflush(stdout)
    }
}

extension AccuracyResult {
    var rate: Double { ErrorRate.Result(edits: edits, referenceLength: referenceLength).rate }
}

func elapsedSeconds(since start: ContinuousClock.Instant) -> Double {
    let elapsed = start.duration(to: .now)
    return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
}
