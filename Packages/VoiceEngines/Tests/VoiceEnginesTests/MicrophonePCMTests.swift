import AVFoundation
import Testing
import VoiceCore
@testable import VoiceEngines

struct MicrophonePCMTests {
    @Test func 合成双声道转换为十六千赫单声道() throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000,
                                                channels: 2, interleaved: false))
        let converter = try #require(MicrophonePCMConverter(inputFormat: format))
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800))
        input.frameLength = 4_800
        let channels = try #require(input.floatChannelData)
        for frame in 0..<4_800 {
            channels[0][frame] = sin(Float(frame) * 0.13) / 2
            channels[1][frame] = sin(Float(frame) * 0.13) / 4
        }
        let samples = try converter.convert(input) + converter.convert(nil)
        #expect(abs(samples.count - SpeechAudio.sampleRate / 10) <= 2)
        #expect(AudioChunk(samples: samples).level > 0.1)
    }

    @Test func 缓冲复制独立且满时标记溢出() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let queue = try #require(MicrophonePCMQueue(format: format, count: 2, capacity: 4))
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4))
        input.frameLength = 1
        let sample = try #require(input.floatChannelData?[0])
        for value: Float in [0.25, 0.5, 0.75] {
            sample[0] = value
            queue.append(input, hostTime: nil)
        }
        var values: [Float] = []
        queue.drain { buffer, _ in values.append(buffer.floatChannelData![0][0]) }
        #expect(values == [0.25, 0.5])
        let overflow = queue.overflow.load(ordering: .acquiring)
        #expect(overflow)
    }

    @Test func tap可从不同执行器复制合成音频() async throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let queue = try #require(MicrophonePCMQueue(format: format, count: 2, capacity: 4))
        let signal = DispatchSource.makeUserDataAddSource(queue: .global())
        signal.activate()
        defer { signal.cancel() }
        let tap = MicrophoneAudioSource.makeTap(queue: queue, signal: signal)
        try await Task.detached {
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
            let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4))
            input.frameLength = 1
            input.floatChannelData?[0][0] = 0.25
            tap(input, AVAudioTime(hostTime: 100, sampleTime: 0, atRate: 16_000))
        }.value
        var values: [Float] = []
        queue.drain { buffer, hostTime in
            #expect(hostTime == 100)
            values.append(buffer.floatChannelData![0][0])
        }
        #expect(values == [0.25])
    }

    @Test func 迟到的监测块与截止点后的帧均不会混入录音() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let queue = try #require(MicrophonePCMQueue(format: format, count: 4, capacity: 4))
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4))
        let samples = try #require(input.floatChannelData?[0])
        let base = AVAudioTime.hostTime(forSeconds: 2)

        func time(at frame: Double) -> UInt64 {
            base + AVAudioTime.hostTime(forSeconds: frame / format.sampleRate)
        }
        func enqueue(_ values: [Float], at frame: Double) {
            input.frameLength = AVAudioFrameCount(values.count)
            for (index, value) in values.enumerated() { samples[index] = value }
            queue.append(input, hostTime: time(at: frame))
        }

        enqueue([0.01, 0.02, 0.03, 0.04], at: 0)
        // 模拟生产者在消费者取走本轮写入位置后才发布开始前就采到的监测帧。
        queue.drain { _, _ in enqueue([0.05, 0.06, 0.07, 0.08], at: 4) }

        var recording = try #require(MicrophoneRecordingPCM(format: format, start: time(at: 7.5)))
        var output: [Float] = []
        try queue.drain { output += try recording.convert($0, at: $1) }
        #expect(output.isEmpty)
        enqueue([0.09, 0.10, 0.11, 0.12], at: 8)
        recording.stop(at: time(at: 9.5))
        recording.stop(at: time(at: 11.5))
        try queue.drain { output += try recording.convert($0, at: $1) }
        output += try recording.flush()
        #expect(recording.reachedEnd)
        #expect(output == [0.09, 0.10])
    }

    @Test func 同块内开始停止且结束后新会话各自裁切() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 2))
        let queue = try #require(MicrophonePCMQueue(format: format, count: 2, capacity: 8))
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8))
        let channels = try #require(input.floatChannelData)
        let base = AVAudioTime.hostTime(forSeconds: 2)
        func time(at frame: Double) -> UInt64 {
            base + AVAudioTime.hostTime(forSeconds: frame / format.sampleRate)
        }

        input.frameLength = 8
        for frame in 0..<8 {
            channels[0][frame] = Float(frame) / 20
            channels[1][frame] = Float(frame) / 10
        }
        queue.append(input, hostTime: base)

        var recording = try #require(MicrophoneRecordingPCM(format: format, start: time(at: 1.5)))
        recording.stop(at: time(at: 4.5))
        try queue.drain { buffer, timestamp in
            _ = try recording.convert(buffer, at: timestamp)
            let cropped = try #require(buffer.floatChannelData)
            #expect(buffer.frameLength == 3)
            #expect(Array(UnsafeBufferPointer(start: cropped[0], count: 3)) == [0.1, 0.15, 0.2])
            #expect(Array(UnsafeBufferPointer(start: cropped[1], count: 3)) == [0.2, 0.3, 0.4])
        }
        #expect(recording.reachedEnd)

        var next = try #require(MicrophoneRecordingPCM(format: format, start: time(at: 9.5)))
        queue.append(input, hostTime: time(at: 8))
        try queue.drain { buffer, timestamp in
            _ = try next.convert(buffer, at: timestamp)
            #expect(buffer.frameLength == 6)
            #expect(buffer.floatChannelData?[0][0] == 0.1)
            #expect(buffer.floatChannelData?[1][0] == 0.2)
        }
        #expect(!next.reachedEnd)
    }

    @Test func 录音转换器不会带入开始前的重采样历史() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960))
        let samples = try #require(input.floatChannelData?[0])
        let base = AVAudioTime.hostTime(forSeconds: 2)
        let cut = base + AVAudioTime.hostTime(forSeconds: 479.5 / format.sampleRate)
        var recording = try #require(MicrophoneRecordingPCM(format: format, start: cut))
        input.frameLength = 960
        for frame in 0..<960 { samples[frame] = frame < 480 ? 0.8 : 0 }
        let output = try recording.convert(input, at: base) + recording.flush()
        #expect(output.count == 160)
        #expect(output.allSatisfy { abs($0) < 0.0001 })
    }

    @Test func 缺少采集时间时中止避免混入未确认的音频() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4))
        var recording = try #require(MicrophoneRecordingPCM(format: format, start: 0))
        input.frameLength = 1
        #expect(throws: AudioSourceError.interrupted(.processingFailed)) {
            _ = try recording.convert(input, at: nil)
        }
    }

    @Test func 无权限或所选设备不存在时返回安全错误() async {
        let microphone = MicrophoneAudioSource(inputDeviceID: UUID().uuidString)
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            await #expect(throws: AudioSourceError.deviceUnavailable(.deviceNotFound)) {
                _ = try await microphone.start()
            }
        } else {
            await #expect(throws: AudioSourceError.permissionDenied) { _ = try await microphone.start() }
        }
    }

    @Test func 列出系统输入设备不打开音频流() async {
        let devices = await MicrophoneAudioSource.inputDevices()
        #expect(devices.allSatisfy { !$0.id.isEmpty && !$0.name.isEmpty })
        #expect(Set(devices.map(\.id)).count == devices.count)
        #expect(devices.filter(\.isSystemDefault).count <= 1)
    }
}
