import AVFAudio
import Foundation
import Synchronization
import VoiceCore

/// 单生产者、单消费者。tap 只复制到预分配的槽位，转换和发流都在采集队列。
final class MicrophonePCMQueue: @unchecked Sendable {
    private final class Slot {
        let buffer: AVAudioPCMBuffer
        var hostTime: UInt64?

        init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
    }

    private let slots: [Slot]
    private let written = Atomic<Int>(0)
    private let read = Atomic<Int>(0)
    let overflow = Atomic<Bool>(false)

    init?(format: AVAudioFormat, count: Int = 16, capacity: AVAudioFrameCount = 16_384) {
        var slots: [Slot] = []
        for _ in 0..<count {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
            slots.append(Slot(buffer))
        }
        self.slots = slots
    }

    func append(_ buffer: AVAudioPCMBuffer, hostTime: UInt64?) {
        let position = written.load(ordering: .relaxed)
        let slot = slots[position % slots.count]
        guard position - read.load(ordering: .acquiring) < slots.count,
              buffer.frameLength <= slot.buffer.frameCapacity else {
            overflow.store(true, ordering: .releasing)
            return
        }

        slot.buffer.frameLength = buffer.frameLength
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffer.audioBufferList))
        let destination = UnsafeMutableAudioBufferListPointer(slot.buffer.mutableAudioBufferList)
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
        slot.hostTime = hostTime
        written.store(position + 1, ordering: .releasing)
    }

    func drain(_ consume: (AVAudioPCMBuffer, UInt64?) throws -> Void) rethrows {
        var position = read.load(ordering: .relaxed)
        let end = written.load(ordering: .acquiring)
        while position < end {
            let slot = slots[position % slots.count]
            let originalLength = slot.buffer.frameLength
            defer {
                // 消费端可能裁过片段。释放前清掉槽位里的整块原始音频。
                slot.buffer.frameLength = originalLength
                for plane in UnsafeMutableAudioBufferListPointer(slot.buffer.mutableAudioBufferList) {
                    if let data = plane.mData { memset(data, 0, Int(plane.mDataByteSize)) }
                }
                slot.buffer.frameLength = 0
                slot.hostTime = nil
                position += 1
                read.store(position, ordering: .releasing)
            }
            try consume(slot.buffer, slot.hostTime)
        }
    }
}

/// 在原始采样率下裁掉录音窗外的帧。录音使用独立转换器，避免带入电平转换的历史。
struct MicrophoneRecordingPCM {
    private let converter: MicrophonePCMConverter
    private let start: UInt64
    private(set) var end: UInt64?
    private(set) var reachedEnd = false

    init?(format: AVAudioFormat, start: UInt64) {
        guard let converter = MicrophonePCMConverter(inputFormat: format) else { return nil }
        self.converter = converter
        self.start = start
    }

    mutating func stop(at time: UInt64) { end = end ?? time }

    /// 采集重建后输入格式可能变了：换一个转换器，录音窗的起止不变。
    func rebuilt(for format: AVAudioFormat) -> MicrophoneRecordingPCM? {
        guard var next = MicrophoneRecordingPCM(format: format, start: start) else { return nil }
        next.end = end
        return next
    }

    /// 调用方在转换返回前独占缓冲。裁切改变 frameLength 并移动各声道的原始数据。
    mutating func convert(_ buffer: AVAudioPCMBuffer, at hostTime: UInt64?) throws -> [Float] {
        guard !reachedEnd, buffer.frameLength > 0 else { return [] }
        guard let hostTime else { throw AudioSourceError.interrupted(.processingFailed) }
        let count = Int(buffer.frameLength)
        let rate = buffer.format.sampleRate

        func offset(at boundary: UInt64) -> Int {
            guard boundary > hostTime else { return 0 }
            let frames = (AVAudioTime.seconds(forHostTime: boundary - hostTime) * rate).rounded(.up)
            return Int(min(frames, Double(count + 1)))
        }

        let upper = end.map(offset(at:)) ?? count + 1
        reachedEnd = end != nil && upper <= count
        let lower = offset(at: start)
        let last = min(count, upper)
        guard lower < last else { return [] }
        if lower > 0 {
            let bytesPerFrame = Int(buffer.format.streamDescription.pointee.mBytesPerFrame)
            let byteCount = (last - lower) * bytesPerFrame
            for plane in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) {
                if let data = plane.mData { memmove(data, data.advanced(by: lower * bytesPerFrame), byteCount) }
            }
        }
        buffer.frameLength = AVAudioFrameCount(last - lower)
        return try converter.convert(buffer)
    }

    func flush() throws -> [Float] { try converter.convert(nil) }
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
            throw AudioSourceError.interrupted(.processingFailed)
        }
        return Array(UnsafeBufferPointer(start: samples, count: Int(output.frameLength)))
    }

}
