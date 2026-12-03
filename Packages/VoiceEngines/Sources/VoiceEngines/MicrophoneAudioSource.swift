import Foundation
import VoiceCore

/// 真实麦克风采集。框架阶段只占位：`start()` 抛 `AudioSourceError.notImplemented`。
///
/// TODO(实现方): 用 AVAudioEngine 的 inputNode 装 tap，实现：
/// - 在专用队列上启动，不占主线程；首次使用前检查并请求麦克风权限（AVCaptureDevice.requestAccess(for: .audio)），
///   被拒时抛 `.permissionDenied`。
/// - 用 AVAudioConverter 把设备格式（常见 48 kHz 立体声）转成 16 kHz 单声道 Float32，按约 100 毫秒一块送出。
/// - 处理设备切换和断开（AVAudioEngineConfigurationChange 通知、默认输入设备变化）：录音中断时以
///   `.interrupted` 结束流，控制器会保留已录部分供重试。
/// - 按快捷键到第一块音频的延迟要尽量短（目标 100 毫秒内）；可以考虑预热 AVAudioEngine，但不能常开麦克风指示灯。
/// - 自动测试不用真实麦克风：测试一律用 `ScriptedAudioSource`。
public actor MicrophoneAudioSource: AudioSource {
    public init() {}

    public func start() async throws -> AsyncThrowingStream<AudioChunk, Error> {
        throw AudioSourceError.notImplemented
    }

    public func stop() async {}
}
