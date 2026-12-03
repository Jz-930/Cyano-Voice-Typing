import AVFoundation
import Foundation
import VoiceCore

/// 语料定义（文字），见 Tools/core/corpus.json。
struct Corpus: Codable {
    struct Item: Codable {
        var id: String
        /// zh / en / mixed / passage / bias
        var category: String
        var voice: String
        var text: String
    }

    var passage: [Item]
    var accuracy: [Item]
    var biasTerms: [String]
    var bias: [Item]

    var allItems: [Item] { passage + accuracy + bias }
}

/// 合成好的样本：文字加 16 kHz 单声道音频。
struct Sample {
    var item: Corpus.Item
    var samples: [Float]
    var duration: Double { SpeechAudio.duration(ofSampleCount: samples.count) }
}

enum SampleStore {
    /// 用 macOS 的 say 合成每一句，再用 afconvert 转成 16 kHz 单声道 16 位 WAV。
    static func synthesize(corpus: Corpus, into directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for item in corpus.allItems {
            let wav = directory.appending(path: "\(item.id).wav")
            if FileManager.default.fileExists(atPath: wav.path) { continue }
            let aiff = directory.appending(path: "\(item.id).aiff")
            try run("/usr/bin/say", ["-v", item.voice, "-o", aiff.path, item.text])
            try run("/usr/bin/afconvert", ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", aiff.path, wav.path])
            try FileManager.default.removeItem(at: aiff)
            print("合成 \(item.id)")
        }
    }

    static func load(corpus: Corpus, from directory: URL) throws -> [String: Sample] {
        var result: [String: Sample] = [:]
        for item in corpus.allItems {
            let samples = try readWAV(directory.appending(path: "\(item.id).wav"))
            result[item.id] = Sample(item: item, samples: samples)
        }
        return result
    }

    static func readWAV(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        guard format.sampleRate == Double(SpeechAudio.sampleRate), format.channelCount == 1 else {
            throw BenchError("样本格式不是 16 kHz 单声道：\(url.lastPathComponent)")
        }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw BenchError("无法分配缓冲区")
        }
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0] else { throw BenchError("读不到音频数据") }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw BenchError("\(tool) 退出码 \(process.terminationStatus)")
        }
    }
}

struct BenchError: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}
