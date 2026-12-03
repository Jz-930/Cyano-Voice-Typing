import AVFoundation
import Foundation
import VoiceCore

/// 使用已签名应用包内的真实模型和生产会话控制器，送达目标只在当前进程内计数。
@main
struct IntegrationBenchmark {
    @MainActor static func main() async throws {
        let arguments = CommandLine.arguments
        guard arguments.count == 3,
              let bundle = Bundle(url: URL(filePath: arguments[1], directoryHint: .isDirectory))
        else { throw BenchmarkError("用法：CyanoIntegrationBench <已打包的 .app> <16 kHz 单声道合成 WAV>") }

        let root = EngineSetup.bundledModelsRoot(in: bundle)
        let samples = try readSamples(from: URL(filePath: arguments[2]))
        let source = ScriptedAudioSource(script: samples, speed: 30)
        let delivery = CountingDelivery()
        var settings = VoiceSettings.default
        settings.session.previewEnabled = false
        settings.session.tailDuration = 0
        settings.session.idleUnloadAfter = nil
        let controller = RecordingSessionController(
            engine: EngineSetup.makeEngine(for: .primary, modelsRoot: root),
            audioSource: source, delivery: delivery, settings: settings
        )

        print("switch,model,unloaded_bytes,ready_bytes,recognized_bytes,session_ms")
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
            let duration = try await runSession(controller, samples: samples.count, delivery: delivery)
            let completed = ProcessMemory.footprintBytes()
            guard min(unloaded, loaded, completed) > 0 else { throw BenchmarkError("无法读取进程物理内存占用") }
            print("\(index),\(choice == .primary ? "full" : "light"),\(unloaded),\(loaded),\(completed),\(duration)")
        }
        await controller.unloadEngine()
        guard await controller.engine.state == .unloaded else { throw BenchmarkError("最终卸载失败") }
        try await Task.sleep(for: .milliseconds(250))
        print("final_unloaded_bytes,\(ProcessMemory.footprintBytes())")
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
