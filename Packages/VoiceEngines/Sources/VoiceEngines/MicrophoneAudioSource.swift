import AVFoundation
import Darwin
import Foundation
import OSLog
import VoiceCore

/// 在专用串行队列管理麦克风。权限提示由 App 发起。
///
/// 录音不因为系统音频配置的变动而作废：
/// - 引擎报"配置变化"或设备列表变了：要用的设备还在、采集还在跑，就接着录；采集停了或该换设备了，就重新接入接着录。
/// - 只有要用的设备真的没了，或者重新接入不成功，才以 `AudioSourceError.interrupted` 结束；此前送出的音频都有效。
/// - 送给会话的音频不设缓冲上限：模型加载、识别期间消费方来不及取，也不丢。
/// - 收尾等不到完整尾音时，用已收到的部分正常结束。
public actor MicrophoneAudioSource: AudioSource {
    /// 各种等待的时长。测试里换成很短的值。
    struct Timing: Sendable {
        /// 按结束后至少等这么久来收齐尾音；采集的缓冲周期更长时按周期放宽。
        var tailDrainMinimum = Duration.milliseconds(500)
        /// 这么久一块音频都没来，就当采集停了。
        var stallTimeout = Duration.seconds(2)
        var stallCheckInterval = Duration.milliseconds(500)
        /// 这段时间内最多重新接入几次，防止来回重建。
        var restartWindow = Duration.seconds(10)
        var maxRestartsInWindow = 3
    }

    private static let log = Logger(subsystem: "com.cyano.voicetyping", category: "microphone")
    private static let chunkSize = SpeechAudio.sampleRate / 10

    private let executor = DispatchSerialQueue(label: "com.cyano.voicetyping.microphone", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { executor.asUnownedSerialExecutor() }

    private let hardware: any MicrophoneHardware
    private let timing: Timing
    private var selectedID: String?
    private var session: Session?
    private var recording: Recording?
    private var meter: (id: UUID, writer: AsyncStream<Float>.Continuation, converter: MicrophonePCMConverter)?
    private var restarts: [ContinuousClock.Instant] = []
    /// 已经因为"没有声音"重新接入过一次；有声音进来就清掉。
    private var restartedForSilence = false

    public init(inputDeviceID: String? = nil) {
        self.init(inputDeviceID: inputDeviceID, hardware: SystemMicrophoneHardware())
    }

    init(inputDeviceID: String? = nil, hardware: any MicrophoneHardware, timing: Timing = Timing()) {
        selectedID = inputDeviceID
        self.hardware = hardware
        self.timing = timing
    }

    /// 只查询设备信息，不采集音频。
    public static func inputDevices() async -> [MicrophoneInputDevice] {
        await Task.detached(priority: .utility) { MicrophoneDevices.list().map(\.input) }.value
    }

    public func setInputDeviceID(_ id: String?) {
        guard id != selectedID else { return }
        selectedID = id
        closeSession(error: recording != nil ? .interrupted(.deviceSwitched) : nil)
        stopMeter()
    }

    public func start() async throws -> AsyncThrowingStream<AudioChunk, Error> {
        guard recording == nil else { throw AudioSourceError.deviceUnavailable(.busy) }
        let startTime = mach_absolute_time()
        let session = try openSession()
        guard let pcm = MicrophoneRecordingPCM(format: session.capture.format, start: startTime) else {
            if meter == nil { closeSession() }
            throw AudioSourceError.deviceUnavailable(.formatUnsupported)
        }
        restarts = []
        restartedForSilence = false
        session.lastAudio = .now

        let id = UUID()
        // 不设上限：消费方在模型加载、识别期间可能好几秒不来取，录音要一直留着。
        let (stream, writer) = AsyncThrowingStream<AudioChunk, Error>.makeStream(bufferingPolicy: .unbounded)
        writer.onTermination = { [weak self] _ in
            Task { await self?.abandonRecording(id: id) }
        }
        recording = Recording(id: id, writer: writer, pcm: pcm)
        return stream
    }

    public func stop() async {
        guard let recording, let session else { return }
        if recording.pcm.end == nil {
            recording.pcm.stop(at: mach_absolute_time())
            let id = recording.id
            let timeout = max(timing.tailDrainMinimum, .seconds(session.longestBuffer * 2 + 0.2))
            recording.timeout = Task { [weak self] in
                do { try await Task.sleep(for: timeout) } catch { return }
                await self?.tailDrainTimedOut(id: id)
            }
        }
        await withCheckedContinuation { completion in
            recording.completions.append(completion)
            consume(session: session.id)
        }
    }

    /// 仅在设置页显式请求时开始监测。消费任务取消时停止，只输出电平。
    public func inputLevels() throws -> AsyncStream<Float> {
        let session = try openSession()
        guard let converter = MicrophonePCMConverter(inputFormat: session.capture.format) else {
            if recording == nil, meter == nil { closeSession() }
            throw AudioSourceError.deviceUnavailable(.formatUnsupported)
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

    /// 把采集队列里已有的音频立刻处理掉。平时由采集事件触发，测试里用它等处理完成。
    func processPendingAudio() {
        if let session { consume(session: session.id) }
    }

    // MARK: 打开、重新接入

    private func openSession() throws -> Session {
        guard hardware.isAuthorized() else { throw AudioSourceError.permissionDenied }
        if let session { return session }
        guard let device = hardware.device(selectedID: selectedID) else {
            throw AudioSourceError.deviceUnavailable(.deviceNotFound)
        }
        return try open(device)
    }

    private func open(_ device: MicrophoneDevices.Device) throws -> Session {
        let id = UUID()
        let capture = try hardware.open(device) { [weak self] event in
            Task { await self?.handle(event, session: id) }
        }
        let session = Session(id: id, device: device, capture: capture)
        let interval = timing.stallCheckInterval
        session.watchdog = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: interval) } catch { return }
                await self?.checkForSilence(session: id)
            }
        }
        self.session = session
        let format = capture.format
        Self.log.notice("开始采集：采样率=\(Int(format.sampleRate)) 声道=\(format.channelCount) 设备=\(self.selectedID == nil ? "系统默认" : "指定", privacy: .public)")
        return session
    }

    private func handle(_ event: MicrophoneCaptureEvent, session id: UUID) {
        switch event {
        case .audio: consume(session: id)
        case .engineConfigurationChanged, .devicesChanged: captureChanged(event, session: id)
        }
    }

    /// 系统说音频配置或设备列表变了。这类通知很常见，先看采集是不是真的受了影响。
    private func captureChanged(_ event: MicrophoneCaptureEvent, session id: UUID) {
        guard let session, session.id == id else { return }
        guard let device = hardware.device(selectedID: selectedID) else {
            Self.log.error("要用的输入设备不在了，结束采集")
            closeSession(error: .interrupted(.deviceDisconnected))
            stopMeter()
            return
        }
        if device.objectID == session.device.objectID, session.capture.isHealthy {
            if event == .engineConfigurationChanged { Self.log.notice("音频配置变化，采集未受影响，继续") }
            return
        }
        Self.log.notice("音频配置或输入设备变化，重新接入")
        restartCapture(on: device, failure: .captureRestartFailed)
    }

    /// 长时间一块音频都没来：先重新接入一次，还是没有才报错。
    private func checkForSilence(session id: UUID) {
        guard let session, session.id == id, recording != nil || meter != nil else { return }
        consume(session: id)
        guard let session = self.session, session.id == id else { return }
        // 已经按了结束的，交给收尾超时处理。
        if let recording, recording.pcm.end != nil { return }
        guard ContinuousClock.now - session.lastAudio > timing.stallTimeout else { return }
        guard let device = hardware.device(selectedID: selectedID) else {
            Self.log.error("要用的输入设备不在了，结束采集")
            closeSession(error: .interrupted(.deviceDisconnected))
            stopMeter()
            return
        }
        guard !restartedForSilence else {
            Self.log.error("重新接入后输入设备仍然没有声音，结束采集")
            closeSession(error: .interrupted(.noAudio))
            stopMeter()
            return
        }
        restartedForSilence = true
        Self.log.notice("输入设备没有送来声音，重新接入")
        restartCapture(on: device, failure: .noAudio)
    }

    /// 关掉旧的采集、打开新的，录音和电平监测接着用。已经录到的不受影响。
    private func restartCapture(on device: MicrophoneDevices.Device, failure reason: AudioFailureReason) {
        guard let old = session else { return }
        let now = ContinuousClock.now
        restarts.removeAll { now - $0 > timing.restartWindow }
        guard restarts.count < timing.maxRestartsInWindow else {
            Self.log.error("短时间内多次重新接入仍不稳定，结束采集")
            closeSession(error: .interrupted(reason))
            stopMeter()
            return
        }
        restarts.append(now)

        // 旧采集里已经采到的先取完，再换新的。
        session = nil
        old.close()
        do {
            try drain(old)
            if let recording {
                let reachedEnd = recording.pcm.reachedEnd
                emit(try recording.pcm.flush(), for: recording, flush: reachedEnd)
                if reachedEnd { finishRecording() }
            }
        } catch {
            Self.log.error("重新接入前处理已采到的音频失败")
            endEverything(error: .interrupted(.processingFailed))
            return
        }
        guard recording != nil || meter != nil else { return }

        do {
            let next = try open(device)
            if let recording {
                guard let pcm = recording.pcm.rebuilt(for: next.capture.format) else {
                    throw AudioSourceError.deviceUnavailable(.formatUnsupported)
                }
                recording.pcm = pcm
            }
            if let current = meter {
                guard let converter = MicrophonePCMConverter(inputFormat: next.capture.format) else {
                    throw AudioSourceError.deviceUnavailable(.formatUnsupported)
                }
                meter = (current.id, current.writer, converter)
            }
            Self.log.notice("已重新接入输入设备")
        } catch {
            Self.log.error("重新接入输入设备失败")
            endEverything(error: .interrupted(reason))
        }
    }

    // MARK: 取音频

    private func consume(session id: UUID) {
        guard let session, session.id == id else { return }
        do {
            try drain(session)
            if let recording, recording.pcm.reachedEnd {
                emit(try recording.pcm.flush(), for: recording, flush: true)
                finishRecording()
            }
        } catch {
            Self.log.error("处理采到的音频失败，结束采集")
            endEverything(error: .interrupted(.processingFailed))
        }
    }

    private func drain(_ session: Session) throws {
        var received = false
        try session.capture.queue.drain { input, time in
            received = true
            session.longestBuffer = max(session.longestBuffer, Double(input.frameLength) / input.format.sampleRate)
            if let meter {
                // 录音接下来可能在原槽位裁切，电平先读完整的输入块。
                let samples = try meter.converter.convert(input)
                if !samples.isEmpty { meter.writer.yield(AudioChunk(samples: samples).level) }
            }
            if let recording {
                emit(try recording.pcm.convert(input, at: time), for: recording)
            }
        }
        if received {
            session.lastAudio = .now
            restartedForSilence = false
        }
        // 采集队列满过：丢的是来不及取走的那一小段，录音接着用，不整段作废。
        if session.capture.queue.overflow.exchange(false, ordering: .acquiringAndReleasing), !session.overflowLogged {
            session.overflowLogged = true
            Self.log.error("采集队列满过一次，丢了一小段声音")
        }
    }

    private func emit(_ samples: [Float], for recording: Recording, flush: Bool = false) {
        recording.pendingSamples.append(contentsOf: samples)
        var offset = 0
        while recording.pendingSamples.count - offset >= Self.chunkSize || (flush && offset < recording.pendingSamples.count) {
            let end = min(offset + Self.chunkSize, recording.pendingSamples.count)
            recording.writer.yield(AudioChunk(samples: Array(recording.pendingSamples[offset..<end])))
            recording.emittedSamples += end - offset
            offset = end
        }
        if offset > 0 { recording.pendingSamples.removeFirst(offset) }
    }

    /// 等不到盖过结束时刻的那一块：用已收到的部分正常结束，不把整次录音作废。
    private func tailDrainTimedOut(id: UUID) {
        guard let session, recording?.id == id else { return }
        consume(session: session.id)
        guard let recording, recording.id == id else { return }
        Self.log.notice("收尾超时，用已收到的部分继续")
        emit((try? recording.pcm.flush()) ?? [], for: recording, flush: true)
        finishRecording()
    }

    // MARK: 结束

    private func abandonRecording(id: UUID) {
        guard recording?.id == id else { return }
        finishRecording()
    }

    private func finishRecording(error: AudioSourceError? = nil) {
        guard let recording else { return }
        self.recording = nil
        recording.timeout?.cancel()
        if meter == nil { closeSession(drainBuffers: false) }
        let seconds = String(format: "%.1f", SpeechAudio.duration(ofSampleCount: recording.emittedSamples))
        if let error {
            Self.log.error("录音中断：原因=\(error.reason.rawValue, privacy: .public)，已送出 \(seconds, privacy: .public) 秒")
        } else {
            Self.log.notice("录音结束：送出 \(seconds, privacy: .public) 秒")
        }
        recording.writer.finish(throwing: error)
        recording.completions.forEach { $0.resume() }
    }

    private func stopMeter(id: UUID? = nil) {
        guard let meter, id == nil || meter.id == id else { return }
        self.meter = nil
        meter.writer.finish()
        if recording == nil { closeSession(drainBuffers: false) }
    }

    /// 关掉采集并结束录音。`drainBuffers` 为真时先把已采到的取完。
    private func closeSession(error: AudioSourceError? = nil, drainBuffers: Bool = true) {
        guard let session else {
            finishRecording(error: error)
            return
        }
        self.session = nil
        session.close()

        var failure = error
        if drainBuffers, let recording {
            do {
                try drain(session)
                emit(try recording.pcm.flush(), for: recording, flush: true)
            } catch {
                failure = failure ?? .interrupted(.processingFailed)
            }
        }
        finishRecording(error: failure)
    }

    /// 采集已经不可用：把攒着的不足一块的音频送出去，结束录音和电平监测。
    private func endEverything(error: AudioSourceError) {
        if let session {
            self.session = nil
            session.close()
        }
        if let recording { emit([], for: recording, flush: true) }
        finishRecording(error: error)
        stopMeter()
    }

    // 系统的音频线程只借出 PCM，回调不继承采集 actor 的隔离。
    nonisolated static func makeTap(queue: MicrophonePCMQueue, signal: any DispatchSourceUserDataAdd)
        -> @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void {
        { buffer, time in
            queue.append(buffer, hostTime: time.isHostTimeValid ? time.hostTime : nil)
            signal.add(data: 1)
        }
    }

    private final class Recording {
        let id: UUID
        let writer: AsyncThrowingStream<AudioChunk, Error>.Continuation
        var pcm: MicrophoneRecordingPCM
        var pendingSamples: [Float] = []
        var emittedSamples = 0
        var timeout: Task<Void, Never>?
        var completions: [CheckedContinuation<Void, Never>] = []

        init(id: UUID, writer: AsyncThrowingStream<AudioChunk, Error>.Continuation, pcm: MicrophoneRecordingPCM) {
            self.id = id
            self.writer = writer
            self.pcm = pcm
        }
    }

    private final class Session {
        let id: UUID
        let device: MicrophoneDevices.Device
        let capture: any MicrophoneCapturing
        var watchdog: Task<Void, Never>?
        var lastAudio = ContinuousClock.now
        /// 见过的最长一块音频（秒），用来定收尾要等多久。
        var longestBuffer = 0.0
        var overflowLogged = false

        init(id: UUID, device: MicrophoneDevices.Device, capture: any MicrophoneCapturing) {
            self.id = id
            self.device = device
            self.capture = capture
        }

        deinit { close() }

        func close() {
            watchdog?.cancel()
            watchdog = nil
            capture.close()
        }
    }
}
