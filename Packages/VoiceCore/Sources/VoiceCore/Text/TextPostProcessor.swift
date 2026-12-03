import Foundation

/// 文本后处理。对所有引擎一致，预览和最终结果走同一套规则。
public protocol TextPostProcessing: Sendable {
    func process(_ text: String) -> String
}

/// 后处理的设置。
public struct TextProcessingSettings: Codable, Equatable, Sendable {
    /// 自定义替换词表的一项：识别结果里出现 `from` 就换成 `to`。
    public struct Replacement: Codable, Equatable, Sendable, Hashable {
        public var from: String
        public var to: String

        public init(from: String, to: String) {
            self.from = from
            self.to = to
        }
    }

    /// 去掉"嗯、啊、呃"一类填充词。
    public var removeFillers: Bool
    /// 合并连续重复的词（"我我我觉得" → "我觉得"）。
    public var collapseRepeats: Bool
    /// 去掉结尾的句号（单句输入时常见需求）。
    public var dropTrailingPeriod: Bool
    /// 自定义替换词表，按顺序执行。
    public var replacements: [Replacement]

    public init(removeFillers: Bool = true, collapseRepeats: Bool = true, dropTrailingPeriod: Bool = false,
                replacements: [Replacement] = []) {
        self.removeFillers = removeFillers
        self.collapseRepeats = collapseRepeats
        self.dropTrailingPeriod = dropTrailingPeriod
        self.replacements = replacements
    }

    public static let `default` = TextProcessingSettings()
}

/// 默认的后处理流水线：去首尾空白 → 填充词 → 重复词 → 标点 → 替换词表。
public struct TextPostProcessor: TextPostProcessing {
    public var settings: TextProcessingSettings

    public init(settings: TextProcessingSettings = .default) {
        self.settings = settings
    }

    public func process(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if settings.removeFillers {
            result = Self.removeFillers(result)
        }
        if settings.collapseRepeats {
            result = Self.collapseRepeats(result)
        }
        if settings.dropTrailingPeriod {
            result = Self.dropTrailingPeriod(result)
        }
        for replacement in settings.replacements where !replacement.from.isEmpty {
            result = result.replacingOccurrences(of: replacement.from, with: replacement.to)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func removeFillers(_ text: String) -> String {
        // TODO(实现方): 去填充词。规则要保守：只去独立成段的"嗯/啊/呃/额/那个"等，
        // 不能误删词内的字（"啊"在"啊哈"、"那个"在"那个方案"里是有意义的）。参考项目有现成词表和用例可借鉴行为。
        text
    }

    static func collapseRepeats(_ text: String) -> String {
        // TODO(实现方): 合并口吃式重复（"我我我" → "我"，"the the" → "the"），
        // 不能合并本来就叠字的词（"谢谢""看看""常常"）。
        text
    }

    static func dropTrailingPeriod(_ text: String) -> String {
        guard let last = text.last, last == "。" || last == "." else { return text }
        // 英文缩写结尾（"etc."、"U.S."）不去。
        if last == ".", text.dropLast().last.map({ $0.isUppercase || $0 == "." }) == true { return text }
        return String(text.dropLast())
    }
}
