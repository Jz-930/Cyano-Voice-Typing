import AVFoundation
import CoreAudio
import Darwin
import Foundation
import Testing
import VoiceCore
@testable import VoiceEngines

/// 假的输入采集：采集队列是真的，音频和系统通知由测试手动送。不碰真实麦克风。
final class FakeMicrophoneCapture: MicrophoneCapturing, @unchecked Sendable {
    let format: AVAudioFormat
    let queue: MicrophonePCMQueue
    let deviceID: AudioObjectID
    private let events: @Sendable (MicrophoneCaptureEvent) -> Void
    private let lock = NSLock()
    private var healthy = true
    private var closed = false

    init(deviceID: AudioObjectID, events: @escaping @Sendable (MicrophoneCaptureEvent) -> Void) {
        format = AVAudioFormat(standardFormatWithSampleRate: Double(SpeechAudio.sampleRate), channels: 1)!
        queue = MicrophonePCMQueue(format: format)!
        self.deviceID = deviceID
        self.events = events
    }

    var isHealthy: Bool { lock.withLock { healthy && !closed } }
    var isClosed: Bool { lock.withLock { closed } }
    func setHealthy(_ value: Bool) { lock.withLock { healthy = value } }
    func close() { lock.withLock { closed = true } }

    /// 送一块恒定音量的合成音频，采集时间取现在。
    func push(seconds: Double, value: Float = 0.1) {
        let frames = AVAudioFrameCount(seconds * format.sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for frame in 0..<Int(frames) { buffer.floatChannelData![0][frame] = value }
        queue.append(buffer, hostTime: mach_absolute_time())
        events(.audio)
    }

    func fire(_ event: MicrophoneCaptureEvent) { events(event) }
}

final class FakeMicrophoneHardware: MicrophoneHardware, @unchecked Sendable {
    private let lock = NSLock()
    private var authorized = true
    private var current: MicrophoneDevices.Device? = FakeMicrophoneHardware.device(1)
    private var failOpen = false
    private var opened: [FakeMicrophoneCapture] = []

    static func device(_ objectID: AudioObjectID) -> MicrophoneDevices.Device {
        .init(objectID: objectID,
              input: MicrophoneInputDevice(id: "fake-\(objectID)", name: "合成输入", isSystemDefault: true))
    }

    var captures: [FakeMicrophoneCapture] { lock.withLock { opened } }
    func setAuthorized(_ value: Bool) { lock.withLock { authorized = value } }
    func setDevice(_ device: MicrophoneDevices.Device?) { lock.withLock { current = device } }
    func setFailOpen(_ value: Bool) { lock.withLock { failOpen = value } }

    func isAuthorized() -> Bool { lock.withLock { authorized } }
    func device(selectedID: String?) -> MicrophoneDevices.Device? { lock.withLock { current } }

    func open(_ device: MicrophoneDevices.Device,
              events: @escaping @Sendable (MicrophoneCaptureEvent) -> Void) throws -> any MicrophoneCapturing {
        try lock.withLock {
            if failOpen { throw AudioSourceError.deviceUnavailable(.deviceOpenFailed) }
            let capture = FakeMicrophoneCapture(deviceID: device.objectID, events: events)
            opened.append(capture)
            return capture
        }
    }
}

struct MicrophoneAudioSourceTests {
    /// 测试用的节奏：收尾只等 60 毫秒；"没有声音"的检查默认等于关掉。
    static func timing(stallTimeout: Duration = .seconds(60)) -> MicrophoneAudioSource.Timing {
        .init(tailDrainMinimum: .milliseconds(60), stallTimeout: stallTimeout,
              stallCheckInterval: .milliseconds(20), restartWindow: .seconds(10), maxRestartsInWindow: 3)
    }

    static func makeSource(stallTimeout: Duration = .seconds(60)) -> (MicrophoneAudioSource, FakeMicrophoneHardware) {
        let hardware = FakeMicrophoneHardware()
        return (MicrophoneAudioSource(hardware: hardware, timing: timing(stallTimeout: stallTimeout)), hardware)
    }

