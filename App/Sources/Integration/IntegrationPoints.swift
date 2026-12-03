import SwiftUI

// 三个功能包的接入点。
//
// App 是唯一把各包组装起来的地方：SystemKit 和 VoiceUI 不依赖识别相关的包，
// VoiceCore / VoiceEngines 不依赖界面。下面两个协议是 App 内部的适配层，不是包与包之间的接口，
// 等各包交回后在 B-02 里用真实实现替换演示实现。包与包之间的接口要改，先经统筹。
//
// | 接入点 | 现在 | B-02 换成 |
// | --- | --- | --- |
// | `DictationSession` | `DemoDictationSession`（不录音，定时走流程） | VoiceCore 的录音会话状态机 + VoiceEngines 的千问引擎与音频采集 |
// | `PanelContentFactory` | `PlaceholderPanelFactory`（占位胶囊） | VoiceUI 的浮窗界面 |
// | 文字后处理 | 无 | VoiceCore 的文本后处理（预览与最终结果同一套规则） |

/// 一次听写会话对外报告的状态。迟到的回调由会话实现用"会话代次"隔离，这里收到的都是当前会话的。
enum DictationState: Equatable {
    case idle
    /// 正在录音；`preview` 是预览文字（只显示，不输入到目标应用）。
    case listening(preview: String)
    /// 已结束录音、正在采集尾音和出最终结果。
    case processing
    /// 最终文字。App 收到后只提交一次。
    case finished(text: String)
    /// 识别失败或麦克风中断；录音已保留，可以直接重试。
    case failed(message: String)
    case cancelled
}

/// 听写会话。
// TODO(实现方): B-02 用 VoiceCore 的会话状态机实现这个协议：
//   按快捷键立即开始录音、模型未就绪先暂存再补送；结束时立刻进入 processing 并继续采集约 1 秒尾音；
//   失败时保留录音可重试；Esc 取消后迟到的结果不得影响下一次。
@MainActor
protocol DictationSession: AnyObject {
    var onStateChange: ((DictationState) -> Void)? { get set }
    func start()
    func finish()
    func cancel()
}

/// 浮窗内容。
// TODO(实现方): B-02 用 VoiceUI 的浮窗视图实现；SystemKit 的 FloatingPanelHost 只负责窗口机制。
@MainActor
protocol PanelContentFactory {
    func makeContent(model: PanelModel) -> AnyView
}

/// 浮窗显示用的状态（由 App 根据 DictationState 更新）。
@MainActor
@Observable
final class PanelModel {
    private(set) var state: DictationState = .idle
    func update(_ state: DictationState) { self.state = state }
}
