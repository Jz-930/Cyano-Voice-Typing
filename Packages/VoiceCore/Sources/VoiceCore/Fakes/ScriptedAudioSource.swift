import Foundation

/// 脚本音频来源：按固定节奏送出音频块，不碰麦克风。
/// 先送完 `script` 里的样本，之后一直送静音，直到 `stop()`，和真实麦克风一样不会自己结束。
/// 用于自动测试和界面演示。
public actor ScriptedAudioSource: AudioSource {
    private let script: [Float]
    private let chunkSamples: Int
    private let interval: Duration
    private let interruptAfterChunks: Int?
    private var startError: AudioSourceError?
    private var producer: Task<Void, Never>?
    private var continuation: AsyncThrowingStream<AudioChunk, Error>.Continuation?
    /// 调用过几次 `start()`，测试用。
    public private(set) var startCount = 0

    /// - Parameters:
    ///   - script: 先送出的样本（16 kHz 单声道）。默认是一段 220 Hz 的弱正弦波。
    ///   - chunkDuration: 每块的时长（秒）。
    ///   - speed: 播放倍速。1 是实时；测试里可以设大一些，用更短的墙钟时间送完同样多的音频。
    ///   - interruptAfterChunks: 送出这么多块后以 `AudioSourceError.interrupted` 结束，模拟设备断开。
    public init(script: [Float] = ScriptedAudioSource.tone(seconds: 3), chunkDuration: Double = 0.1,
                speed: Double = 1, interruptAfterChunks: Int? = nil) {
        self.script = script
        chunkSamples = max(1, Int(chunkDuration * Double(SpeechAudio.sampleRate)))
        interval = .seconds(chunkDuration / max(speed, 0.001))
        self.interruptAfterChunks = interruptAfterChunks
    }

    /// 让下一次 `start()` 失败。
    public func failNextStart(with error: AudioSourceError) {
        startError = error
    }

    public func start() async throws -> AsyncThrowingStream<AudioChunk, Error> {
        startCount += 1
        if let error = startError {
            startError = nil
            throw error
        }
        finish(throwing: nil)
        let (stream, continuation) = AsyncThrowingStream<AudioChunk, Error>.makeStream()
        self.continuation = continuation
        let script = script
        let chunkSamples = chunkSamples
        let interval = interval
        let interruptAfter = interruptAfterChunks
        producer = Task { [weak self] in
            var offset = 0
            var sent = 0
            while !Task.isCancelled {
                if let interruptAfter, sent >= interruptAfter {
                    await self?.finish(throwing: AudioSourceError.interrupted(.deviceDisconnected))
                    return
                }
                var chunk = [Float](repeating: 0, count: chunkSamples)
                if offset < script.count {
                    let end = min(script.count, offset + chunkSamples)
                    chunk.replaceSubrange(0..<(end - offset), with: script[offset..<end])
                }
                offset += chunkSamples
                continuation.yield(AudioChunk(samples: chunk))
                sent += 1
                try? await Task.sleep(for: interval)
            }
        }
        return stream
    }

    public func stop() {
        finish(throwing: nil)
    }

    private func finish(throwing error: Error?) {
        producer?.cancel()
        producer = nil
        continuation?.finish(throwing: error)
        continuation = nil
    }

    /// 生成一段弱正弦波。
    public static func tone(seconds: Double, frequency: Double = 220, amplitude: Float = 0.1) -> [Float] {
        let count = Int(seconds * Double(SpeechAudio.sampleRate))
        let step = 2 * Double.pi * frequency / Double(SpeechAudio.sampleRate)
        return (0..<count).map { amplitude * Float(sin(Double($0) * step)) }
    }
}
