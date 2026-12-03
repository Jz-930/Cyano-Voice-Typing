import AVFoundation
import CoreAudio
import Foundation
import VoiceCore

/// 在专用串行队列管理麦克风。权限提示由 App 发起。
public actor MicrophoneAudioSource: AudioSource {
    private let executor = DispatchSerialQueue(label: "com.cyano.voicetyping.microphone", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { executor.asUnownedSerialExecutor() }

    private var selectedID: String?
    private var capture: Capture?
    private var recording: (id: UUID, writer: AsyncThrowingStream<AudioChunk, Error>.Continuation)?
    private var meter: (id: UUID, writer: AsyncStream<Float>.Continuation)?
    private var pendingSamples: [Float] = []
    private static let chunkSize = SpeechAudio.sampleRate / 10

    public init(inputDeviceID: String? = nil) { selectedID = inputDeviceID }

    /// 只查询设备信息，不采集音频。
    public static func inputDevices() async -> [MicrophoneInputDevice] {
        await Task.detached(priority: .utility) { MicrophoneDevices.list().map(\.input) }.value
    }

    public func setInputDeviceID(_ id: String?) {
        guard id != selectedID else { return }
        selectedID = id
        let wasRecording = recording != nil
        closeCapture(error: wasRecording ? .interrupted("输入设备已切换") : nil)
        stopMeter()
    }

    public func start() async throws -> AsyncThrowingStream<AudioChunk, Error> {
        guard recording == nil else { throw AudioSourceError.deviceUnavailable("已有录音进行中") }
        let wasMonitoring = capture != nil
        let session = try openCapture()
        if wasMonitoring {
            // 先消化设置页缓冲，避免上一刻的音频进新会话。
            do {
                try drain(session)
                pendingSamples.removeAll()
                session.converter.reset()
            } catch {
                closeCapture(drainBuffers: false)
                stopMeter()
                throw AudioSourceError.deviceUnavailable("无法开始新的音频会话")
            }
        }

        let id = UUID()
        let (stream, writer) = AsyncThrowingStream<AudioChunk, Error>.makeStream(bufferingPolicy: .bufferingOldest(64))
        writer.onTermination = { [weak self] _ in
            Task { await self?.stopRecording(id: id) }
        }
        recording = (id, writer)
        return stream
    }

    public func stop() async {
        guard let recording else { return }
        stopRecording(id: recording.id)
    }

    /// 仅在设置页显式请求时开始监测。消费任务取消时停止，只输出电平。
    public func inputLevels() throws -> AsyncStream<Float> {
        _ = try openCapture()
        let id = UUID()
        let (stream, writer) = AsyncStream<Float>.makeStream(bufferingPolicy: .bufferingNewest(1))
        writer.onTermination = { [weak self] _ in
            Task { await self?.stopMeter(id: id) }
        }
        let previous = meter
        meter = (id, writer)
        previous?.writer.finish()
        return stream
    }

    private func openCapture() throws -> Capture {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw AudioSourceError.permissionDenied
        }
        if let capture { return capture }

        guard let device = currentDevice() else { throw AudioSourceError.deviceUnavailable("找不到所选输入设备") }

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let unit = input.auAudioUnit
        do {
            if unit.deviceID != device.objectID { try unit.setDeviceID(device.objectID) }
        } catch {
            throw AudioSourceError.deviceUnavailable("无法打开所选输入设备")
        }

        let hardware = input.inputFormat(forBus: 0)
        let format = input.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0, format.sampleRate > 0, format.channelCount > 0,
              let queue = MicrophonePCMQueue(format: format),
              let converter = MicrophonePCMConverter(inputFormat: format) else {
            throw AudioSourceError.deviceUnavailable("无可用的输入音频格式")
        }

        let id = UUID()
        let notifications = DispatchQueue.global(qos: .userInitiated)
        let signal = DispatchSource.makeUserDataAddSource(queue: notifications)
        signal.setEventHandler { @Sendable [weak self] in
            Task { await self?.consume(id: id) }
        }
        signal.activate()
        let session = Capture(id: id, device: device, engine: engine, input: input, queue: queue,
                              converter: converter, signal: signal, notifications: notifications)
        capture = session

        session.observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                  object: engine, queue: nil) { @Sendable [weak self] _ in
            Task { await self?.deviceChanged(id: id, engineChanged: true) }
        }
        let listener: AudioObjectPropertyListenerBlock = { @Sendable [weak self] _, _ in
            Task { await self?.deviceChanged(id: id, engineChanged: false) }
        }
        session.listener = listener
        for selector in [MicrophoneDevices.listSelector, MicrophoneDevices.defaultSelector] {
            var address = MicrophoneDevices.address(selector)
            if AudioObjectAddPropertyListenerBlock(MicrophoneDevices.system, &address, notifications, listener) == noErr {
                session.selectors.append(selector)
            }
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: nil,
                         block: Self.makeTap(queue: queue, signal: signal))

        do {
            engine.prepare()
            try engine.start()
            return session
        } catch {
            closeCapture(drainBuffers: false)
            throw AudioSourceError.deviceUnavailable("无法启动输入设备")
        }
    }

    // 系统的音频线程只借出 PCM，回调不继承采集 actor 的隔离。
    nonisolated static func makeTap(queue: MicrophonePCMQueue, signal: any DispatchSourceUserDataAdd)
        -> @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void {
        { buffer, _ in
            queue.append(buffer)
            signal.add(data: 1)
        }
    }

    private func currentDevice() -> MicrophoneDevices.Device? {
        let devices = MicrophoneDevices.list()
        if let selectedID { return devices.first { $0.input.id == selectedID } }
        return devices.first { $0.input.isSystemDefault }
    }

    private func deviceChanged(id: UUID, engineChanged: Bool) {
        guard let capture, capture.id == id else { return }
        guard engineChanged || currentDevice()?.objectID != capture.device.objectID else { return }
        closeCapture(error: .interrupted("输入设备已断开或改变"))
        stopMeter()
    }

    private func consume(id: UUID) {
        guard let capture, capture.id == id else { return }
        do {
            try drain(capture)
        } catch {
            closeCapture(error: .interrupted("音频采集未能连续完成"), drainBuffers: false)
            stopMeter()
        }
    }

    private func drain(_ capture: Capture) throws {
        try capture.queue.drain { input in
            try emit(capture.converter.convert(input))
        }
        if capture.queue.overflow.load(ordering: .acquiring) {
            throw AudioSourceError.interrupted("音频采集缓冲已满")
        }
    }

    private func emit(_ samples: [Float], flush: Bool = false) throws {
        pendingSamples.append(contentsOf: samples)
        var offset = 0
        while pendingSamples.count - offset >= Self.chunkSize || (flush && offset < pendingSamples.count) {
            let end = min(offset + Self.chunkSize, pendingSamples.count)
            let chunk = AudioChunk(samples: Array(pendingSamples[offset..<end]))
            if let meter { meter.writer.yield(chunk.level) }
            if let recording, case .dropped = recording.writer.yield(chunk) {
                throw AudioSourceError.interrupted("音频会话处理缓冲已满")
            }
            offset = end
        }
        if offset > 0 { pendingSamples.removeFirst(offset) }
    }

    private func stopRecording(id: UUID) {
        guard recording?.id == id else { return }
        guard let capture, meter != nil else {
            closeCapture()
            return
        }
        do {
            try drain(capture)
            try emit(capture.converter.convert(nil), flush: true)
            recording?.writer.finish()
            recording = nil
            capture.converter.reset()
        } catch {
            closeCapture(error: .interrupted("音频采集未能连续完成"), drainBuffers: false)
            stopMeter()
        }
    }

    private func stopMeter(id: UUID? = nil) {
        guard let meter, id == nil || meter.id == id else { return }
        self.meter = nil
        meter.writer.finish()
        if recording == nil { closeCapture() }
    }

    private func closeCapture(error: AudioSourceError? = nil, drainBuffers: Bool = true) {
        guard let capture else { return }
        self.capture = nil
        capture.close()

        var failure = error
        if drainBuffers {
            do {
                try drain(capture)
                try emit(capture.converter.convert(nil), flush: true)
            } catch {
                failure = failure ?? .interrupted("无法完成音频转换")
            }
        }
        let previous = recording
        recording = nil
        pendingSamples.removeAll()
        previous?.writer.finish(throwing: failure)
    }

    private final class Capture {
        let id: UUID
        let device: MicrophoneDevices.Device
        let engine: AVAudioEngine
        let input: AVAudioInputNode
        let queue: MicrophonePCMQueue
        let converter: MicrophonePCMConverter
        let signal: any DispatchSourceUserDataAdd
        let notifications: DispatchQueue
        private var isClosed = false
        var observer: (any NSObjectProtocol)?
        var listener: AudioObjectPropertyListenerBlock?
        var selectors: [AudioObjectPropertySelector] = []

        init(id: UUID, device: MicrophoneDevices.Device, engine: AVAudioEngine, input: AVAudioInputNode,
             queue: MicrophonePCMQueue, converter: MicrophonePCMConverter, signal: any DispatchSourceUserDataAdd,
             notifications: DispatchQueue) {
            self.id = id
            self.device = device
            self.engine = engine
            self.input = input
            self.queue = queue
            self.converter = converter
            self.signal = signal
            self.notifications = notifications
        }

        deinit { close() }

        func close() {
            guard !isClosed else { return }
            isClosed = true
            if let observer { NotificationCenter.default.removeObserver(observer) }
            if let listener {
                for selector in selectors {
                    var address = MicrophoneDevices.address(selector)
                    AudioObjectRemovePropertyListenerBlock(MicrophoneDevices.system, &address,
                                                           notifications, listener)
                }
            }
            engine.stop()
            input.removeTap(onBus: 0)
            signal.cancel()
        }
    }
}
