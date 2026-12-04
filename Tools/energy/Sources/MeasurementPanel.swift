import AppKit
import SwiftUI
import SystemKit
import VoiceCore
import VoiceUI

private final class TemporaryPlacement: PanelPlacementStore {
    func load() -> PanelPlacement? { nil }
    func save(_ placement: PanelPlacement?) {}
}

struct SessionSnapshot: Sendable {
    let phase: SessionPhase
    let preview: String
    let engine: VoiceCore.EngineState
    let level: Float
    let duration: Double
#if ENERGY_CAPTURE_ACTIVITY
    let captureStarted: Bool
    let activePreviewEnabled: Bool?
#endif

    @MainActor
    init(_ controller: RecordingSessionController) {
        phase = controller.phase
        preview = controller.previewText
        engine = controller.engineState
        level = controller.audioLevel
        duration = controller.recordedDuration
#if ENERGY_CAPTURE_ACTIVITY
        captureStarted = controller.isCapturingAudio
        activePreviewEnabled = controller.activePreviewEnabled
#endif
    }
}

@MainActor
final class MeasurementPanel {
    private let host = FloatingPanelHost(store: TemporaryPlacement())
    private let factory = VoiceUIPanelFactory()
    private let model = PanelModel()
    private var previousPreview = ""
    private var displayedPreview = ""
    private(set) var requestedVisible = false

    var visible: Bool { host.isVisible && host.windowNumber > 0 }

    var captureCard: Bool? {
#if ENERGY_APP_POWER_HUD
        HUDPresentation(VoiceUIPanelFactory.hudState(.init(model))).card == .capture
#else
        nil
#endif
    }

    var didCapture: Bool? {
#if ENERGY_APP_POWER_HUD
        model.captureStarted
#else
        nil
#endif
    }

    init() throws {
        guard let screen = NSScreen.main else { throw BenchError("没有可用显示器") }
        host.ignoresMouseEvents = true
        let content = factory.makeContent(model: model, hooks: PanelHostHooks(
            retry: {}, cancel: {}, setOnScreen: { [weak self] in
                self?.requestedVisible = $0
                if $0 { self?.host.show() } else { self?.host.hide() }
            }, setAcceptsMouse: { _ in }, closed: {}))
        let layout = content.layout(.init(caretRect: nil, visibleFrame: screen.visibleFrame, preference: .bottom))
        model.placement = layout.placement
        host.setExplicitFrame(layout.frame)
        host.setContent(content.view)
    }

    func apply(_ snapshot: SessionSnapshot) -> String {
        model.engineStatus = switch snapshot.engine {
        case .unloaded: .unloaded
        case .loading: .loading
        case .ready: .ready
        case .failed: .failed
        }
        model.audioLevel = snapshot.level
        model.recordedDuration = snapshot.duration
#if ENERGY_APP_POWER_HUD
        model.captureStarted = snapshot.captureStarted
        model.powerSaving = snapshot.activePreviewEnabled == false
#endif
        switch snapshot.phase {
        case .recording:
            model.stage = .recording
            model.previewText = snapshot.preview
        case .finishing, .transcribing, .delivering:
            model.stage = .processing
            model.previewText = snapshot.preview
        case .idle, .failed:
            break
        }
        if model.previewText != previousPreview {
            previousPreview = model.previewText
            let presentation = HUDPresentation(VoiceUIPanelFactory.hudState(.init(model)))
            if case let .preview(text) = presentation.card {
                displayedPreview = text
            } else {
                displayedPreview = ""
            }
        }
        return displayedPreview
    }

    func delivered() {
        model.previewText = ""
        model.stage = .delivered(.inserted)
    }

    func hide() { host.hide() }
}
