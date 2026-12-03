#if DEBUG
import AppKit
import AVFoundation
import os
import VoiceCore

/// 合成听写只在隔离调试进程中启用。样本固定，临时文件在任务结束时删除。
@MainActor
enum DebugDictation {
    nonisolated static let isIsolated = ProcessInfo.processInfo.arguments.contains("--cyano-isolated-test")
    /// 隔离进程里改用真实麦克风（设置、文字去向仍然隔离）。只用于排查采集问题，录音只在内存。
    nonisolated static let usesRealMicrophone = isIsolated
        && ProcessInfo.processInfo.arguments.contains("--cyano-real-microphone")
    static let preferencesDomain = "com.cyano.voicetyping.test.\(UUID().uuidString)"
    static let log = Logger(subsystem: "com.cyano.voicetyping", category: "debug")
    nonisolated private static let sentence = "今天下午三点在三楼会议室讨论语音输入法的发布计划，请大家准时参加。"

    static func run(model: AppModel) {
        guard isIsolated else { return }
        Task {
            do {
                let samples = try await Task.detached(priority: .userInitiated) { try synthesize() }.value
                await model.runScriptedSession(samples)
            } catch {
                log.error("隔离合成语音失败")
            }
        }
    }

    nonisolated private static func synthesize() throws -> [Float] {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let aiff = directory.appending(path: "sample.aiff")
        let wav = directory.appending(path: "sample.wav")
        try runTool("/usr/bin/say", ["-v", "Tingting", "-o", aiff.path, sentence])
        try runTool("/usr/bin/afconvert", ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", aiff.path, wav.path])
        let file = try AVAudioFile(forReading: wav, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard file.processingFormat.sampleRate == 16_000, file.processingFormat.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw FixtureError.invalidAudio }
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { throw FixtureError.invalidAudio }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    nonisolated private static func runTool(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw FixtureError.invalidAudio }
    }

    enum FixtureError: Error {
        case invalidAudio
        case missingTarget
    }
}

/// 只写本进程创建的测试视图。测试回执取自该视图，结果在测试结束时清空。
@MainActor
final class DebugTextTarget: TextDelivering {
    private var window: NSWindow?
    private weak var output: NSTextView?
    private(set) var deliveries = 0

    func open() {
        deliveries = 0
        let frame = NSRect(x: 0, y: 0, width: 480, height: 180)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "隔离测试 · 合成听写"
        window.isReleasedWhenClosed = false
        let textView = NSTextView(frame: frame)
        textView.isEditable = false
        textView.isSelectable = false
        textView.textContainerInset = NSSize(width: 20, height: 20)
        textView.font = .systemFont(ofSize: 18)
        window.contentView = textView
        window.center()
        window.orderFront(nil)
        self.window = window
        output = textView
    }

    func clear() {
        output?.string = ""
        window?.close()
        window = nil
    }

    func deliver(_ text: String) async throws -> DeliveryMethod {
        guard window?.isVisible == true, let output else { throw DebugDictation.FixtureError.missingTarget }
        output.string = text
        deliveries += 1
        let matches = output.string == text
        DebugDictation.log.notice("隔离测试已写入专用窗口：\(text.count) 字，一致=\(matches)")
        return .inserted
    }
}
#endif