    /// 把流读到结束：收到多少样本，以什么错误结束。
    static func collect(_ stream: AsyncThrowingStream<AudioChunk, Error>) async -> (samples: Int, error: AudioSourceError?) {
        var samples = 0
        do {
            for try await chunk in stream { samples += chunk.samples.count }
            return (samples, nil)
        } catch {
            return (samples, error as? AudioSourceError)
        }
    }

    static func waitUntil(_ description: String, timeout: Double = 5, _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(timeout)
        while ContinuousClock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("等待超时：\(description)")
    }

    static func samples(_ seconds: Double) -> Int { Int(seconds * Double(SpeechAudio.sampleRate)) }

    // MARK: 引擎配置变化

    @Test func 引擎报配置变化但采集正常时接着录() async throws {
        let (source, hardware) = Self.makeSource()
        let stream = try await source.start()
        let capture = try #require(hardware.captures.first)
        capture.push(seconds: 0.3)
        await source.processPendingAudio()

        // 引擎刚启动时就会来这么一下：设备还在、采集还在跑，不能当成断开。
        capture.fire(.engineConfigurationChanged)
        capture.fire(.devicesChanged)
        try await Task.sleep(for: .milliseconds(80))
        #expect(hardware.captures.count == 1)
        #expect(!capture.isClosed)

        capture.push(seconds: 0.3)
        await source.processPendingAudio()
        await source.stop()
        let result = await Self.collect(stream)
        #expect(result.error == nil)
        #expect(result.samples == Self.samples(0.6))
    }

    @Test func 配置变化后采集停了就重新接入并保留已录部分() async throws {
        let (source, hardware) = Self.makeSource()
        let stream = try await source.start()
        let first = try #require(hardware.captures.first)
        first.push(seconds: 0.3)
        await source.processPendingAudio()

        first.setHealthy(false)
        first.fire(.engineConfigurationChanged)
        await Self.waitUntil("重新接入") { hardware.captures.count == 2 }
        #expect(first.isClosed)
        let second = try #require(hardware.captures.last)
        second.push(seconds: 0.3)
        await source.processPendingAudio()
        await source.stop()

        let result = await Self.collect(stream)
        #expect(result.error == nil)
        #expect(result.samples == Self.samples(0.6))
    }

    @Test func 重新接入前旧采集里还没取走的音频不丢() async throws {
        let (source, hardware) = Self.makeSource()
        let stream = try await source.start()
        let first = try #require(hardware.captures.first)
        first.setHealthy(false)
        // 音频已在队列里，随后才轮到处理配置变化。
        first.queue.append(Self.buffer(seconds: 0.3, format: first.format), hostTime: mach_absolute_time())
        first.fire(.engineConfigurationChanged)
        await Self.waitUntil("重新接入") { hardware.captures.count == 2 }
        await source.stop()

        let result = await Self.collect(stream)
        #expect(result.error == nil)
        #expect(result.samples == Self.samples(0.3))
    }

    @Test func 系统默认输入换了就接到新设备接着录() async throws {
        let (source, hardware) = Self.makeSource()
        let stream = try await source.start()
        let first = try #require(hardware.captures.first)
        first.push(seconds: 0.2)
        await source.processPendingAudio()

        hardware.setDevice(FakeMicrophoneHardware.device(2))
        first.fire(.devicesChanged)
        await Self.waitUntil("接到新设备") { hardware.captures.count == 2 }
        let second = try #require(hardware.captures.last)
        #expect(second.deviceID == 2)
        second.push(seconds: 0.2)
        await source.processPendingAudio()
        await source.stop()

        let result = await Self.collect(stream)
        #expect(result.error == nil)
        #expect(result.samples == Self.samples(0.4))
    }

