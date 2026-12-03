import Foundation

/// 一块采集到的音频：16 kHz 单声道 Float32。
public struct AudioChunk: Sendable, Equatable {
    public var samples: [Float]

    public init(samples: [Float]) {
        self.samples = samples
    }

    /// 均方根电平，0...1，给浮窗画音量用。
    public var level: Float {
        guard !samples.isEmpty else { return 0 }
        let sum = samples.reduce(Float(0)) { $0 + $1 * $1 }
        return min(1, (sum / Float(samples.count)).squareRoot())
    }
}

/// 音频来源。真实麦克风、测试用的脚本音频都实现这个接口。
///
/// 约定：
/// - `start()` 返回音频块的流，块已经转成 16 kHz 单声道。打开设备失败时直接抛错。
/// - `stop()` 之后流正常结束（`finish()`）。设备中途断开时流以错误结束（`AudioSourceError.interrupted`），此前送出的块仍然有效。
/// - 流不设缓冲上限：消费方一时来不及取（模型加载、识别期间），音频也要留着，不能丢。
/// - 同一个实例同一时间只服务一次录音；上一次没 `stop()` 就再 `start()` 的行为由实现决定，调用方不这样用。
public protocol AudioSource: Sendable {
    func start() async throws -> AsyncThrowingStream<AudioChunk, Error>
    func stop() async
}

/// 录音出问题的具体原因。固定的几种，是程序自己的字样，不含用户内容，可以记进日志，也可以换成人话显示给用户。
public enum AudioFailureReason: String, Sendable, Equatable, CaseIterable {
    /// 没有麦克风权限。
    case permissionDenied
    /// 找不到要用的输入设备（所选设备没接上，或系统里没有输入设备）。
    case deviceNotFound
    /// 输入设备打不开或启动不了。
    case deviceOpenFailed
    /// 输入设备给的音频格式用不了。
    case formatUnsupported
    /// 上一次录音还没结束。
    case busy
    /// 录音中输入设备被拔掉或消失了。
    case deviceDisconnected
    /// 录音中用户在设置里换了输入设备。
    case deviceSwitched
    /// 系统音频配置变了，重新接入输入设备没成功。
    case captureRestartFailed
    /// 输入设备一直没有送来声音，重新接入后仍然没有。
    case noAudio
    /// 采到的音频处理不了（缺时间戳、格式转换出错）。
    case processingFailed
}

public enum AudioSourceError: Error, Sendable, Equatable {
    /// 没有麦克风权限。
    case permissionDenied
    /// 没有可用的输入设备，或设备打不开。
    case deviceUnavailable(AudioFailureReason)
    /// 录音中途断了。此前送出的音频都有效，调用方可以保留下来重试。
    case interrupted(AudioFailureReason)

    /// 具体原因，给日志和失败提示用。
    public var reason: AudioFailureReason {
        switch self {
        case .permissionDenied: .permissionDenied
        case let .deviceUnavailable(reason), let .interrupted(reason): reason
        }
    }
}

extension AudioSourceError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .permissionDenied: "没有麦克风权限"
        case let .deviceUnavailable(reason): "麦克风不可用：\(reason.rawValue)"
        case let .interrupted(reason): "录音中断：\(reason.rawValue)"
        }
    }
}
