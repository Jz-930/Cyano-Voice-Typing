import Foundation

/// 浮窗的全部输入。朴素的值类型，由 App 把核心线的会话控制器映射过来；本包不认识录音和识别。
///
/// 映射参考（App 来做）：
/// - 按下快捷键、开始录音 → `phase = .listening`；模型还没就绪时 `model = .loading(progress:)`。
/// - 出预览 → 改 `previewText`（已经过文本后处理的文字）；音量 → 改 `inputLevel`。
/// - 再按一次 → `phase = .processing`（立刻切，尾音照录）。
/// - 文字已输入 → `.delivered(.typed)`；改为复制 → `.delivered(.copiedToClipboard)`。
/// - 失败、麦克风中断 → `.failed(...)`；Esc 取消或收尾 → `.hidden`。
public struct HUDState: Equatable, Sendable {
    public var phase: HUDPhase
    /// 临时复制前需要确认的操作。只在已复制状态使用。
    public var copyReason: HUDCopyReason
    /// 预览文字。只显示，不输入。聆听和处理中都用它。
    public var previewText: String
    public var model: HUDModelStatus
    /// 输入音量，0…1（均方根电平）。普通模式影响圆点里细环的幅度，省电模式驱动音量条。
    /// 界面按 `HUDLevel` 分档显示，档位不变时不重绘。
    public var inputLevel: Double
    /// 浮窗摆在哪里（窗口由系统线的宿主摆，这里只决定画法：对齐、朝哪边长、哪个角朝圆点）。
    public var placement: HUDPlacement
    /// 省电模式：这一次听写不出预览。为 true 时聆听期间显示麦克风、"正在听"和一组音量条，
    /// `previewText` 不显示；结束后照常"正在识别…"再送达。传这一次听写开始时的值，录音中途用户改了设置也不变。
    public var powerSaving: Bool
    /// 麦克风是否已真正开始收音（设备出了第一块声音）。按下快捷键到设备就绪之间为 false。
    /// 只影响省电模式的麦克风图形：没开始时淡一些，开始后变实。普通模式不看它。
    public var captureStarted: Bool

    public init(phase: HUDPhase = .hidden,
                previewText: String = "",
                copyReason: HUDCopyReason = .standard,
                model: HUDModelStatus = .ready,
                inputLevel: Double = 0,
                placement: HUDPlacement = .caretBelow,
                powerSaving: Bool = false,
                captureStarted: Bool = true)
    {
        self.phase = phase
        self.copyReason = copyReason
        self.previewText = previewText
        self.model = model
        self.inputLevel = inputLevel
        self.placement = placement
        self.powerSaving = powerSaving
        self.captureStarted = captureStarted
    }

    /// 除了音量以外是否都一样。
    func matchesIgnoringLevel(_ other: HUDState) -> Bool {
        var a = self
        a.inputLevel = other.inputLevel
        return a == other
    }

    public static let hidden = HUDState()
}

public enum HUDPhase: Equatable, Sendable {
    /// 不显示。
    case hidden
    /// 正在录音。有没有预览、模型是否就绪看其他字段。
    case listening
    /// 已按结束键：正在收尾音、出最终结果。
    case processing
    /// 没有识别到文字，短暂停留后收起。
    case emptyResult
    /// 文字已送达。
    case delivered(HUDDelivery)
    /// 失败或中断，录音已保留。不会自动消失。
    case failed(HUDFailure)
}

public enum HUDModelStatus: Equatable, Sendable {
    /// 加载中。`progress` 为 0…1，拿不到进度传 nil。
    case loading(progress: Double?)
    case ready
}

public enum HUDDelivery: Equatable, Sendable {
    /// 已直接输入到光标处。
    case typed
    /// 无法直接输入，已复制到剪贴板，等用户手动粘贴。
    case copiedToClipboard
}

public enum HUDCopyReason: Equatable, Sendable {
    case standard
    case finishComposing
    case confirmLocation

    var hint: String {
        switch self {
        case .standard: Strings.HUD.copiedHint
        case .finishComposing: Strings.HUD.copiedComposingHint
        case .confirmLocation: Strings.HUD.copiedTargetHint
        }
    }
}

public struct HUDFailure: Equatable, Sendable {
    public var reason: HUDFailureReason
    /// 能不能直接重试（录音还在）。
    public var canRetry: Bool
    /// 已保留的录音时长（秒）。有值时显示成"已保留 0:09"。
    public var retainedSeconds: Double?
    /// 具体原因的一句短话（已本地化），如"输入设备已断开"。有值时代替按 `reason` 取的默认标题，图标仍按 `reason`。
    public var title: String?

    public init(reason: HUDFailureReason, canRetry: Bool = true, retainedSeconds: Double? = nil,
                title: String? = nil) {
        self.reason = reason
        self.canRetry = canRetry
        self.retainedSeconds = retainedSeconds
        self.title = title
    }
}

public enum HUDFailureReason: Equatable, Sendable {
    /// 识别失败。
    case recognitionFailed
    /// 录音中途麦克风断开。
    case microphoneInterrupted
    /// 没有麦克风权限或没有可用的输入设备。
    case microphoneUnavailable
    /// 模型没能加载。
    case modelUnavailable
    /// 其他：直接给一句短标题（已本地化）。
    case other(title: String)
}

/// 浮窗的摆放方式。
public enum HUDPlacement: String, Equatable, Sendable, CaseIterable {
    /// 文字光标正下方，左缘对齐光标。主形态。
    case caretBelow
    /// 光标下方放不下时改到光标上方，卡片朝上长。
    case caretAbove
    /// 固定在屏幕底部正中、程序坞上方。拿不到光标位置时的退路（D17），也可由用户在设置里选。
    /// 固定位置只有这一种：用户明确不要放在屏幕上方。
    case aboveDock

    /// 是否跟随光标。
    public var followsCaret: Bool { self == .caretBelow || self == .caretAbove }
    /// 卡片是否朝上长（内容贴画布底边）。
    public var growsUpward: Bool { self == .caretAbove || self == .aboveDock }
    /// 内容在画布里是否水平居中（否则贴左）。
    public var isCentered: Bool { !followsCaret }
}

/// 浮窗对外的回调。
@MainActor
public struct HUDActions {
    /// 点"重试"：用保留的录音重新识别。
    public var retry: () -> Void
    /// 点"×"：丢弃这次录音。
    public var cancel: () -> Void
    /// 浮窗收起动画放完，可以把窗口撤掉了。
    public var closed: () -> Void

    public init(retry: @escaping () -> Void = {}, cancel: @escaping () -> Void = {}, closed: @escaping () -> Void = {}) {
        self.retry = retry
        self.cancel = cancel
        self.closed = closed
    }
}