    @Test func 设备真的没了才算中断且已送出的音频保留() async throws {
        let (source, hardware) = Self.makeSource()
        let stream = try await source.start()
        let capture = try #require(hardware.captures.first)
        capture.push(seconds: 0.3)
        await source.processPendingAudio()

        hardware.setDevice(nil)
        capture.fire(.devicesChanged)
        let result = await Self.collect(stream)
        #expect(result.error == .interrupted(.deviceDisconnected))
        #expect(result.samples == Self.samples(0.3))
        #expect(capture.isClosed)
    }

    @Test func 重新接入失败时中断并保留已录部分() async throws {
        let (source, hardware) = Self.makeSource()
        let stream = try await source.start()
        let capture = try #require(hardware.captures.first)
        capture.push(seconds: 0.25)
        await source.processPendingAudio()

        capture.setHealthy(false)
        hardware.setFailOpen(true)
        capture.fire(.engineConfigurationChanged)
        let result = await Self.collect(stream)
        #expect(result.error == .interrupted(.captureRestartFailed))
        // 不足一块的零头也要送出去。
        #expect(result.samples == Self.samples(0.25))
    }

    @Test func 短时间内反复重新接入会停下来而不是无限重建() async throws {
        let (source, hardware) = Self.makeSource()
        let stream = try await source.start()
        for count in 1...3 {
            let capture = try #require(hardware.captures.last)
            capture.setHealthy(false)
            capture.fire(.engineConfigurationChanged)
            await Self.waitUntil("第 \(count) 次重新接入") { hardware.captures.count == count + 1 }
        }
        let last = try #require(hardware.captures.last)
        last.setHealthy(false)
        last.fire(.engineConfigurationChanged)
        let result = await Self.collect(stream)
        #expect(result.error == .interrupted(.captureRestartFailed))
        #expect(hardware.captures.count == 4)
    }

    // MARK: 缓冲

    @Test func 消费方长时间不取音频也不丢() async throws {
        let (source, hardware) = Self.makeSource()
        let stream = try await source.start()
        let capture = try #require(hardware.captures.first)
        // 30 秒、300 块，远超过去 64 块的上限；这期间没有人读流（相当于模型在加载）。
        for _ in 0..<60 {
            capture.push(seconds: 0.5)
            await source.processPendingAudio()
        }
        await source.stop()
        let result = await Self.collect(stream)
        #expect(result.error == nil)
        #expect(result.samples == Self.samples(30))
    }

    @Test func 采集队列满过只丢那一小段不作废录音() async throws {
        let (source, hardware) = Self.makeSource()
        let stream = try await source.start()
        let capture = try #require(hardware.captures.first)
        // 队列只有 16 格：一口气塞 20 块而不处理，后 4 块进不去。
        for _ in 0..<20 {
            capture.queue.append(Self.buffer(seconds: 0.1, format: capture.format), hostTime: mach_absolute_time())
        }
        await source.processPendingAudio()
        capture.push(seconds: 0.1)
        await source.processPendingAudio()
        await source.stop()
        let result = await Self.collect(stream)
        #expect(result.error == nil)
        #expect(result.samples == Self.samples(1.7))
    }

    // MARK: 收尾

    @Test func 收尾等不到尾音时用已收到的部分正常结束() async throws {
        let (source, hardware) = Self.makeSource()
        let stream = try await source.start()
        let capture = try #require(hardware.captures.first)
        capture.push(seconds: 0.25)
        await source.processPendingAudio()

        let began = ContinuousClock.now
        await source.stop()
        #expect(ContinuousClock.now - began < .seconds(2))
        let result = await Self.collect(stream)
        #expect(result.error == nil)
        #expect(result.samples == Self.samples(0.25))
        #expect(capture.isClosed)
    }

