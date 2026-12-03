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
    @Test func 独立填充词去掉而词内音节保留() {
        let processor = TextPostProcessor()
        #expect(processor.process("嗯，那个，先测试，呃，再提交。") == "先测试，再提交。")
        #expect(processor.process("我想啊，那个方案可行。啊哈！金额到了。") == "我想啊，那个方案可行。啊哈！金额到了。")
        #expect(processor.process("啊？") == "啊？")
        #expect(TextPostProcessor(settings: .init(removeFillers: false)).process("嗯，好的") == "嗯，好的")
    }

    @Test func 独立指代以及词在回答中时保留() {
        let processor = TextPostProcessor()
        #expect(processor.process("那个。") == "那个。")
        #expect(processor.process("嗯，那个。") == "那个。")
        #expect(processor.process("我选 那个，继续下一项。") == "我选 那个，继续下一项。")
        #expect(processor.process("嗯，那个，先检查。") == "先检查。")
    }

    @Test func 收起口吃而保留固有重复() {
        let processor = TextPostProcessor()
        #expect(processor.process("我我我觉得我们我们应该检查这个这个方案。") == "我觉得我们应该检查这个方案。")
        #expect(processor.process("The the plan and and the test.") == "The plan and the test.")
        #expect(processor.process("谢谢，看看，常常，哈哈哈。Very very good. They had had enough.") ==
                "谢谢，看看，常常，哈哈哈。Very very good. They had had enough.")
        #expect(TextPostProcessor(settings: .init(collapseRepeats: false)).process("我我我") == "我我我")
    }

    @Test func 标点宽度及数字与网址边界() {
        let full = TextPostProcessor(settings: .init(punctuation: .fullWidth))
        let half = TextPostProcessor(settings: .init(punctuation: .halfWidth))
        #expect(full.process("你好, 请看(1,234.5), 10:30! U.S. ok.") == "你好， 请看（1,234.5）， 10:30！ U.S. ok。")
        #expect(full.process("访问 https://example.org/a?q=x,y 或联系 hello@example.org; 示例.") ==
                "访问 https://example.org/a?q=x,y 或联系 hello@example.org； 示例。")
        #expect(half.process("甲、乙（结束）！之后。") == "甲,乙(结束)!之后.")
        #expect(TextPostProcessor().process("中,英。") == "中,英。")
    }
    @Test func 裸域名查询参数和含中文标点的网址路径保留() {
        let full = TextPostProcessor(settings: .init(punctuation: .fullWidth))
        let half = TextPostProcessor(settings: .init(punctuation: .halfWidth))
        #expect(full.process("打开 example.org/a?q=x,y 然后, 确认.") == "打开 example.org/a?q=x,y 然后， 确认。")
        #expect(half.process("打开 https://example.org/甲、乙 然后，确认。") == "打开 https://example.org/甲、乙 然后,确认.")
        #expect(half.process("打开 example.org/甲、乙 然后，确认。") == "打开 example.org/甲、乙 然后,确认.")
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

    @Test func 旧版后处理设置补入默认标点() throws {
        let data = Data(#"{"textProcessing":{"removeFillers":false,"collapseRepeats":false,"replacements":[]}}"#.utf8)
        let settings = try JSONDecoder().decode(VoiceSettings.self, from: data).textProcessing
        #expect(!settings.removeFillers)
        #expect(!settings.collapseRepeats)
        #expect(settings.punctuation == .keep)
    }

    @Test func 闲置释放默认三十秒() {
        #expect(SessionSettings.default.idleUnloadAfter == 30)
        #expect(VoiceSettings.default.session.idleUnloadAfter == 30)
    }

    @Test func 旧会话缺少预览字段时保留其他偏好() throws {
        let old = Data(#"{"language":"english","session":{"previewInterval":0.7,"minimumPreviewAudio":0.9,"tailDuration":0.8,"idleUnloadAfter":60}}"#.utf8)
        let settings = try JSONDecoder().decode(VoiceSettings.self, from: old)
        #expect(settings.language == .english)
        #expect(settings.session.previewEnabled)
        #expect(settings.session.previewInterval == 0.7)
        #expect(settings.session.minimumPreviewAudio == 0.9)
        #expect(settings.session.tailDuration == 0.8)
        #expect(settings.session.idleUnloadAfter == 60)
    }

    @Test func 省电偏好重读保持_清空回到默认() throws {
        let suite = "voicecore-power-saving-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsSettingsStore(defaults: defaults)
        #expect(store.load().session.previewEnabled)
        #expect(store.load().session.idleUnloadAfter == 30)
        var settings = store.load()
        settings.session.previewEnabled = false
        settings.session.idleUnloadAfter = nil
        try store.save(settings)
        let reopened = UserDefaultsSettingsStore(defaults: try #require(UserDefaults(suiteName: suite)))
        #expect(reopened.load() == settings)
        defaults.removePersistentDomain(forName: suite)
        #expect(reopened.load() == .default)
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
