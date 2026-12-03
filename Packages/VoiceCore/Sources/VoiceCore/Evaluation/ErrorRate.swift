import Foundation

/// 识别准确率的计算：中文按字、英文按词、中英夹杂时两者混合计（即常说的混合错误率 MER）。
///
/// 归一化规则：全角转半角、转小写、去掉标点和空白；连续的拉丁字母或数字算一个词，
/// 其余每个汉字（或其他非拉丁文字）各算一个单位。撇号保留在英文单词内部（`it's`）。
public enum ErrorRate {
    /// 一次比较的结果。
    public struct Result: Sendable, Equatable {
        /// 替换、插入、删除的总数。
        public var edits: Int
        /// 参考文本的单位数。
        public var referenceLength: Int

        public init(edits: Int, referenceLength: Int) {
            self.edits = edits
            self.referenceLength = referenceLength
        }

        /// 错误率。参考为空时：识别也为空记 0，否则记 1。
        public var rate: Double {
            referenceLength > 0 ? Double(edits) / Double(referenceLength) : (edits == 0 ? 0 : 1)
        }

        /// 累加多句的结果，得到按单位加权的总错误率。
        public static func + (lhs: Result, rhs: Result) -> Result {
            Result(edits: lhs.edits + rhs.edits, referenceLength: lhs.referenceLength + rhs.referenceLength)
        }

        public static let zero = Result(edits: 0, referenceLength: 0)
    }

    /// 比较参考文本和识别文本。
    public static func compare(reference: String, hypothesis: String) -> Result {
        let ref = units(reference)
        let hyp = units(hypothesis)
        return Result(edits: editDistance(ref, hyp), referenceLength: ref.count)
    }

    /// 把文本切成比较单位。
    public static func units(_ text: String) -> [String] {
        let folded = text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
        var result: [String] = []
        var word = ""

        func flushWord() {
            // 去掉词两端的撇号，例如引号用法的 'abc'。
            let trimmed = word.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
            if !trimmed.isEmpty { result.append(trimmed) }
            word = ""
        }

        for character in folded.lowercased() {
            if character.isASCII, character.isLetter || character.isNumber {
                word.append(character)
            } else if character == "'" || character == "’", !word.isEmpty {
                word.append("'")
            } else {
                flushWord()
                if character.isLetter || character.isNumber {
                    result.append(String(character))
                }
            }
        }
        flushWord()
        return result
    }

    /// 两个序列的编辑距离（Levenshtein）。
    public static func editDistance<T: Equatable>(_ a: [T], _ b: [T]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let substitution = previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)
                current[j] = min(substitution, previous[j] + 1, current[j - 1] + 1)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// 统计识别文本里命中了几个术语（按归一化后的单位序列做子串匹配，不分大小写和空格）。
    public static func termHits(_ terms: [String], in hypothesis: String) -> [String] {
        let hyp = units(hypothesis)
        return terms.filter { term in
            let needle = units(term)
            guard !needle.isEmpty, needle.count <= hyp.count else { return false }
            return (0...(hyp.count - needle.count)).contains { start in
                Array(hyp[start..<(start + needle.count)]) == needle
            }
        }
    }
}
