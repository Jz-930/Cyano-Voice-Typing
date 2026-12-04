import Foundation
import VoiceCore
import VoiceEngines

private struct HistoricalResult: Encodable {
    let tier: String
    let interval: Double
    let cadence: PreviewCadenceReport
}

@main
struct HistoricalCadence {
    @MainActor
    static func main() async {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            guard args.count == 4, ["full", "light"].contains(args[2]) else {
                throw BenchError("D405 复核参数无效")
            }
            let models = URL(fileURLWithPath: args[0], isDirectory: true)
            let directory = URL(fileURLWithPath: args[1], isDirectory: true)
            let model: EngineModel = args[2] == "full" ? .qwen3ASR1_7B8bit : .qwen3ASR0_6B8bit
            let engine = QwenSpeechEngine(model: model, modelsRoot: models)
            let gap = [Float](repeating: 0, count: SpeechAudio.sampleRate / 4)
            let speech = try (1...5).flatMap { index in
                let name = String(format: "passage-%02d.wav", index)
                return try SampleStore.readWAV(directory.appending(path: name)) + gap
            }

            // 复用 D405 的模型预热、音频夹定和控制器观察。只编码间隔等数值。
            try await engine.prepare()
            _ = try await engine.transcribe(.init(samples: Array(speech.prefix(3 * SpeechAudio.sampleRate))))
            let cadence = await measurePreviewCadence(samples: Array(speech.prefix(25 * SpeechAudio.sampleRate)),
                                                      engine: engine)
            guard cadence.audioStart == 20, cadence.audioEnd == 25, !cadence.publicationGaps.isEmpty else {
                throw BenchError("D405 复核缺少完整的 20–25 秒窗口")
            }
            let report = HistoricalResult(tier: args[2], interval: SessionSettings.default.previewInterval,
                                          cadence: cadence)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let output = URL(fileURLWithPath: args[3])
            try encoder.encode(report).write(to: output, options: .atomic)
            await engine.unload()
        } catch {
            let reason = (error as? BenchError)?.description ?? String(reflecting: type(of: error))
            FileHandle.standardError.write(Data((reason + "\n").utf8))
            exit(EXIT_FAILURE)
        }
    }
}
