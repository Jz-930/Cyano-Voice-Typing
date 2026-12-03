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
/// - `stop()` 之后流正常结束（`finish()`）。设备中途断开时流以错误结束（`AudioSourceError.interrupted`）。
/// - 同一个实例同一时间只服务一次录音；上一次没 `stop()` 就再 `start()` 的行为由实现决定，调用方不这样用。
public protocol AudioSource: Sendable {
    func start() async throws -> AsyncThrowingStream<AudioChunk, Error>
    func stop() async
}

public enum AudioSourceError: Error, Sendable, Equatable {
    /// 没有麦克风权限。
    case permissionDenied
    /// 没有可用的输入设备，或设备打不开。
    case deviceUnavailable(String)
    /// 录音中途设备断开或被占用。
    case interrupted(String)
    /// 尚未实现。
    case notImplemented
}

extension AudioSourceError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .permissionDenied: "没有麦克风权限"
        case let .deviceUnavailable(reason): "麦克风不可用：\(reason)"
        case let .interrupted(reason): "录音中断：\(reason)"
        case .notImplemented: "麦克风采集尚未实现"
        }
    }
}
