import Foundation
import Observation
import VoiceCore
import VoiceEngines

struct PreviewCadenceReport: Codable {
    var audioStart: Double?
    var audioEnd: Double?
    var windowSeconds: Double?
    var modelCompletions: Int
    var publicationCount: Int
    /// 包含窗口开始到第一次发布、连续发布之间、最后一次发布到结束。
    var publicationGaps: [Double]
}

private actor TimedPreviewEngine: SpeechEngine {
    private let engine: QwenSpeechEngine
    nonisolated let model: EngineModel
    private(set) var completions: [ContinuousClock.Instant] = []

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
        if request.purpose == .preview { completions.append(.now) }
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
func measurePreviewCadence(samples: [Float], engine: QwenSpeechEngine) async -> PreviewCadenceReport {
    let timed = TimedPreviewEngine(engine)
    let controller = RecordingSessionController(engine: timed, audioSource: ScriptedAudioSource(script: samples),
                                                delivery: InMemoryDelivery())
    let observations = Observations {
        (text: controller.previewText, audio: controller.recordedDuration, phase: controller.phase)
    }
    let timeout = Task {
        try? await Task.sleep(for: .seconds(30))
        if !Task.isCancelled { controller.shutdown() }
    }
    defer {
        timeout.cancel()
        controller.shutdown()
    }

    var start: (Double, ContinuousClock.Instant)?
    var end: (Double, ContinuousClock.Instant)?
    var publications: [ContinuousClock.Instant] = []
    var previousText = ""
    controller.start()
    for await current in observations {
        guard current.phase == .recording else { break }
        let instant = ContinuousClock.now
        if current.audio >= 20, start == nil { start = (current.audio, instant) }
        if start != nil, !current.text.isEmpty, current.text != previousText { publications.append(instant) }
        previousText = current.text
        if current.audio >= 25 {
            end = (current.audio, instant)
            break
        }
    }

    guard let start, let end else {
        return PreviewCadenceReport(audioStart: start?.0, audioEnd: end?.0, windowSeconds: nil,
                                    modelCompletions: 0, publicationCount: publications.count, publicationGaps: [])
    }
    let boundaries = [start.1] + publications + [end.1]
    let gaps = zip(boundaries, boundaries.dropFirst()).map {
        Double($0.duration(to: $1) / .microseconds(1)) / 1_000_000
    }
    let completions = await timed.completions.filter { (start.1...end.1).contains($0) }.count
    return PreviewCadenceReport(audioStart: start.0, audioEnd: end.0, windowSeconds: gaps.reduce(0, +),
                                modelCompletions: completions, publicationCount: publications.count, publicationGaps: gaps)
}
