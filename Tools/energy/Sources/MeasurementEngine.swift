import Foundation
import VoiceCore

struct MeasuredRequest: Encodable {
    var purpose: TranscriptionRequest.Purpose
    var at: Double
    var completedAt: Double
    var samples: Int
    var outcome: String
}

actor MeasurementEngine: SpeechEngine {
    nonisolated let model: EngineModel
    private let finalEngine: any SpeechEngine
    private let previewEngine: (any SpeechEngine)?
    private(set) var requests: [MeasuredRequest] = []

    private(set) var state: EngineState = .unloaded
    private var revision = 0

    init(finalEngine: any SpeechEngine, previewEngine: (any SpeechEngine)?) {
        self.finalEngine = finalEngine
        self.previewEngine = previewEngine
        model = finalEngine.model
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        guard state != .ready else { return }
        let revision = revision
        state = .loading
        do {
            try await finalEngine.prepare(progress: progress)
            if let previewEngine { try await previewEngine.prepare() }
            guard revision == self.revision else { throw CancellationError() }
            state = .ready
        } catch {
            if revision == self.revision {
                state = error is CancellationError ? .unloaded : .failed("测量引擎加载失败")
            }
            throw error
        }
    }

    func transcribe(_ request: TranscriptionRequest) async throws -> Transcription {
        let at = monotonicSeconds()
        let engine = request.purpose == .preview ? previewEngine ?? finalEngine : finalEngine
        var outcome = "returned"
        defer {
            requests.append(.init(purpose: request.purpose, at: at, completedAt: monotonicSeconds(),
                                  samples: request.samples.count, outcome: outcome))
        }
        do { return try await engine.transcribe(request) }
        catch {
            outcome = error is CancellationError ? "cancelled" : "failed"
            throw error
        }
    }

    func unload() async {
        revision += 1
        state = .unloaded
        if let previewEngine { await previewEngine.unload() }
        await finalEngine.unload()
    }
}

struct Receipt: Encodable {
    let at: Double
    let characters: Int
}

actor MeasurementDelivery: TextDelivering {
    private(set) var receipts: [Receipt] = []

    func deliver(_ text: String) async throws -> DeliveryMethod {
        receipts.append(Receipt(at: monotonicSeconds(), characters: text.count))
        return .inserted
    }
}
