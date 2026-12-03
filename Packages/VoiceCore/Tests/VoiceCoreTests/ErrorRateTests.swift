import Foundation
import Testing
@testable import VoiceCore

struct ErrorRateTests {
    @Test func 中文按字切分并去掉标点() {
        #expect(ErrorRate.units("你好，世界！") == ["你", "好", "世", "界"])
    }

    @Test func 英文按词切分并转小写() {
        #expect(ErrorRate.units("Hello, World. It's fine") == ["hello", "world", "it's", "fine"])
    }

    @Test func 中英夹杂混合切分() {
        #expect(ErrorRate.units("用SwiftUI写界面") == ["用", "swiftui", "写", "界", "面"])
        #expect(ErrorRate.units("用 Swift UI 写") == ["用", "swift", "ui", "写"])
    }

    @Test func 全角字母和数字按半角处理() {
        #expect(ErrorRate.units("ＭＬＸ１２") == ["mlx12"])
    }

    @Test func 编辑距离() {
        #expect(ErrorRate.editDistance(Array("kitten"), Array("sitting")) == 3)
        #expect(ErrorRate.editDistance([String](), ["a"]) == 1)
        #expect(ErrorRate.editDistance(["a"], [String]()) == 1)
    }

    @Test func 错误率计算() {
        let result = ErrorRate.compare(reference: "今天天气很好", hypothesis: "今天天汽很好啊")
        #expect(result == .init(edits: 2, referenceLength: 6))
        #expect(abs(result.rate - 2.0 / 6.0) < 1e-9)
    }

    @Test func 完全一致与空参考() {
        #expect(ErrorRate.compare(reference: "A b, c.", hypothesis: "a B C").edits == 0)
        #expect(ErrorRate.compare(reference: "", hypothesis: "").rate == 0)
        #expect(ErrorRate.compare(reference: "", hypothesis: "多").rate == 1)
    }

    @Test func 多句累加() {
        let total = ErrorRate.Result(edits: 1, referenceLength: 10) + ErrorRate.Result(edits: 3, referenceLength: 10)
        #expect(total.rate == 0.2)
    }

    @Test func 术语命中() {
        let hits = ErrorRate.termHits(["Cyano", "钟翊宸", "MLX Swift"], in: "钟翊宸说 mlx swift 很快")
        #expect(hits == ["钟翊宸", "MLX Swift"])
    }
}

struct TranscriptionTests {
    @Test func 实时率() {
        let result = Transcription(text: "", audioDuration: 10, processingDuration: 0.5)
        #expect(result.realTimeFactor == 0.05)
        #expect(Transcription(text: "", audioDuration: 0, processingDuration: 1).realTimeFactor == 0)
    }

    @Test func 请求时长按十六千赫计算() {
        let request = TranscriptionRequest(samples: .init(repeating: 0, count: 24_000))
        #expect(request.audioDuration == 1.5)
    }

    @Test func 模型目录() {
        let root = URL(filePath: "/tmp/models", directoryHint: .isDirectory)
        #expect(EngineModel.qwen3ASR1_7B8bit.directory(in: root).path(percentEncoded: false)
            == "/tmp/models/aufklarer/Qwen3-ASR-1.7B-MLX-8bit/")
    }
}
