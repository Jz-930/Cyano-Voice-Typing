#if DEBUG
import VoiceCore

/// 隔离调试进程只接受一次性的合成样本，没有真实麦克风退路。
actor ScriptedTestInput: AudioSource {
    private var queued: [Float]?
    private var active: ScriptedAudioSource?

    func setSamples(_ samples: [Float]) {
        queued = samples
    }

    func start() async throws -> AsyncThrowingStream<AudioChunk, Error> {
        guard let samples = queued else { throw AudioSourceError.permissionDenied }
        queued = nil
        let source = ScriptedAudioSource(script: samples)
        active = source
        return try await source.start()
    }

    func stop() async {
        await active?.stop()
        active = nil
    }

    func discardQueuedSamples() {
        queued = nil
    }
}
#endif
