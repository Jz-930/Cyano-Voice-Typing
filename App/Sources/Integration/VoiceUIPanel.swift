import Observation
import SwiftUI
import SystemKit
import VoiceUI

/// 浮窗内容：VoiceUI 的 `HUDView`（方向 C · 光标气泡）。
///
/// 这里做三件事，别处不用认识 VoiceUI 的浮窗类型：
/// - 观察 `PanelModel`，翻译成 `HUDState` 交给 `HUDModel`；
/// - 把 `HUDModel` 的"该不该在屏幕上""要不要接鼠标"转给宿主；
/// - 用 `HUDLayout` 算摆法和窗口框。
@MainActor
final class VoiceUIPanelFactory: PanelContentFactory {
    private var hud: HUDModel?
    private var observation: Task<Void, Never>?
    /// 最近一次交给 `HUDModel` 的状态。`HUDModel` 会自己收起（"已输入"停 600 毫秒等），
    /// 所以要和上一次交出去的比，不能和它现在的状态比，否则会把已经收起的浮窗又推出来。
    private var lastPushed = HUDState.hidden

    func makeContent(model: PanelModel, hooks: PanelHostHooks) -> PanelContent {
        let hud = HUDModel(actions: HUDActions(retry: hooks.retry, cancel: hooks.cancel, closed: hooks.closed))
        hud.onScreenChange = hooks.setOnScreen
        self.hud = hud
        hooks.setAcceptsMouse(false)

        let snapshots = Observations { @MainActor in Snapshot(model) }
        observation?.cancel()
        observation = Task { [weak self] in
            for await snapshot in snapshots {
                guard let self else { return }
                self.push(Self.hudState(snapshot), hooks: hooks)
            }
        }
        return PanelContent(view: AnyView(HUDView(model: hud)), layout: Self.layout)
    }

    private func push(_ state: HUDState, hooks: PanelHostHooks) {
        guard state != lastPushed, let hud else { return }
        lastPushed = state
        // 先定好鼠标穿透再换状态：带按钮的失败卡片一出现就要能点。
        hooks.setAcceptsMouse(HUDPresentation(state).acceptsMouse)
        hud.update(state)
    }

    // MARK: - 状态映射（映射表见 Packages/VoiceUI/README.md）

    /// `PanelModel` 里和浮窗有关的值的一份快照。
    struct Snapshot: Equatable, Sendable {
        var stage: PanelStage
        var preview: String
        var engine: PanelEngineStatus
        var level: Float
        var duration: TimeInterval
        var powerSaving: Bool
        var captureStarted: Bool
        var placement: PanelPlacementMode
        var placementReady: Bool

        @MainActor
        init(_ model: PanelModel) {
            stage = model.stage
            preview = model.previewText
            engine = model.engineStatus
            level = model.audioLevel
            duration = model.recordedDuration
            powerSaving = model.powerSaving
            captureStarted = model.captureStarted
            placement = model.placement
            placementReady = model.placementReady
        }
    }

    static func hudState(_ s: Snapshot) -> HUDState {
        var state = HUDState(placement: hudPlacement(s.placement), captureStarted: false)
        // 模型没就绪（没加载或加载中）时报"加载中"；控制器不给进度，传 nil。
        // 加载失败会让会话进入失败阶段，这里不用单独处理。
        switch s.engine {
        case .unloaded, .loading: state.model = .loading(progress: nil)
        case .ready, .failed: state.model = .ready
        }
        switch s.stage {
        case .idle, .cancelled:
            state.phase = .hidden
        case .recording:
            // 位置还没定好时先不出现。
            state.phase = s.placementReady ? .listening : .hidden
            state.previewText = s.preview
            state.powerSaving = s.powerSaving
            state.captureStarted = s.captureStarted
            if s.captureStarted { state.inputLevel = Double(min(max(s.level, 0), 1)) }
        case .processing:
            state.phase = .processing
            state.powerSaving = s.powerSaving
            state.previewText = s.preview
        case .emptyResult:
            state.phase = .emptyResult
            state.model = .ready
        case .delivered(.inserted):
            state.phase = .delivered(.typed)
            state.model = .ready
        case let .delivered(.copiedToClipboard(reason)):
            state.phase = .delivered(.copiedToClipboard)
            state.copyReason = reason
            state.model = .ready
        case let .failed(kind, message, canRetry):
            let reason: HUDFailureReason = switch kind {
            case .microphoneUnavailable: .microphoneUnavailable
            case .microphoneInterrupted: .microphoneInterrupted
            case .modelUnavailable: .modelUnavailable
            case .recognition: .recognitionFailed
            case .delivery: .other(title: message)
            }
            // 麦克风一侧的失败带具体原因时，标题换成那句话（图标不变）。
            let title: String? = switch kind {
            case .microphoneUnavailable, .microphoneInterrupted: message.isEmpty ? nil : message
            default: nil
            }
            state.phase = .failed(HUDFailure(reason: reason, canRetry: canRetry,
                                             retainedSeconds: canRetry && s.duration > 0 ? s.duration : nil,
                                             title: title))
            state.model = .ready
        }
        if state.phase == .hidden {
            state.previewText = ""
            state.inputLevel = 0
        }
        return state
    }

    static func hudPlacement(_ mode: PanelPlacementMode) -> HUDPlacement {
        switch mode {
        case .caretBelow: .caretBelow
        case .caretAbove: .caretAbove
        case .bottom: .aboveDock
        }
    }

    // MARK: - 摆放

    static func layout(_ request: PanelLayoutRequest) -> PanelLayoutResult {
        let preference: HUDPositionPreference = request.preference == .bottom ? .aboveDock : .followCaret
        let fitsBelow = request.caretRect.map {
            HUDLayout.placement(caretRect: $0, visibleFrame: request.visibleFrame) == .caretBelow
        } ?? true
        let placement = preference.placement(caretAvailable: request.caretRect != nil, caretFitsBelow: fitsBelow)
        let frame = HUDLayout.windowFrame(placement: placement, caretRect: request.caretRect,
                                          visibleFrame: request.visibleFrame)
        let mode: PanelPlacementMode = switch placement {
        case .caretBelow: .caretBelow
        case .caretAbove: .caretAbove
        case .aboveDock: .bottom
        }
        return PanelLayoutResult(placement: mode, frame: frame)
    }
}
