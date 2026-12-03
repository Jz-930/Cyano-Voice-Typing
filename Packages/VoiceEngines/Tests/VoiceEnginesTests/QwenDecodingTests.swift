import Foundation
import Testing
import VoiceCore
@testable import VoiceEngines

struct QwenDecodingTests {
    private func request(seconds: Double, purpose: TranscriptionRequest.Purpose = .final,
                         language: RecognitionLanguage = .chinese,
                         vocabulary: [String] = []) -> TranscriptionRequest {
        TranscriptionRequest(samples: .init(repeating: 0, count: Int(seconds * 16_000)),
                             language: language, vocabulary: vocabulary, purpose: purpose)
    }

    @Test func 词元上限随时长增长并封顶() {
        #expect(QwenDecoding.options(for: request(seconds: 3)).maxTokens == 68)
        #expect(QwenDecoding.options(for: request(seconds: 10)).maxTokens == 152)
        #expect(QwenDecoding.options(for: request(seconds: 60)).maxTokens == 448)
    }

    @Test func 语言名称() {
        #expect(QwenDecoding.options(for: request(seconds: 1)).language == "Chinese")
        #expect(QwenDecoding.options(for: request(seconds: 1, language: .english)).language == "English")
        #expect(QwenDecoding.options(for: request(seconds: 1, language: .automatic)).language == nil)
    }

    @Test func 预览关闭长音频防重复慢路径() {
        #expect(QwenDecoding.options(for: request(seconds: 20, purpose: .preview)).longInputThresholdSeconds == .infinity)
        #expect(QwenDecoding.options(for: request(seconds: 20, purpose: .final)).longInputThresholdSeconds == 15)
    }

    @Test func 术语表去重去空白() {
        #expect(QwenDecoding.context(for: []) == nil)
        #expect(QwenDecoding.context(for: [" ", ""]) == nil)
        #expect(QwenDecoding.context(for: ["Cyano", " 钟翊宸 ", "Cyano"]) == "Cyano, 钟翊宸")
    }

    @Test func 术语表超长截断到完整词() {
        let terms = (0..<100).map { "术语\($0)" }
        let context = QwenDecoding.context(for: terms) ?? ""
        #expect(context.count <= QwenDecoding.maxContextLength)
        #expect(context.hasSuffix(terms.first { context.hasSuffix($0) } ?? "×"))
    }
}

struct QwenSpeechEngineTests {
    @Test func 缺少模型时加载失败且状态为失败() async {
        let root = FileManager.default.temporaryDirectory.appending(path: "voice-engines-missing-\(UUID().uuidString)")
        let engine = QwenSpeechEngine(model: .qwen3ASR0_6B8bit, modelsRoot: root)
        await #expect(throws: EngineError.self) { try await engine.prepare() }
        if case .failed = await engine.state {} else {
            Issue.record("状态应为 failed，实际 \(await engine.state)")
        }
    }

    @Test func 未加载时识别报未就绪() async {
        let engine = QwenSpeechEngine(model: .qwen3ASR0_6B8bit, modelsRoot: URL(filePath: "/nonexistent"))
        await #expect(throws: EngineError.notReady) {
            try await engine.transcribe(TranscriptionRequest(samples: [0, 0, 0]))
        }
    }

    @Test func 释放后状态为未加载() async {
        let engine = QwenSpeechEngine(model: .qwen3ASR0_6B8bit, modelsRoot: URL(filePath: "/nonexistent"))
        await engine.unload()
        #expect(await engine.state == .unloaded)
    }
}
