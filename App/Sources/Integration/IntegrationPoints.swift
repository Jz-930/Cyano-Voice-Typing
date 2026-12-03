import SwiftUI

// 各功能包在 App 里的接入点。
//
// App 是唯一把各包组装起来的地方：SystemKit 和 VoiceUI 不依赖识别相关的包，
// VoiceCore / VoiceEngines 不依赖界面。
//
// | 接入点 | 现在 | 以后 |
// | --- | --- | --- |
// | 录音会话 | VoiceCore 的 `RecordingSessionController`（AppModel 直接持有） | 不变 |
// | 识别引擎 | VoiceEngines 的 `EngineFactory`，按设置选 1.7B / 0.6B / 模拟（`EngineSetup`） | 不变 |
// | 音频来源 | `SwitchableAudioSource`：平时是麦克风（实现方待做），调试时换成合成语音 | 不变 |
// | 文字送达 | `SystemKitTextDelivery`：SystemKit 的 `TextInserter` 包成 VoiceCore 的 `TextDelivering` | 不变 |
// | 浮窗内容 | `PlaceholderPanelFactory`（占位胶囊） | **只换这一处**：VoiceUI 的浮窗视图 |
//
// 浮窗内容只读 `PanelModel`。它只含界面要的值，不暴露 VoiceCore 的类型，
// 所以 VoiceUI 不必依赖识别相关的包；由 AppModel 把会话状态翻译过来。

/// 浮窗内容。界面线做完 VoiceUI 后，写一个实现这个协议的工厂（放在 App 里，把 `PanelModel` 交给 VoiceUI 的视图），
/// 在 `AppModel` 里把 `panelFactory` 换掉即可，别处不用动。
@MainActor
protocol PanelContentFactory {
    func makeContent(model: PanelModel) -> AnyView
}

/// 浮窗所处的阶段。
enum PanelStage: Equatable {
    /// 没有会话，浮窗隐藏。
    case idle
    /// 正在录音。
    case recording
    /// 已按结束：收尾音、识别、送达都算"正在处理"。
    case processing
    /// 刚送达，短暂显示后隐藏。
    case delivered(PanelDelivery)
    /// 刚取消，短暂显示后隐藏。
    case cancelled
    /// 失败。`canRetry` 为真时录音或文字还在，可以直接重试（菜单"重试"，以后浮窗上也要有按钮）。
    case failed(message: String, canRetry: Bool)
}

/// 文字是怎么送到的。
enum PanelDelivery: Equatable {
    /// 已直接输入到目标应用。
    case inserted
    /// 已复制到剪贴板，需要用户按 ⌘V；`reason` 是给用户看的原因。
    case copiedToClipboard(reason: String)
}

/// 识别模型的状态。
enum PanelEngineStatus: Equatable {
    case unloaded
    case loading
    case ready
    case failed(String)
}

/// 浮窗显示用的状态，由 AppModel 根据会话控制器更新。
@MainActor
@Observable
final class PanelModel {
    var stage: PanelStage = .idle
    /// 预览文字（已经过后处理）。只显示，不输入到目标应用。
    var previewText = ""
    var engineStatus: PanelEngineStatus = .unloaded
    /// 当前模型给用户看的名字，如"千问 1.7B（8 位）"。
    var modelName = ""
    /// 最近一块音频的电平，0...1。
    var audioLevel: Float = 0
    /// 本次已录时长（秒）。
    var recordedDuration: TimeInterval = 0

    init() {}
}
