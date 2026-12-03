import Foundation
import Qwen3ASR
import VoiceCore

/// 把识别请求换算成千问的解码参数。纯函数，不碰模型，便于单测。
enum QwenDecoding {
    /// 输出词元上限按音频时长估：每秒 12 个，再加 32，封顶 448。
    /// 防止异常音频时长时间生成重复内容。
    static let tokensPerSecond = 12.0
    static let tokenAllowance = 32
    static let tokenCeiling = 448

    /// 提示词最长字数。千问把它放进 system 段，太长会拖慢预填充，也可能盖过音频。
    static let maxContextLength = 200

    static func options(for request: TranscriptionRequest) -> Qwen3DecodingOptions {
        var options = Qwen3DecodingOptions(language: languageName(request.language),
                                           context: context(for: request.vocabulary))
        let budget = Int((request.audioDuration * tokensPerSecond).rounded(.up)) + tokenAllowance
        options.maxTokens = min(tokenCeiling, max(tokenAllowance, budget))
        if request.purpose == .preview {
            // 预览走贪心快路径：依赖库对 15 秒以上的音频会自动启用防重复 n-gram，
            // 那条路径逐词元回 CPU 检查，明显更慢。预览不提交，偶尔重复可以接受。
            options.longInputThresholdSeconds = .infinity
        }
        return options
    }

    static func languageName(_ language: RecognitionLanguage) -> String? {
        switch language {
        case .automatic: nil
        case .chinese: "Chinese"
        case .english: "English"
        }
    }

    /// 把术语表拼成提示词：去空白、去重、按顺序保留，超长截断到完整词为止。
    static func context(for vocabulary: [String]) -> String? {
        var seen = Set<String>()
        var picked: [String] = []
        var length = 0
        for raw in vocabulary {
            let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty, seen.insert(term).inserted else { continue }
            let added = term.count + (picked.isEmpty ? 0 : 2)
            guard length + added <= maxContextLength else { break }
            picked.append(term)
            length += added
        }
        return picked.isEmpty ? nil : picked.joined(separator: ", ")
    }
}
