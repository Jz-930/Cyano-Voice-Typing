import Foundation
import SpeechVAD
import VoiceCore

extension SileroVADModel {
    /// 返回音频内已结束的停顿；每帧之间可响应会话取消。
    func pauseRanges(in samples: ArraySlice<Float>) throws -> [Range<Int>] {
        resetState()
        defer { resetState() }
        let frameSize = Self.chunkSize
        var probabilities: [Float] = []
        for start in stride(from: samples.startIndex, to: samples.endIndex, by: frameSize) {
            try Task.checkCancellation()
            let end = min(start + frameSize, samples.endIndex)
            var frame = Array(samples[start..<end])
            if frame.count < frameSize { frame += [Float](repeating: 0, count: frameSize - frame.count) }
            probabilities.append(try processChunkThrowing(frame))
        }
        guard !probabilities.isEmpty else { return [] }
        let rate = SpeechAudio.sampleRate
        var config = VADConfig.sileroDefault
        config.minSilenceDuration = 0.18
        config.windowDuration = Float(probabilities.count * frameSize) / Float(rate)
        let speech = VADPipeline(config: config, sampleRate: rate, framesPerChunk: probabilities.count)
            .binarize(probs: probabilities)
        return zip(speech, speech.dropFirst()).compactMap { left, right in
            let start = Int((left.endTime * Float(rate)).rounded()) + samples.startIndex
            let end = Int((right.startTime * Float(rate)).rounded()) + samples.startIndex
            guard end > start else { return nil }
            return start..<end
        }
    }
}
