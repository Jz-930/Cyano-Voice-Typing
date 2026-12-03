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
            queue.append(input)
        }
        var values: [Float] = []
        queue.drain { values.append($0.floatChannelData![0][0]) }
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
            tap(input, AVAudioTime(sampleTime: 0, atRate: 16_000))
        }.value
        var values: [Float] = []
        queue.drain { values.append($0.floatChannelData![0][0]) }
        #expect(values == [0.25])
    }

    @Test func 无权限或所选设备不存在时返回安全错误() async {
        let microphone = MicrophoneAudioSource(inputDeviceID: UUID().uuidString)
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            await #expect(throws: AudioSourceError.deviceUnavailable("找不到所选输入设备")) {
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
