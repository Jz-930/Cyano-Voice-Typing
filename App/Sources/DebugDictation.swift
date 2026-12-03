import AppKit
import AVFoundation
import os
import SystemKit

/// 调试入口：用一段合成语音（`say` 生成，存在缓存目录，不入库）走一遍真实主流程——
/// 千问识别出预览和最终文字，再走文字输入。替代还没实现的真实麦克风。
///
/// 送达和用快捷键时完全一样，会输入到前台应用：只在自己打开的空白文稿上用。
/// 如果送达退回到了剪贴板，`protectClipboard` 为真时会在核对后把用户原来的剪贴板内容放回去。
@MainActor
enum DebugDictation {
    static let log = Logger(subsystem: "com.cyano.voicetyping", category: "debug")

    /// 默认的合成句子。
    static let defaultSentence = "今天下午三点在三楼会议室讨论语音输入法的发布计划，请大家准时参加。"

    static func run(sentence: String = defaultSentence, voice: String = "Tingting", delay: Duration,
                    protectClipboard: Bool, model: AppModel) {
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            let samples: [Float]
            do {
                samples = try await Task.detached(priority: .userInitiated) {
                    try synthesize(sentence, voice: voice)
                }.value
            } catch {
                log.error("合成语音失败：\(error.localizedDescription, privacy: .public)")
                model.setDebugResult("合成语音失败：\(error.localizedDescription)")
                return
            }
            let seconds = Double(samples.count) / 16_000
            log.notice("合成语音就绪：\(String(format: "%.1f", seconds), privacy: .public) 秒，句子=\(sentence, privacy: .public)")
            let clipboard = protectClipboard ? PasteboardSnapshot.capture(from: .general) : nil
            let result = await model.runScriptedSession(samples)
            var line = "合成语音听写：\(result.summary)"
            if let clipboard, case .delivered(.copiedToClipboard) = result.stage {
                // 核对剪贴板里是不是这次的结果，然后放回用户原来的内容。
                let matches = NSPasteboard.general.string(forType: .string) == result.deliveredText
                line += "；剪贴板核对=\(matches ? "一致" : "不一致")"
                try? await Task.sleep(for: .seconds(2))
                clipboard.restore(to: .general)
                line += "，已恢复原剪贴板"
            }
            log.notice("\(line, privacy: .public) 原句=\(sentence, privacy: .public) 结果=\(result.deliveredText ?? "（无）", privacy: .public)")
            model.setDebugResult(line)
        }
    }

    /// `say` 合成 → `afconvert` 转 16 kHz 单声道 → 读成 Float32。按句子和音色缓存。
    nonisolated static func synthesize(_ sentence: String, voice: String) throws -> [Float] {
        let dir = URL.cachesDirectory.appending(path: "com.cyano.voicetyping.dev/debug-speech", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "\(voice)-\(String(stableHash(sentence), radix: 16))"
        let wav = dir.appending(path: "\(name).wav")
        if !FileManager.default.fileExists(atPath: wav.path) {
            let aiff = dir.appending(path: "\(name).aiff")
            try runTool("/usr/bin/say", ["-v", voice, "-o", aiff.path, sentence])
            try runTool("/usr/bin/afconvert", ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", aiff.path, wav.path])
            try? FileManager.default.removeItem(at: aiff)
        }
        let file = try AVAudioFile(forReading: wav, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard file.processingFormat.sampleRate == 16_000, file.processingFormat.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw DebugError("合成音频格式不对") }
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0] else { throw DebugError("读不到音频数据") }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    /// 跨进程稳定的字符串哈希（FNV-1a），只用来起缓存文件名。
    nonisolated private static func stableHash(_ s: String) -> UInt64 {
        s.utf8.reduce(UInt64(0xCBF2_9CE4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
    }

    nonisolated private static func runTool(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw DebugError("\(URL(filePath: path).lastPathComponent) 退出码 \(process.terminationStatus)")
        }
    }

    struct DebugError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}
