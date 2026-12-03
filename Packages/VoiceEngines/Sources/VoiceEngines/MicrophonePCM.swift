import AVFAudio
import Foundation
import Synchronization
import VoiceCore

/// 单生产者、单消费者。tap 只复制到预分配的槽位，转换和发流都在采集队列。
final class MicrophonePCMQueue: @unchecked Sendable {
    private let buffers: [AVAudioPCMBuffer]
    private let written = Atomic<Int>(0)
    private let read = Atomic<Int>(0)
    let overflow = Atomic<Bool>(false)

    init?(format: AVAudioFormat, count: Int = 16, capacity: AVAudioFrameCount = 16_384) {
        var slots: [AVAudioPCMBuffer] = []
        for _ in 0..<count {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
            slots.append(buffer)
        }
        buffers = slots
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        let position = written.load(ordering: .relaxed)
        let slot = buffers[position % buffers.count]
        guard position - read.load(ordering: .acquiring) < buffers.count,
              buffer.frameLength <= slot.frameCapacity else {
            overflow.store(true, ordering: .releasing)
            return
        }

        slot.frameLength = buffer.frameLength
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffer.audioBufferList))
        let destination = UnsafeMutableAudioBufferListPointer(slot.mutableAudioBufferList)
        guard source.count == destination.count else {
            overflow.store(true, ordering: .releasing)
            return
        }
        for index in source.indices {
            let byteCount = Int(source[index].mDataByteSize)
            guard byteCount <= destination[index].mDataByteSize,
                  let from = source[index].mData, let to = destination[index].mData else {
                overflow.store(true, ordering: .releasing)
                return
            }
            memcpy(to, from, byteCount)
        }
        written.store(position + 1, ordering: .releasing)
    }

    func drain(_ consume: (AVAudioPCMBuffer) throws -> Void) rethrows {
        var position = read.load(ordering: .relaxed)
        let end = written.load(ordering: .acquiring)
        while position < end {
            try consume(buffers[position % buffers.count])
            position += 1
            read.store(position, ordering: .releasing)
        }
    }
}

struct MicrophonePCMConverter {
    private let converter: AVAudioConverter
    private let output: AVAudioPCMBuffer

    init?(inputFormat: AVAudioFormat, inputCapacity: AVAudioFrameCount = 16_384) {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                         sampleRate: Double(SpeechAudio.sampleRate),
                                         channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inputFormat, to: format),
              let output = AVAudioPCMBuffer(
                pcmFormat: format,
                frameCapacity: AVAudioFrameCount(ceil(Double(inputCapacity) * format.sampleRate / inputFormat.sampleRate)) + 256
              ) else { return nil }
        self.converter = converter
        self.output = output
    }

    func convert(_ input: AVAudioPCMBuffer?) throws -> [Float] {
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            guard let input else {
                inputStatus.pointee = .endOfStream
                return nil
            }
            guard !supplied else {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return input
        }
        guard status != .error, let samples = output.floatChannelData?[0] else {
            throw AudioSourceError.interrupted("转换音频格式失败")
        }
        return Array(UnsafeBufferPointer(start: samples, count: Int(output.frameLength)))
    }

    func reset() { converter.reset() }
}
