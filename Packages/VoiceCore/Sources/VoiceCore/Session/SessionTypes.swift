import Foundation

/// 把最终文字送到目标应用。由 App 用系统线的文字输入能力实现（SystemKit 不依赖本包，App 里写适配）。
public protocol TextDelivering: Sendable {
    /// 每次会话最多调用一次。抛错表示没送到，控制器会保留文字，允许重试。
    /// 返回实际的送达方式：界面据此决定是否提示"已复制，请手动粘贴"。
    func deliver(_ text: String) async throws -> DeliveryMethod
}

/// 文字实际是怎么送到的。
public enum DeliveryMethod: Equatable, Sendable {
    /// 已直接输入到目标应用（粘贴或辅助功能写入）。
    case inserted
    /// 没能直接输入，文字已复制到剪贴板，需要用户手动粘贴（缺权限、安全输入框等）。
    case copiedToClipboard
}

/// 会话所处的阶段。界面按它显示浮窗。
public enum SessionPhase: Equatable, Sendable {
    /// 空闲。
    case idle
    /// 正在录音。模型可能还在加载，录音先存着，就绪后补送。
    case recording
    /// 已按结束，正在收尾音。界面应立刻显示"正在处理"。
    case finishing
    /// 正在出最终结果（含等待模型就绪）。
    case transcribing
    /// 正在把文字送到目标应用。此阶段不能再取消。
    case delivering
    /// 失败。`SessionFailure.canRetry` 为真时录音还在，可以直接重试。
    case failed(SessionFailure)

    /// 是否处在一次会话之中（可以按 Esc 取消）。
    public var isCancellable: Bool {
        switch self {
        case .recording, .finishing, .transcribing, .failed: true
        case .idle, .delivering: false
        }
    }
}

/// 会话失败的原因。
public struct SessionFailure: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// 麦克风打不开（权限、设备）。没有录音，不能重试。
        case audioStart
        /// 录音中途设备断开。已录部分保留。
        case audioInterrupted
        /// 模型加载失败。录音保留。
        case engineLoad
        /// 识别失败。录音保留。
        case recognition
        /// 文字没送到目标应用。识别结果保留，重试时直接重送，不再识别。
        case delivery
    }

    public var kind: Kind
    public var message: String
    public var canRetry: Bool
    /// 麦克风这一侧失败的具体原因；其他种类的失败为 nil。
    public var audioReason: AudioFailureReason?

    public init(kind: Kind, message: String, canRetry: Bool, audioReason: AudioFailureReason? = nil) {
        self.kind = kind
        self.message = message
        self.canRetry = canRetry
        self.audioReason = audioReason
    }
}

/// 一次会话结束时发出的事件，给 App 做提示音、日志等。
public enum SessionEvent: Equatable, Sendable {
    /// 文字已送达，只报告送达方式。
    case delivered(DeliveryMethod)
    /// 识别结果为空，没有输入任何东西。
    case emptyResult
    /// 用户取消。
    case cancelled
    /// 失败，见 `SessionFailure`。
    case failed(SessionFailure)
}
