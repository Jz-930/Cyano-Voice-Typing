import Foundation
import VoiceCore
import VoiceEngines

private actor TimedPreviewEngine: SpeechEngine {
    private let engine: QwenSpeechEngine
    nonisolated let model: EngineModel
    private(set) var completions: [(audio: Double, instant: ContinuousClock.Instant)] = []

    init(_ engine: QwenSpeechEngine) {
        self.engine = engine
        model = engine.model
    }

    private(set) var state: EngineState = .ready

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        try await engine.prepare(progress: progress)
        state = await engine.state
    }

    func transcribe(_ request: TranscriptionRequest) async throws -> Transcription {
        let result = try await engine.transcribe(request)
        if request.purpose == .preview { completions.append((request.audioDuration, .now)) }
        return result
    }

    func unload() async {
        await engine.unload()
        state = .unloaded
    }
}

private struct InMemoryDelivery: TextDelivering {
    func deliver(_ text: String) async throws -> DeliveryMethod { .inserted }
}

@MainActor
func measurePreviewCadence(samples: [Float], engine: QwenSpeechEngine) async -> [Double] {
    let timed = TimedPreviewEngine(engine)
    let controller = RecordingSessionController(engine: timed, audioSource: ScriptedAudioSource(script: samples),
                                                delivery: InMemoryDelivery())
    controller.start()
    let deadline = ContinuousClock.now + .seconds(30)
    while controller.recordedDuration < 25, ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(40))
    }
    controller.shutdown()
    let updates = await timed.completions
    return zip(updates, updates.dropFirst()).compactMap { first, second in
        guard (20...25).contains(second.audio) else { return nil }
        return Double(first.instant.duration(to: second.instant) / .microseconds(1)) / 1_000_000
    }
}
