import Foundation

/// 识别用的音频格式约定。
public enum SpeechAudio {
    /// 送进引擎的音频一律是 16 kHz、单声道、Float32，取值约在 -1...1。
    public static let sampleRate = 16_000

    /// 采样数换算成秒。
    public static func duration(ofSampleCount count: Int) -> TimeInterval {
        TimeInterval(count) / TimeInterval(sampleRate)
    }
}

/// 识别语言。
public enum RecognitionLanguage: String, Sendable, Hashable, CaseIterable, Codable {
    /// 由模型自行判断。
    case automatic
    /// 中文（中英夹杂也用这一项）。
    case chinese
    /// 英文。
    case english
}

/// 一次识别请求。
public struct TranscriptionRequest: Sendable {
    /// 识别的用途。预览可以用更快、略粗的解码，最终结果用完整的解码。
    public enum Purpose: String, Sendable, Hashable, Codable {
        case preview
        case final
    }

    /// 16 kHz 单声道音频。
    public var samples: [Float]
    public var language: RecognitionLanguage
    /// 希望引擎偏向的专有名词，可以为空。
    public var vocabulary: [String]
    public var purpose: Purpose
    /// 同一次录音的所有预览请求共享，最终识别不读取。
    public var previewContext: PreviewTranscriptionContext?

    public init(samples: [Float], language: RecognitionLanguage = .chinese,
                vocabulary: [String] = [], purpose: Purpose = .final,
                previewContext: PreviewTranscriptionContext? = nil) {
        self.samples = samples
        self.language = language
        self.vocabulary = vocabulary
        self.purpose = purpose
        self.previewContext = previewContext
    }

    /// 音频时长（秒）。
    public var audioDuration: TimeInterval {
        SpeechAudio.duration(ofSampleCount: samples.count)
    }
}

/// 一次识别的结果。文字是引擎原样输出，后处理不在这里做。
public struct Transcription: Sendable, Equatable {
    public var text: String
    /// 音频时长（秒）。
    public var audioDuration: TimeInterval
    /// 识别耗时（秒）。
    public var processingDuration: TimeInterval

    public init(text: String, audioDuration: TimeInterval, processingDuration: TimeInterval) {
        self.text = text
        self.audioDuration = audioDuration
        self.processingDuration = processingDuration
    }

    /// 实时率：识别耗时 ÷ 音频时长，越小越快。音频为空时为 0。
    public var realTimeFactor: Double {
        audioDuration > 0 ? processingDuration / audioDuration : 0
    }
}
