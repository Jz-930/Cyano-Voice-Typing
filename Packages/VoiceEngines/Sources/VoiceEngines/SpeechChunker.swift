import Foundation
import VoiceCore

/// 在停顿中央切开，连续讲话达到上限时才以短重叠切开。
enum SpeechChunker {
    struct Boundary: Equatable {
        let sample: Int
        let overlap: Bool

        var leftEnd: Int { sample + (overlap ? SpeechChunker.overlapSamples : 0) }
    }

    static let finalThreshold = 25 * SpeechAudio.sampleRate
    static let previewLimit = 7 * SpeechAudio.sampleRate
    static let overlapSamples = SpeechAudio.sampleRate / 5
    private static let energyFrame = SpeechAudio.sampleRate / 100

    static func quietPauses(in samples: ArraySlice<Float>) -> [Range<Int>] {
        var pauses: [Range<Int>] = []
        var start: Int?
        for offset in stride(from: samples.startIndex, to: samples.endIndex - energyFrame + 1, by: energyFrame) {
            let end = offset + energyFrame
            let energy = samples[offset..<end].reduce(Float(0)) { $0 + $1 * $1 } / Float(energyFrame)
            if energy <= 0.000_006_25 {
                if start == nil { start = offset }
            } else if let begin = start {
                if offset - begin >= 18 * energyFrame { pauses.append(begin..<offset) }
                start = nil
            }
        }
        return pauses
    }

    /// 取目标时长附近的中断点。未闭合的尾部停顿不当作可定稿的边界。
    static func boundary(from start: Int, through end: Int, quiet: [Range<Int>],
                         purpose: TranscriptionRequest.Purpose, vadPauses: () throws -> [Range<Int>]) rethrows -> Boundary {
        let minimum = start + 3 * SpeechAudio.sampleRate
        let target = start + 5 * SpeechAudio.sampleRate
        let maximum = min(end - SpeechAudio.sampleRate / 2,
                          start + (purpose == .preview ? previewLimit : 10 * SpeechAudio.sampleRate))
        if let cut = pauseCenter(in: quiet, from: minimum, through: maximum, near: target) {
            return Boundary(sample: cut, overlap: false)
        }
        if let cut = try pauseCenter(in: vadPauses(), from: minimum, through: maximum, near: target) {
            return Boundary(sample: cut, overlap: false)
        }
        return Boundary(sample: purpose == .preview ? min(maximum, target) : maximum, overlap: true)
    }

    static func pauseCenter(in pauses: [Range<Int>], from minimum: Int, through maximum: Int, near target: Int) -> Int? {
        pauses.lazy.map { ($0.lowerBound + $0.upperBound) / 2 }
            .filter { $0 >= minimum && $0 <= maximum }
            .min { abs($0 - target) < abs($1 - target) }
    }

    static func joining(_ prefix: String, _ next: String, overlapping: Bool) -> String {
        guard let last = prefix.last, let first = next.first else { return prefix + next }
        let separator = (last.isASCII && !last.isWhitespace && first.isASCII && first.isLetter) ? " " : ""
        if overlapping {
            let maximum = min(prefix.count, next.count, 10)
            if maximum >= 2 {
                for length in stride(from: maximum, through: 2, by: -1) {
                    let left = prefix.suffix(length)
                    let right = next.prefix(length)
                    guard left.caseInsensitiveCompare(right) == .orderedSame else { continue }
                    if left.allSatisfy(\.isASCII), length < 4 { continue }
                    return prefix + next.dropFirst(length)
                }
            }
        }
        return prefix + separator + next
    }
}
