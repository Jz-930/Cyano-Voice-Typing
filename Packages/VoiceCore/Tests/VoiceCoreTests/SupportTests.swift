import Foundation
import Testing
@testable import VoiceCore

struct TextPostProcessorTests {
    @Test func 去首尾空白() {
        #expect(TextPostProcessor().process("  你好 \n") == "你好")
    }

    @Test func 替换词表按顺序执行() {
        let settings = TextProcessingSettings(replacements: [.init(from: "青蓝", to: "Cyano"), .init(from: "", to: "x")])
        #expect(TextPostProcessor(settings: settings).process("青蓝输入法") == "Cyano输入法")
    }

    @Test func 去结尾句号() {
        let processor = TextPostProcessor(settings: .init(dropTrailingPeriod: true))
        #expect(processor.process("好的。") == "好的")
        #expect(processor.process("Sounds good.") == "Sounds good")
        #expect(processor.process("Made in the U.S.") == "Made in the U.S.")
        #expect(TextPostProcessor().process("好的。") == "好的。")
    }
}

struct VoiceSettingsTests {
    @Test func 编码后能原样读回() throws {
        var settings = VoiceSettings.default
        settings.engine = .lightweight
        settings.vocabulary = ["Cyano"]
        settings.session.idleUnloadAfter = nil
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(VoiceSettings.self, from: data) == settings)
    }

    @Test func 缺字段时用默认值() throws {
        let settings = try JSONDecoder().decode(VoiceSettings.self, from: Data(#"{"language":"english"}"#.utf8))
        #expect(settings.language == .english)
        #expect(settings.engine == .primary)
        #expect(settings.session == .default)
    }

    @Test func 闲置释放默认三十秒() {
        #expect(SessionSettings.default.idleUnloadAfter == 30)
        #expect(VoiceSettings.default.session.idleUnloadAfter == 30)
    }

    @Test func UserDefaults读写() throws {
        let suite = "voicecore-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsSettingsStore(defaults: defaults)
        #expect(store.load() == .default)
        var settings = VoiceSettings.default
        settings.language = .automatic
        try store.save(settings)
        #expect(store.load() == settings)
    }
}

struct FakeTests {
    @Test func 电平() {
        #expect(AudioChunk(samples: []).level == 0)
        #expect(abs(AudioChunk(samples: [0.5, -0.5]).level - 0.5) < 1e-6)
    }

    @Test func 脚本音频按节奏送出并能停止() async throws {
        let source = ScriptedAudioSource(script: ScriptedAudioSource.tone(seconds: 0.2), chunkDuration: 0.05, speed: 10)
        let stream = try await source.start()
        var count = 0
        for try await chunk in stream {
            #expect(chunk.samples.count == 800)
            count += 1
            if count == 6 { await source.stop() }
        }
        #expect(count >= 6)
    }

    @Test func 模拟引擎按时长输出且遵守取消() async throws {
        let engine = SimulatedSpeechEngine(loadDelay: .zero, recognitionDelay: .milliseconds(500))
        try await engine.prepare()
        let task = Task { try await engine.transcribe(TranscriptionRequest(samples: .init(repeating: 0, count: 16_000))) }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }

        let quick = SimulatedSpeechEngine(loadDelay: .zero, recognitionDelay: .zero)
        try await quick.prepare()
        let result = try await quick.transcribe(TranscriptionRequest(samples: .init(repeating: 0, count: 16_000)))
        #expect(result.text.count == 4)
    }

    @Test func 模拟引擎释放后迟到的加载不生效() async {
        let engine = SimulatedSpeechEngine(loadDelay: .milliseconds(200))
        let task = Task { try await engine.prepare() }
        try? await Task.sleep(for: .milliseconds(50))
        await engine.unload()
        _ = await task.result
        #expect(await engine.state == .unloaded)
    }
}
