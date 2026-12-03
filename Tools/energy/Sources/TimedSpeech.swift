import CryptoKit
import Foundation
import VoiceCore

enum SpeechFixture: String, Sendable {
    case standard
    case quiet
}

struct TimedSpeech: Sendable {
    static let chunkSeconds = 0.1
    static let chunkSamples = SpeechAudio.sampleRate / 10
    let samples: [Float]
    let early: Double
    let talkStart: Double
    let talkEnd: Double
    let quietGain: Float?
    let silenceStart: Double
    let silenceEnd: Double
    let stopAt: Double
    let digest: String

    init(directory: URL, fixture: SpeechFixture) throws {
        let gap = [Float](repeating: 0, count: SpeechAudio.sampleRate / 4)
        func load(_ range: ClosedRange<Int>) throws -> [Float] {
            try range.flatMap { index in
                let name = String(format: "passage-%02d.wav", index)
                return try SampleStore.readWAV(directory.appending(path: name)) + gap
            }
        }
        let prefix: [Float]
        let silence: [Float]
        let suffix: [Float]
        switch fixture {
        case .standard:
            prefix = try load(1...5)
            silence = [Float](repeating: 0, count: 7 * SpeechAudio.sampleRate)
            suffix = try load(6...7)
            early = 5
            talkStart = 20
            talkEnd = 25
            quietGain = nil
        case .quiet:
            prefix = try load(5...5)
            silence = [Float](repeating: 0, count: SpeechAudio.sampleRate * 27 / 10)
            let gain: Float = 0.035
            suffix = try load(20...20).map { $0 * gain }
            early = 1.5
            talkStart = 2
            talkEnd = 4
            quietGain = gain
        }
        samples = prefix + silence + suffix
        silenceStart = ceil(Double(prefix.count) / Double(Self.chunkSamples)) / 10
        silenceEnd = floor(Double(prefix.count + silence.count) / Double(Self.chunkSamples)) / 10
        stopAt = (ceil(Double(samples.count) / Double(Self.chunkSamples)) - 8) / 10
        digest = samples.withUnsafeBytes { bytes in
            SHA256.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined()
        }
    }
}

actor TimedAudioSource: AudioSource {
    private let speech: TimedSpeech
    private var task: Task<Void, Never>?
    private var continuation: AsyncThrowingStream<AudioChunk, Error>.Continuation?
    private(set) var startedAt: Double?

    init(speech: TimedSpeech) { self.speech = speech }

    func start() throws -> AsyncThrowingStream<AudioChunk, Error> {
        guard task == nil else { throw AudioSourceError.deviceUnavailable(.busy) }
        let (stream, continuation) = AsyncThrowingStream<AudioChunk, Error>.makeStream()
        let clock = ContinuousClock()
        let origin = clock.now
        let script = speech.samples
        startedAt = monotonicSeconds()
        self.continuation = continuation
        task = Task {
            var offset = 0
            var block = 0
            let zeros = [Float](repeating: 0, count: TimedSpeech.chunkSamples)
            while !Task.isCancelled {
                // 帧结束时才送入，和真实音频采集一致。用绝对时钟避免睡眠误差累加。
                block += 1
                let deadline = origin + .seconds(Double(block) * TimedSpeech.chunkSeconds)
                do { try await clock.sleep(until: deadline) } catch { return }
                guard !Task.isCancelled else { return }
                var frame = zeros
                if offset < script.count {
                    let end = min(script.count, offset + TimedSpeech.chunkSamples)
                    frame.replaceSubrange(0..<end - offset, with: script[offset..<end])
                }
                continuation.yield(AudioChunk(samples: frame))
                offset += TimedSpeech.chunkSamples
            }
        }
        return stream
    }

    func stop() {
        task?.cancel()
        task = nil
        continuation?.finish()
        continuation = nil
    }
}