    @Test func 盖过结束时刻的音频一到就结束不用等超时() async throws {
        let hardware = FakeMicrophoneHardware()
        var timing = Self.timing()
        timing.tailDrainMinimum = .seconds(30)
        let source = MicrophoneAudioSource(hardware: hardware, timing: timing)
        let stream = try await source.start()
        let capture = try #require(hardware.captures.first)
        capture.push(seconds: 0.3)
        await source.processPendingAudio()

        let began = ContinuousClock.now
        async let stopped: Void = source.stop()
        try await Task.sleep(for: .milliseconds(50))
        // 这一块的采集时间在结束时刻之后，整块都不计入。
        capture.push(seconds: 0.1)
        await stopped
        #expect(ContinuousClock.now - began < .seconds(5))
        let result = await Self.collect(stream)
        #expect(result.error == nil)
        #expect(result.samples == Self.samples(0.3))
    }

    // MARK: 没有声音

    @Test func 一直没有声音时先重新接入一次仍没有才报错() async throws {
        let (source, hardware) = Self.makeSource(stallTimeout: .milliseconds(120))
        let stream = try await source.start()
        let result = await Self.collect(stream)
        #expect(result.error == .interrupted(.noAudio))
        #expect(result.samples == 0)
        #expect(hardware.captures.count == 2)
        let allClosed = hardware.captures.allSatisfy { $0.isClosed }
        #expect(allClosed)
    }

    @Test func 重新接入后有声音就接着录() async throws {
        let (source, hardware) = Self.makeSource(stallTimeout: .milliseconds(120))
        let stream = try await source.start()
        await Self.waitUntil("因没有声音重新接入") { hardware.captures.count == 2 }
        let second = try #require(hardware.captures.last)
        second.push(seconds: 0.2)
        await source.processPendingAudio()
        await source.stop()
        let result = await Self.collect(stream)
        #expect(result.error == nil)
        #expect(result.samples == Self.samples(0.2))
    }

    // MARK: 打不开、换设备

    @Test func 没有权限时报权限而不是中断() async {
        let (source, hardware) = Self.makeSource()
        hardware.setAuthorized(false)
        await #expect(throws: AudioSourceError.permissionDenied) { _ = try await source.start() }
        #expect(hardware.captures.isEmpty)
    }

    @Test func 打不开设备时说明原因() async {
        let (source, hardware) = Self.makeSource()
        hardware.setDevice(nil)
        await #expect(throws: AudioSourceError.deviceUnavailable(.deviceNotFound)) { _ = try await source.start() }
        hardware.setDevice(FakeMicrophoneHardware.device(1))
        hardware.setFailOpen(true)
        await #expect(throws: AudioSourceError.deviceUnavailable(.deviceOpenFailed)) { _ = try await source.start() }
    }

    @Test func 录音中在设置里换输入设备会中断并保留已录部分() async throws {
        let (source, hardware) = Self.makeSource()
        let stream = try await source.start()
        let capture = try #require(hardware.captures.first)
        capture.push(seconds: 0.3)
        await source.processPendingAudio()
        await source.setInputDeviceID("另一个设备")
        let result = await Self.collect(stream)
        #expect(result.error == .interrupted(.deviceSwitched))
        #expect(result.samples == Self.samples(0.3))
    }

    @Test func 上一次录音结束后可以马上开始下一次() async throws {
        let (source, hardware) = Self.makeSource()
        for round in 1...3 {
            let stream = try await source.start()
            let capture = try #require(hardware.captures.last)
            capture.fire(.engineConfigurationChanged)
            capture.push(seconds: 0.2)
            await source.processPendingAudio()
            await source.stop()
            let result = await Self.collect(stream)
            #expect(result.error == nil)
            #expect(result.samples == Self.samples(0.2))
            #expect(hardware.captures.count == round)
        }
    }

    static func buffer(seconds: Double, format: AVAudioFormat, value: Float = 0.1) -> AVAudioPCMBuffer {
        let frames = AVAudioFrameCount(seconds * format.sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for frame in 0..<Int(frames) { buffer.floatChannelData![0][frame] = value }
        return buffer
    }
}
