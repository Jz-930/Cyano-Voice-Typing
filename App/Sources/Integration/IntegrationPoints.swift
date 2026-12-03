import SwiftUI
import SystemKit
import VoiceUI

// 各功能包在 App 里的接入点。
//
// App 是唯一把各包组装起来的地方：SystemKit 和 VoiceUI 不依赖识别相关的包，
// VoiceCore / VoiceEngines 不依赖界面。
//
// | 接入点 | 现在用的 |
// | --- | --- |
// | 录音会话 | VoiceCore 的 `RecordingSessionController`（AppModel 直接持有） |
// | 识别引擎 | VoiceEngines 的 `EngineFactory`，按设置选完整或轻型（`EngineSetup`） |
// | 音频来源 | `MicrophoneAudioSource`，隔离调试使用合成语音 |
// | 文字送达 | `SystemKitTextDelivery`：SystemKit 的 `TextInserter` 包成 VoiceCore 的 `TextDelivering` |
// | 浮窗内容 | `VoiceUIPanelFactory`（`VoiceUIPanel.swift`）：VoiceUI 的 `HUDView` |
// | 菜单、设置、引导 | VoiceUI 的 `MenuBarMenu` / `SettingsView` / `OnboardingView`，值和状态由 `AppModel+Interface.swift` 提供 |
//
// 浮窗内容只读 `PanelModel`。它只含界面要的值，不暴露 VoiceCore 的类型，
// 所以 VoiceUI 不必依赖识别相关的包；由 AppModel 把会话状态翻译过来。

/// 浮窗内容的工厂。要换一套浮窗界面时，写一个实现这个协议的工厂，在 `AppModel` 里把 `panelFactory` 换掉即可。
@MainActor
protocol PanelContentFactory {
    func makeContent(model: PanelModel, hooks: PanelHostHooks) -> PanelContent
}

/// 浮窗内容交给宿主的东西。
@MainActor
struct PanelContent {
    /// 放进浮窗的视图。大小固定，窗口框由 `layout` 给。
    var view: AnyView
    /// 算这一次的摆法和窗口框。窗口机制在 SystemKit，怎么对准光标由界面自己算，免得两边各算一套。
    var layout: (PanelLayoutRequest) -> PanelLayoutResult
}

/// 浮窗内容回调宿主和会话的入口。
@MainActor
struct PanelHostHooks {
    /// 点"重试"：用保留的录音重新识别。
    var retry: () -> Void
    /// 点"×"：放弃这次录音。
    var cancel: () -> Void
    /// 浮窗该不该在屏幕上（从出现到收起动画放完为 true）：宿主据此显示和撤掉窗口。
    var setOnScreen: (Bool) -> Void
    /// 内容里现在有没有可点的东西；没有时宿主让窗口对鼠标透明。
    var setAcceptsMouse: (Bool) -> Void
    /// 收起动画放完。
    var closed: () -> Void
}

struct PanelLayoutRequest {
    /// 文字光标框（全局坐标，原点在主屏左下角）；拿不到为 nil。
    var caretRect: CGRect?
    /// 浮窗所在屏幕的可见区域。
    var visibleFrame: CGRect
    var preference: PanelPositionPreference
}

struct PanelLayoutResult {
    var placement: PanelPlacementMode
    /// 窗口框，全局坐标。
    var frame: CGRect
}

/// 浮窗这一次摆在哪。
enum PanelPlacementMode: String, Equatable, Sendable {
    /// 文字光标下方，左缘对齐光标。
    case caretBelow
    /// 光标下方放不下，改到光标上方。
    case caretAbove
    /// 屏幕底部正中、程序坞上方。
    case bottom
}

/// 浮窗所处的阶段。
enum PanelStage: Equatable, Sendable {
    /// 没有会话，浮窗隐藏。
    case idle
    /// 正在录音。
    case recording
    /// 已按结束：收尾音、识别、送达都算"正在处理"。
    case processing
    /// 没有识别到文字，显示短提示后收起。
    case emptyResult
    /// 刚送达，短暂显示后收起（时长由浮窗界面定）。
    case delivered(PanelDelivery)
    /// 刚取消，浮窗收起。
    case cancelled
    /// 失败。`canRetry` 为真时录音或文字还在，可以直接重试。
    case failed(kind: PanelFailureKind, message: String, canRetry: Bool)
}

/// 失败的种类（界面按它选图标和标题）。
enum PanelFailureKind: Equatable, Sendable {
    /// 麦克风打不开（权限、设备）。
    case microphoneUnavailable
    /// 录音中途麦克风断开。
    case microphoneInterrupted
    /// 模型没能加载。
    case modelUnavailable
    /// 识别失败。
    case recognition
    /// 文字没送到目标应用。
    case delivery
}

/// 文字是怎么送到的。
enum PanelDelivery: Equatable, Sendable {
    /// 已直接输入到目标应用。
    case inserted
    /// 已复制到剪贴板，需要用户按 ⌘V；`reason` 区分粘贴前需采取的步骤。
    case copiedToClipboard(reason: HUDCopyReason)
}

/// 识别模型的状态。
enum PanelEngineStatus: Equatable, Sendable {
    case unloaded
    case loading
    case ready
    case failed
}

/// 浮窗显示用的状态，由 AppModel 根据会话控制器更新。
@MainActor
@Observable
final class PanelModel {
    var stage: PanelStage = .idle
    /// 预览文字（已经过后处理）。只显示，不输入到目标应用。
    var previewText = ""
    var engineStatus: PanelEngineStatus = .unloaded
    /// 最近一块音频的电平，0...1。
    var audioLevel: Float = 0
    /// 本次已录时长（秒）。
    var recordedDuration: TimeInterval = 0
    /// 开始这次听写时是否启用了省电模式。
    var powerSaving = false
    /// 已收到本次音频流的首块有效采样，静音也算。
    var captureStarted = false
    /// 这一次摆在哪。每次开始录音时定一次，录音过程中不变。
    var placement: PanelPlacementMode = .bottom
    /// 这一次的位置是否已经定好。开始录音时要先取光标位置（最多 250 毫秒），定好之前浮窗不出现，
    /// 免得先出现在旧位置再跳过去。
    var placementReady = true

    init() {}
}
