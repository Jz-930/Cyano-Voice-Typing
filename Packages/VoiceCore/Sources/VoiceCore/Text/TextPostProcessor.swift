import Foundation

/// 文本后处理。对所有引擎一致，预览和最终结果走同一套规则。
public protocol TextPostProcessing: Sendable {
    func process(_ text: String) -> String
}

/// 常见标点的宽度。数字、网址、邮件地址和英文缩写中的记号有各自含义。
public enum TextPunctuationStyle: String, Codable, Equatable, Sendable {
    case keep
    case fullWidth
    case halfWidth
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
    public var punctuation: TextPunctuationStyle

    public init(removeFillers: Bool = true, collapseRepeats: Bool = true, dropTrailingPeriod: Bool = false,
                replacements: [Replacement] = [], punctuation: TextPunctuationStyle = .keep) {
        self.removeFillers = removeFillers
        self.collapseRepeats = collapseRepeats
        self.dropTrailingPeriod = dropTrailingPeriod
        self.replacements = replacements
        self.punctuation = punctuation
    }

    public static let `default` = TextProcessingSettings()

    private enum CodingKeys: String, CodingKey {
        case removeFillers, collapseRepeats, dropTrailingPeriod, replacements, punctuation
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self.default
        removeFillers = try container.decodeIfPresent(Bool.self, forKey: .removeFillers) ?? defaults.removeFillers
        collapseRepeats = try container.decodeIfPresent(Bool.self, forKey: .collapseRepeats) ?? defaults.collapseRepeats
        dropTrailingPeriod = try container.decodeIfPresent(Bool.self, forKey: .dropTrailingPeriod) ?? defaults.dropTrailingPeriod
        replacements = try container.decodeIfPresent([Replacement].self, forKey: .replacements) ?? defaults.replacements
        punctuation = try container.decodeIfPresent(TextPunctuationStyle.self, forKey: .punctuation) ?? defaults.punctuation
    }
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
        result = Self.adjustPunctuation(result, style: settings.punctuation)
        for replacement in settings.replacements where !replacement.from.isEmpty {
            result = result.replacingOccurrences(of: replacement.from, with: replacement.to)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func removeFillers(_ text: String) -> String {
        // 只处理独立音节或短句。保留词内音节和带感叹、疑问语气的回应。
        let standalone = #"(?<![^\s,.;:!?，。；：！？、])(?:嗯+|呃+|额+|啊+)(?=$|[\s,.;:，。；：、])[,.;:，。；：、\p{Zs}]*"#
        // 「那个」也能独立指代。只省略出现在分句开头、随后有停顿且有正文的情形。
        let beforeClause = #"(?<![^\r\n,.;:!?，。；：！？、])[\p{Zs}]*那个[\p{Zs}]*[,，、][\p{Zs}]*(?=[^\s,.;:!?，。；：！？、])"#
        return text.replacingOccurrences(of: standalone, with: "", options: .regularExpression)
            .replacingOccurrences(of: beforeClause, with: "", options: .regularExpression)
    }

    static func collapseRepeats(_ text: String) -> String {
        // 只折叠常被口吃重复的代词、指示词和英文虚词。
        let chinese = #"([我你他她它]们|这个|[我你他她它这])(?:\1)+"#
        let english = #"\b(the|a|an|i|we|you|it|to|of|in|that|is|and|but)(?:[ \t]+\1\b)+"#
        return text.replacingOccurrences(of: chinese, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: english, with: "$1", options: [.regularExpression, .caseInsensitive])
    }

    private static let fullWidth: [Character: Character] = [
        ",": "，", ".": "。", "!": "！", "?": "？", ":": "：", ";": "；",
        "(": "（", ")": "）", "[": "［", "]": "］",
    ]
    private static let halfWidth: [Character: Character] = {
        var mapping = Dictionary(uniqueKeysWithValues: fullWidth.map { ($0.value, $0.key) })
        mapping["、"] = ","
        mapping["．"] = "."
        return mapping
    }()

    private static let abbreviations = #"(?i)(?<![a-z])(?:(?:[a-z]\.){2,}|(?:etc|mr|mrs|ms|dr|vs)\.)(?![a-z])"#
    private static let webAddresses =
        #"(?i)(?<![a-z0-9._%+@-])(?:[a-z][a-z0-9+.-]*://[^\s<>"“”]+|"#
        + #"(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+(?:xn--[a-z0-9-]+|[a-z]{2,})(?![a-z0-9-])(?::[0-9]+)?(?:[/?#][^\s<>"“”]*)?)"#
    private static let protectedPunctuation = try? NSRegularExpression(
        pattern: webAddresses + #"|[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}|"#
            + #"(?<=[a-z0-9])\.(?=[a-z0-9])|(?<=[0-9])[,:](?=[0-9])|\.\.\.+|"# + abbreviations
    )

    static func adjustPunctuation(_ text: String, style: TextPunctuationStyle) -> String {
        guard style != .keep else { return text }
        let mapping = style == .halfWidth ? halfWidth : fullWidth
        let matches = protectedPunctuation?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
        var end = text.startIndex
        var output = ""
        for match in matches {
            guard let range = Range(match.range, in: text) else { continue }
            output.append(contentsOf: text[end..<range.lowerBound].map { mapping[$0] ?? $0 })
            output.append(contentsOf: text[range])
            end = range.upperBound
        }
        output.append(contentsOf: text[end...].map { mapping[$0] ?? $0 })
        return output
    }

    static func dropTrailingPeriod(_ text: String) -> String {
        guard let last = text.last, last == "。" || last == "." else { return text }
        if last == "." {
            if text.dropLast().last.map({ $0.isUppercase || $0 == "." }) == true { return text }
            if let range = text.range(of: abbreviations + "$", options: .regularExpression),
               range.upperBound == text.endIndex { return text }
        }
        return String(text.dropLast())
    }
}
