import AVFoundation
import Foundation
import VoiceCore

/// 使用已签名应用包内的真实模型和生产会话控制器，送达目标只在当前进程内计数。
@main
struct IntegrationBenchmark {
    @MainActor static func main() async {
        do {
            try await run(arguments: CommandLine.arguments)
        } catch {
            FileHandle.standardError.write(Data("测量失败：\(error.localizedDescription)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    @MainActor static func run(arguments: [String]) async throws {
        guard arguments.count == 3 || arguments.count == 6,
              let bundle = Bundle(url: URL(filePath: arguments[1], directoryHint: .isDirectory))
        else { throw BenchmarkError("用法：CyanoIntegrationBench <已打包的 .app> <16 kHz 单声道合成 WAV> [--stress <会话数> <挂机秒数>]") }

        let stress: (sessions: Int, idleSeconds: Int)?
        if arguments.count == 6 {
            guard arguments[3] == "--stress",
                  let sessions = Int(arguments[4]), sessions > 0,
                  let idleSeconds = Int(arguments[5]), idleSeconds >= 30
            else { throw BenchmarkError("稳定性测试需要正数会话数，挂机必须覆盖默认的 30 秒模型释放时长") }
            stress = (sessions, idleSeconds)
        } else {
            stress = nil
        }

        let root = EngineSetup.bundledModelsRoot(in: bundle)
        let samples = try readSamples(from: URL(filePath: arguments[2]))
        let source = ScriptedAudioSource(script: samples, speed: 30)
        let delivery = CountingDelivery()
        var settings = VoiceSettings.default
        settings.session.previewEnabled = false
        settings.session.tailDuration = 0
        settings.session.idleUnloadAfter = stress == nil ? nil : 30
        let controller = RecordingSessionController(
            engine: EngineSetup.makeEngine(for: .primary, modelsRoot: root),
            audioSource: source, delivery: delivery, settings: settings
        )

        if let stress {
            try await runStability(controller, samples: samples.count, delivery: delivery,
                                   sessions: stress.sessions, idleSeconds: stress.idleSeconds)
        } else {
            try await runSwitches(controller, root: root, samples: samples.count, delivery: delivery)
        }
    }

    @MainActor static func runSwitches(_ controller: RecordingSessionController, root: URL,
                                       samples: Int, delivery: CountingDelivery) async throws {
        writeRow("switch,model,unloaded_bytes,ready_bytes,recognized_bytes,session_ms")
        for index in 0...10 {
            let choice: EngineChoice = index.isMultiple(of: 2) ? .primary : .lightweight
            if index > 0 {
                let old = controller.engine
                let next = EngineSetup.makeEngine(for: choice, modelsRoot: root)
                await controller.replaceEngine(next)
                guard await old.state == .unloaded, controller.engine.model == next.model else {
                    throw BenchmarkError("第 \(index) 次换模未卸载旧引擎或未启用新引擎")
                }
            }
            // 让 Metal 的释放和内存账本有时间回落后再记录。
            try await Task.sleep(for: .milliseconds(250))
            let unloaded = ProcessMemory.footprintBytes()
            try await controller.engine.prepare()
            let loaded = ProcessMemory.footprintBytes()
            let duration = try await runSession(controller, samples: samples, delivery: delivery)
            let completed = ProcessMemory.footprintBytes()
            guard min(unloaded, loaded, completed) > 0 else { throw BenchmarkError("无法读取进程物理内存占用") }
            writeRow("\(index),\(choice == .primary ? "full" : "light"),\(unloaded),\(loaded),\(completed),\(duration)")
        }
        await controller.unloadEngine()
        guard await controller.engine.state == .unloaded else { throw BenchmarkError("最终卸载失败") }
        try await Task.sleep(for: .milliseconds(250))
        writeRow("final_unloaded_bytes,\(ProcessMemory.footprintBytes())")
    }

    @MainActor static func runStability(_ controller: RecordingSessionController, samples: Int,
                                        delivery: CountingDelivery, sessions: Int, idleSeconds: Int) async throws {
        let began = ContinuousClock.now
        let awakeSince = SuspendingClock.now

        writeRow("phase,session,elapsed_ms,footprint_bytes,peak_bytes,session_ms,sleep_ms,engine")
        func sample(_ phase: String, session: Int, latency: Int = 0) async throws {
            let elapsed = ContinuousClock.now - began
            let awake = SuspendingClock.now - awakeSince
            let sleep = max(0, Int((elapsed - awake) / .milliseconds(1)))
            let current = ProcessMemory.footprintBytes()
            let peak = ProcessMemory.lifetimePeakBytes()
            let engine = switch await controller.engine.state {
            case .unloaded: "unloaded"
            case .ready: "ready"
            default: "other"
            }
            guard current > 0, peak > 0 else { throw BenchmarkError("无法读取进程物理内存占用") }
            writeRow("\(phase),\(session),\(Int(elapsed / .milliseconds(1))),\(current),\(peak),\(latency),\(sleep),\(engine)")
        }

        try await sample("baseline", session: 0)
        for number in 1...sessions {
            let duration = try await runSession(controller, samples: samples, delivery: delivery)
            try await sample("session", session: number, latency: duration)
        }
        let idleDeadline = ContinuousClock.now + .seconds(idleSeconds)
        while ContinuousClock.now < idleDeadline {
            try await ContinuousClock().sleep(until: min(idleDeadline, ContinuousClock.now + .seconds(5)))
            try await sample("idle", session: sessions)
        }
        let unloadDeadline = ContinuousClock.now + .seconds(5)
        while await controller.engine.state != .unloaded, ContinuousClock.now < unloadDeadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        guard await controller.engine.state == .unloaded else {
            throw BenchmarkError("挂机期间未观察到控制器自动释放模型")
        }
        try await sample("unloaded", session: sessions)
        let resumed = try await runSession(controller, samples: samples, delivery: delivery)
        try await sample("resumed", session: sessions + 1, latency: resumed)
        await controller.unloadEngine()
        try await Task.sleep(for: .milliseconds(250))
        try await sample("complete", session: sessions + 1)
    }

    static func writeRow(_ row: String) {
        FileHandle.standardOutput.write(Data((row + "\n").utf8))
    }

    @MainActor static func runSession(_ controller: RecordingSessionController, samples: Int,
                                      delivery: CountingDelivery) async throws -> Int {
        guard controller.phase == .idle else { throw BenchmarkError("上一会话未回到空闲态") }
        let before = await delivery.count
        let deadline = ContinuousClock.now + .seconds(60)
        let started = ContinuousClock.now
        controller.start()
        let seconds = Double(samples) / Double(SpeechAudio.sampleRate)
        while controller.phase == .recording && controller.recordedDuration < seconds && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(2))
        }
        guard controller.phase == .recording, controller.recordedDuration >= seconds else {
            throw BenchmarkError("合成音频未完整进入会话")
        }
        controller.stop()
        while controller.phase.isCancellable && ContinuousClock.now < deadline {
            if case .failed(let failure) = controller.phase {
                throw BenchmarkError("会话失败：\(failure.kind)")
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        while controller.phase == .delivering && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        guard controller.phase == .idle, await delivery.count == before + 1 else {
            throw BenchmarkError("会话未在限时内完成一次送达")
        }
        return Int((ContinuousClock.now - started) / .milliseconds(1))
    }

    static func readSamples(from url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        guard format.sampleRate == Double(SpeechAudio.sampleRate), format.channelCount == 1,
              let capacity = AVAudioFrameCount(exactly: file.length), capacity > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity)
        else { throw BenchmarkError("音频应为非空的 16 kHz 单声道 WAV") }
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else {
            throw BenchmarkError("合成音频无有效样本")
        }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }
}

actor CountingDelivery: TextDelivering {
    private(set) var count = 0

    func deliver(_ text: String) async throws -> DeliveryMethod {
        guard !text.isEmpty else { throw BenchmarkError("空结果进入送达") }
        count += 1
        return .inserted
    }
}

struct BenchmarkError: LocalizedError {
    let errorDescription: String?

    init(_ message: String) { errorDescription = message }
}
