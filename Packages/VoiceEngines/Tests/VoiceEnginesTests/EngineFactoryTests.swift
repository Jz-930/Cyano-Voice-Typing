import AVFoundation
import Foundation
import Testing
import VoiceCore
@testable import VoiceEngines

struct EngineFactoryTests {
    @Test func 按设置造引擎() {
        let root = URL(filePath: "/nonexistent")
        #expect(EngineFactory.makeEngine(for: .simulated, modelsRoot: root) is SimulatedSpeechEngine)
        let qwen = EngineFactory.makeEngine(for: .lightweight, modelsRoot: root)
        #expect(qwen is QwenSpeechEngine)
        #expect(qwen.model == .qwen3ASR0_6B8bit)
    }

    @Test func 模型缺失时状态为缺失() {
        #expect(ModelLocation.status(of: .qwen3ASR1_7B8bit, in: URL(filePath: "/nonexistent")) == .missing)
    }

    @Test func 麦克风占位抛未实现() async {
        await #expect(throws: AudioSourceError.notImplemented) { _ = try await MicrophoneAudioSource().start() }
    }
}

/// 真实模型的冒烟测试，默认不跑。打开方式（xcodebuild 把 TEST_RUNNER_ 前缀的变量传给测试进程）：
///
///     TEST_RUNNER_CYANO_MODEL_TESTS=1 TEST_RUNNER_CYANO_MODELS_ROOT=<主目录>/models \
///     TEST_RUNNER_CYANO_SMOKE_WAV=<16 kHz 单声道中文 wav> xcodebuild test -scheme VoiceEngines ...
struct QwenModelSmokeTests {
    static let environment = ProcessInfo.processInfo.environment
    static let enabled = environment["CYANO_MODEL_TESTS"] == "1"

    @Test(.enabled(if: enabled, "需要 CYANO_MODEL_TESTS=1 和本机模型"),
          arguments: [EngineModel.qwen3ASR0_6B8bit, .qwen3ASR1_7B8bit])
    func 加载识别释放(model: EngineModel) async throws {
        let root = URL(filePath: try #require(Self.environment["CYANO_MODELS_ROOT"]), directoryHint: .isDirectory)
        let wav = URL(filePath: try #require(Self.environment["CYANO_SMOKE_WAV"]))
        let engine = QwenSpeechEngine(model: model, modelsRoot: root)
        try await engine.prepare()
        #expect(await engine.state == .ready)
        let result = try await engine.transcribe(TranscriptionRequest(samples: try readWAV(wav)))
        #expect(!result.text.isEmpty)
        await engine.unload()
        #expect(await engine.state == .unloaded)
    }

    private func readWAV(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                    frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let channel = try #require(buffer.floatChannelData?[0])
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }
}
