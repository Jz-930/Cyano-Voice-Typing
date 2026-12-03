import Testing
import VoiceCore
@testable import VoiceEngines

struct SpeechChunkerTests {
    private let rate = SpeechAudio.sampleRate

    @Test func 在采样静音中央切开并保留边界余量() {
        let samples = [Float](repeating: 0.1, count: rate * 5)
            + [Float](repeating: 0, count: rate / 2)
            + [Float](repeating: 0.1, count: rate * 4)
        let quiet = SpeechChunker.quietPauses(in: samples[...])
        let cut = SpeechChunker.boundary(from: 0, through: samples.count, quiet: quiet, purpose: .final) {
            Issue.record("合法低电平停顿已找到，无需备用检测")
            return []
        }
        #expect(cut.sample == rate * 5 + rate / 4)
        #expect(cut.leftEnd == cut.sample)
        #expect(!cut.overlap)
    }

    @Test func 语音检测停顿或连续说话都得到有限切点() {
        let detected = SpeechChunker.boundary(from: 0, through: 12 * rate, quiet: [], purpose: .final) {
            [4 * rate..<(4 * rate + rate / 2)]
        }
        #expect(detected.sample == 4 * rate + rate / 4)
        #expect(!detected.overlap)
        let forced = SpeechChunker.boundary(from: 0, through: 12 * rate, quiet: [], purpose: .preview) { [] }
        #expect(forced.sample == 5 * rate)
        #expect(forced.leftEnd > forced.sample)
        #expect(forced.overlap)
    }

    @Test func 窗口外低电平停顿不妨碍检测窗口内带噪停顿() {
        let earlyQuiet = [rate..<(rate + rate / 4)]
        var usedDetector = false
        let cut = SpeechChunker.boundary(from: 0, through: 8 * rate, quiet: earlyQuiet, purpose: .preview) {
            usedDetector = true
            return [4 * rate..<(4 * rate + rate / 2)]
        }
        #expect(usedDetector)
        #expect(cut.sample == 4 * rate + rate / 4)
        #expect(!cut.overlap)
    }

    @Test func 拼接连续文字时只去有重叠的重复部分() {
        #expect(SpeechChunker.joining("已经完成", "完成测试。", overlapping: true) == "已经完成测试。")
        #expect(SpeechChunker.joining("一个人", "人很多。", overlapping: false) == "一个人人很多。")
        #expect(SpeechChunker.joining("Hello.", "Please continue.", overlapping: false) == "Hello. Please continue.")
    }
}
