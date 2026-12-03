import AVFoundation
import CoreAudio
import Darwin
import Foundation
import VoiceCore

/// 在专用串行队列管理麦克风。权限提示由 App 发起。
public actor MicrophoneAudioSource: AudioSource {
    private let executor = DispatchSerialQueue(label: "com.cyano.voicetyping.microphone", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { executor.asUnownedSerialExecutor() }

    private var selectedID: String?
    private var capture: Capture?
    private var recording: Recording?
    private var meter: (id: UUID, writer: AsyncStream<Float>.Continuation, converter: MicrophonePCMConverter)?
    private static let chunkSize = SpeechAudio.sampleRate / 10
    private static let tailDrainTimeout = Duration.milliseconds(500)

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
        let startTime = mach_absolute_time()
        let session = try openCapture()
        guard let pcm = MicrophoneRecordingPCM(format: session.format, start: startTime) else {
            if meter == nil { closeCapture() }
            throw AudioSourceError.deviceUnavailable("无法转换输入音频格式")
        }

        let id = UUID()
        let (stream, writer) = AsyncThrowingStream<AudioChunk, Error>.makeStream(bufferingPolicy: .bufferingOldest(64))
        writer.onTermination = { [weak self] _ in
            Task { await self?.abandonRecording(id: id) }
        }
        recording = Recording(id: id, writer: writer, pcm: pcm)
        return stream
    }

    public func stop() async {
        guard let recording, let capture else { return }
        if recording.pcm.end == nil {
            recording.pcm.stop(at: mach_absolute_time())
            let id = recording.id
            recording.timeout = Task { [weak self] in
                do { try await Task.sleep(for: Self.tailDrainTimeout) } catch { return }
                await self?.tailDrainTimedOut(id: id)
            }
        }
        await withCheckedContinuation { completion in
            recording.completions.append(completion)
            consume(id: capture.id)
        }
    }

    /// 仅在设置页显式请求时开始监测。消费任务取消时停止，只输出电平。
    public func inputLevels() throws -> AsyncStream<Float> {
        let capture = try openCapture()
        guard let converter = MicrophonePCMConverter(inputFormat: capture.format) else {
            if recording == nil, meter == nil { closeCapture() }
            throw AudioSourceError.deviceUnavailable("无法监测输入音频格式")
        }
        let id = UUID()
        let (stream, writer) = AsyncStream<Float>.makeStream(bufferingPolicy: .bufferingNewest(1))
        writer.onTermination = { [weak self] _ in
            Task { await self?.stopMeter(id: id) }
        }
        let previous = meter
        meter = (id, writer, converter)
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
              let queue = MicrophonePCMQueue(format: format) else {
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
                              format: format, signal: signal, notifications: notifications)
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
        { buffer, time in
            queue.append(buffer, hostTime: time.isHostTimeValid ? time.hostTime : nil)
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
            if let recording, recording.pcm.reachedEnd {
                try emit(recording.pcm.flush(), for: recording, flush: true)
                finishRecording()
            }
        } catch {
            closeCapture(error: .interrupted("音频采集未能连续完成"), drainBuffers: false)
            stopMeter()
        }
    }

    private func drain(_ capture: Capture) throws {
        try capture.queue.drain { input, time in
            if let meter {
                // 录音接下来可能在原槽位裁切，电平先读完整的输入块。
                let samples = try meter.converter.convert(input)
                if !samples.isEmpty { meter.writer.yield(AudioChunk(samples: samples).level) }
            }
            if let recording {
                try emit(recording.pcm.convert(input, at: time), for: recording)
            }
        }
        if capture.queue.overflow.load(ordering: .acquiring) {
            throw AudioSourceError.interrupted("音频采集缓冲已满")
        }
    }

    private func emit(_ samples: [Float], for recording: Recording, flush: Bool = false) throws {
        recording.pendingSamples.append(contentsOf: samples)
        var offset = 0
        while recording.pendingSamples.count - offset >= Self.chunkSize || (flush && offset < recording.pendingSamples.count) {
            let end = min(offset + Self.chunkSize, recording.pendingSamples.count)
            let chunk = AudioChunk(samples: Array(recording.pendingSamples[offset..<end]))
            if case .dropped = recording.writer.yield(chunk) {
                throw AudioSourceError.interrupted("音频会话处理缓冲已满")
            }
            offset = end
        }
        if offset > 0 { recording.pendingSamples.removeFirst(offset) }
    }

    private func tailDrainTimedOut(id: UUID) {
        guard let capture, recording?.id == id else { return }
        consume(id: capture.id)
        guard recording?.id == id else { return }
        closeCapture(error: .interrupted("未能收到完整尾音"))
        stopMeter()
    }

    private func abandonRecording(id: UUID) {
        guard recording?.id == id else { return }
        finishRecording()
    }

    private func finishRecording(error: AudioSourceError? = nil) {
        guard let recording else { return }
        self.recording = nil
        recording.timeout?.cancel()
        if meter == nil { closeCapture(drainBuffers: false) }
        recording.writer.finish(throwing: error)
        recording.completions.forEach { $0.resume() }
    }

    private func stopMeter(id: UUID? = nil) {
        guard let meter, id == nil || meter.id == id else { return }
        self.meter = nil
        meter.writer.finish()
        if recording == nil { closeCapture(drainBuffers: false) }
    }

    private func closeCapture(error: AudioSourceError? = nil, drainBuffers: Bool = true) {
        guard let capture else { return }
        self.capture = nil
        capture.close()

        var failure = error
        if drainBuffers, let recording {
            do {
                try drain(capture)
                try emit(recording.pcm.flush(), for: recording, flush: true)
            } catch {
                failure = failure ?? .interrupted("无法完成音频转换")
            }
        }
        finishRecording(error: failure)
    }

    private final class Recording {
        let id: UUID
        let writer: AsyncThrowingStream<AudioChunk, Error>.Continuation
        var pcm: MicrophoneRecordingPCM
        var pendingSamples: [Float] = []
        var timeout: Task<Void, Never>?
        var completions: [CheckedContinuation<Void, Never>] = []

        init(id: UUID, writer: AsyncThrowingStream<AudioChunk, Error>.Continuation, pcm: MicrophoneRecordingPCM) {
            self.id = id
            self.writer = writer
            self.pcm = pcm
        }
    }

    private final class Capture {
        let id: UUID
        let device: MicrophoneDevices.Device
        let engine: AVAudioEngine
        let input: AVAudioInputNode
        let queue: MicrophonePCMQueue
        let format: AVAudioFormat
        let signal: any DispatchSourceUserDataAdd
        let notifications: DispatchQueue
        private var isClosed = false
        var observer: (any NSObjectProtocol)?
        var listener: AudioObjectPropertyListenerBlock?
        var selectors: [AudioObjectPropertySelector] = []

        init(id: UUID, device: MicrophoneDevices.Device, engine: AVAudioEngine, input: AVAudioInputNode,
             queue: MicrophonePCMQueue, format: AVAudioFormat, signal: any DispatchSourceUserDataAdd,
             notifications: DispatchQueue) {
            self.id = id
            self.device = device
            self.engine = engine
            self.input = input
            self.queue = queue
            self.format = format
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
