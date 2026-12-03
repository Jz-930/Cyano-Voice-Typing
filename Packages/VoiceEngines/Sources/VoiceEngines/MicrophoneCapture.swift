import AVFoundation
import CoreAudio
import Foundation
import VoiceCore

/// 采集过程中系统告诉我们的事。都是"发生了什么"，要不要紧由 `MicrophoneAudioSource` 判断。
enum MicrophoneCaptureEvent: Sendable, Equatable {
    /// 采集队列里有新的音频。
    case audio
    /// 音频引擎报告配置变化。这个通知很常见：自己选完设备、别的应用改了采样率、
    /// 蓝牙或接力设备上线下线都会来，不等于设备断开。
    case engineConfigurationChanged
    /// 系统的设备列表或默认输入设备变了。
    case devicesChanged
}

/// 一次打开的输入采集。只在 `MicrophoneAudioSource` 的队列上使用。
protocol MicrophoneCapturing: AnyObject {
    var format: AVAudioFormat { get }
    var queue: MicrophonePCMQueue { get }
    /// 采集还在运行，输入格式也没变。
    var isHealthy: Bool { get }
    func close()
}

/// 采集要用到的系统能力。真实实现接音频引擎和 Core Audio，测试换成假的。
protocol MicrophoneHardware: Sendable {
    func isAuthorized() -> Bool
    /// 现在该用哪个设备：`selectedID` 为 nil 时取系统默认输入。找不到返回 nil。
    func device(selectedID: String?) -> MicrophoneDevices.Device?
    /// 打开设备并开始采集。`events` 可能在任意线程调用。
    func open(_ device: MicrophoneDevices.Device,
              events: @escaping @Sendable (MicrophoneCaptureEvent) -> Void) throws -> any MicrophoneCapturing
}

struct SystemMicrophoneHardware: MicrophoneHardware {
    func isAuthorized() -> Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    func device(selectedID: String?) -> MicrophoneDevices.Device? {
        let devices = MicrophoneDevices.list()
        if let selectedID { return devices.first { $0.input.id == selectedID } }
        return devices.first { $0.input.isSystemDefault }
    }

    func open(_ device: MicrophoneDevices.Device,
              events: @escaping @Sendable (MicrophoneCaptureEvent) -> Void) throws -> any MicrophoneCapturing {
        try SystemMicrophoneCapture(device: device, events: events)
    }
}

final class SystemMicrophoneCapture: MicrophoneCapturing {
    let format: AVAudioFormat
    let queue: MicrophonePCMQueue
    private let engine: AVAudioEngine
    private let input: AVAudioInputNode
    private let signal: any DispatchSourceUserDataAdd
    private let notifications: DispatchQueue
    private var observer: (any NSObjectProtocol)?
    private var listener: AudioObjectPropertyListenerBlock?
    private var selectors: [AudioObjectPropertySelector] = []
    private var isClosed = false

    init(device: MicrophoneDevices.Device, events: @escaping @Sendable (MicrophoneCaptureEvent) -> Void) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let unit = input.auAudioUnit
        do {
            if unit.deviceID != device.objectID { try unit.setDeviceID(device.objectID) }
        } catch {
            throw AudioSourceError.deviceUnavailable(.deviceOpenFailed)
        }

        let hardware = input.inputFormat(forBus: 0)
        let format = input.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0, format.sampleRate > 0, format.channelCount > 0,
              let queue = MicrophonePCMQueue(format: format) else {
            throw AudioSourceError.deviceUnavailable(.formatUnsupported)
        }

        let notifications = DispatchQueue.global(qos: .userInitiated)
        let signal = DispatchSource.makeUserDataAddSource(queue: notifications)
        signal.setEventHandler { events(.audio) }
        signal.activate()
        self.engine = engine
        self.input = input
        self.format = format
        self.queue = queue
        self.signal = signal
        self.notifications = notifications

        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                          object: engine, queue: nil) { _ in
            events(.engineConfigurationChanged)
        }
        let listener: AudioObjectPropertyListenerBlock = { _, _ in events(.devicesChanged) }
        self.listener = listener
        for selector in [MicrophoneDevices.listSelector, MicrophoneDevices.defaultSelector] {
            var address = MicrophoneDevices.address(selector)
            if AudioObjectAddPropertyListenerBlock(MicrophoneDevices.system, &address, notifications, listener) == noErr {
                selectors.append(selector)
            }
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: nil,
                         block: MicrophoneAudioSource.makeTap(queue: queue, signal: signal))

        do {
            engine.prepare()
            try engine.start()
        } catch {
            close()
            throw AudioSourceError.deviceUnavailable(.deviceOpenFailed)
        }
    }

    var isHealthy: Bool {
        guard !isClosed, engine.isRunning else { return false }
        let current = input.outputFormat(forBus: 0)
        return current.sampleRate == format.sampleRate && current.channelCount == format.channelCount
    }

    deinit { close() }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let listener {
            for selector in selectors {
                var address = MicrophoneDevices.address(selector)
                AudioObjectRemovePropertyListenerBlock(MicrophoneDevices.system, &address, notifications, listener)
            }
        }
        engine.stop()
        input.removeTap(onBus: 0)
        signal.cancel()
    }
}
