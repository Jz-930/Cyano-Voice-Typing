import AppKit
import Foundation
import Observation
import VoiceCore
import VoiceEngines

struct TextChange: Encodable {
    let at: Double
    let characters: Int
    let panelVisible: Bool
}

struct Checkpoint: Encodable {
    let name: String
    let usage: ProcessSample
    let audioSeconds: Double
    let panelVisible: Bool
    let panelRequestedVisible: Bool
    let captureCard: Bool?
    let didCapture: Bool?
}

struct SessionResult: Encodable {
    let temperature: String
    let sourceStartedAt: Double
    let modelReadyAt: Double?
    let controllerChanges: [TextChange]
    let panelChanges: [TextChange]
    let checkpoints: [Checkpoint]
    let requests: [MeasuredRequest]
    let receipts: [Receipt]
}

struct MeasurementResult: Encodable {
    let tier: String
    let mode: String
    let interval: Double
    let continuousInterval: Double?
    let fixture: String
    let quietGain: Float?
    let inputSHA256: String
    let inputSamples: Int
    let plannedSilenceStart: Double
    let plannedSilenceEnd: Double
    let plannedStop: Double
    let reducedMotion: Bool
    let displayState: String
    let cpuTimebase: CPUTimebase
    let idleStart: ProcessSample
    let idleEnd: ProcessSample
    let sessions: [SessionResult]
}

struct Arguments {
    let models: URL
    let samples: URL
    let tier: String
    let mode: String
    let states: String
    let report: URL
    let fixture: SpeechFixture
    let expectedScreenAwake = ProcessInfo.processInfo.environment["CYANO_MEASURE_SCREEN"] != "sleeping"

    var interval: Double {
#if ENERGY_CONTINUOUS_CADENCE
        SessionSettings.default.previewInterval
#else
        mode == "slow" ? 0.65 : SessionSettings.default.previewInterval
#endif
    }

    var continuousInterval: Double? { mode == "slow" ? 0.65 : nil }
    var previewEnabled: Bool { mode != "off" }

    init(_ arguments: [String]) throws {
        guard arguments.count == 7, ["full", "light"].contains(arguments[2]),
              ["preview", "off", "slow", "dual"].contains(arguments[3]),
              ["both", "warm"].contains(arguments[4]),
              let fixture = SpeechFixture(rawValue: arguments[5]) else { throw BenchError("测量参数无效") }
        models = URL(fileURLWithPath: arguments[0], isDirectory: true)
        samples = URL(fileURLWithPath: arguments[1], isDirectory: true)
        tier = arguments[2]
        mode = arguments[3]
        states = arguments[4]
        self.fixture = fixture
        report = URL(fileURLWithPath: arguments[6])
    }
}

@MainActor
final class EnergyMeasurement {
    let args: Arguments
    let speech: TimedSpeech
    let source: TimedAudioSource
    let engine: MeasurementEngine
    let delivery = MeasurementDelivery()
    let controller: RecordingSessionController
    let panel: MeasurementPanel

    private var terminal: Result<Checkpoint, Error>?
    private var terminalWaiter: CheckedContinuation<Checkpoint, Error>?
    private var duration: Double = 0
    private var readyAt: Double?
    private var controllerChanges: [TextChange] = []
    private var panelChanges: [TextChange] = []
    private var lastControllerText = ""
    private var lastPanelText = ""

    init(args: Arguments, speech: TimedSpeech) throws {
        self.args = args
        self.speech = speech
        source = TimedAudioSource(speech: speech)
        panel = try MeasurementPanel()
        let choice: EngineChoice = args.tier == "full" ? .primary : .lightweight
        let final = EngineFactory.makeEngine(for: choice, modelsRoot: args.models)
        let preview = args.mode == "dual" ? EngineFactory.makeEngine(for: .lightweight, modelsRoot: args.models) : nil
        engine = MeasurementEngine(finalEngine: final, previewEngine: preview)
        let settings = VoiceSettings(engine: choice, session: .init(previewEnabled: args.previewEnabled,
                                                                    previewInterval: args.interval))
#if ENERGY_CONTINUOUS_CADENCE
        controller = RecordingSessionController(engine: engine, audioSource: source, delivery: delivery,
                                                settings: settings, continuousPreviewInterval: args.continuousInterval)
#else
        controller = RecordingSessionController(engine: engine, audioSource: source, delivery: delivery, settings: settings)
#endif
    }

    func run() async throws -> MeasurementResult {
        controller.onEvent = { [weak self] in self?.handleEvent($0) }
        let controller = self.controller
        let snapshots = Observations { @MainActor in SessionSnapshot(controller) }
        let observation = Task { [weak self] in
            for await snapshot in snapshots { self?.observe(snapshot) }
        }
        defer {
            observation.cancel()
            controller.shutdown()
            panel.hide()
        }

        // 先让宿主空转，排除界面和 AppKit 初始化的一次性工作。
        try await Task.sleep(for: .seconds(1))
        let idleStart = try ProcessSample.read()
        guard idleStart.screenAwake == args.expectedScreenAwake else {
            throw BenchError("当前显示器为\(idleStart.screenAwake ? "亮屏" : "休眠")，与计划不一致")
        }
        try await Task.sleep(for: .seconds(5))
        let idleEnd = try ProcessSample.read()

        var sessions: [SessionResult] = []
        if args.states == "both" {
            sessions.append(try await measure("cold", expectedState: .unloaded))
            // 留给产品完成提示及其收起动画。
            try await Task.sleep(for: .seconds(2))
        } else {
            try await engine.prepare()
            controller.prepareEngine()
            try await Task.sleep(for: .seconds(2))
        }
        sessions.append(try await measure("warm", expectedState: .ready))

        await controller.unloadEngine()
#if ENERGY_CONTINUOUS_CADENCE
        let continuousInterval = args.continuousInterval
#else
        let continuousInterval: Double? = nil
#endif
        return MeasurementResult(tier: args.tier, mode: args.mode, interval: args.interval,
                                 continuousInterval: continuousInterval, fixture: args.fixture.rawValue,
                                 quietGain: speech.quietGain,
                                 inputSHA256: speech.digest, inputSamples: speech.samples.count,
                                 plannedSilenceStart: speech.silenceStart, plannedSilenceEnd: speech.silenceEnd,
                                 plannedStop: speech.stopAt,
                                 reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                                 displayState: args.expectedScreenAwake ? "awake" : "sleeping",
                                 cpuTimebase: try CPUTimebase.read(),
                                 idleStart: idleStart, idleEnd: idleEnd, sessions: sessions)
    }

    private func measure(_ temperature: String, expectedState: VoiceCore.EngineState) async throws -> SessionResult {
        guard await engine.state == expectedState, !panel.visible else { throw BenchError("会话前置状态错误") }
        terminal = nil
        duration = 0
        readyAt = nil
        lastControllerText = ""
        lastPanelText = ""
        controllerChanges = []
        panelChanges = []

        let clock = ContinuousClock()
        let origin = clock.now
        let start = try checkpoint("start")
        controller.start()
        var checkpoints = [start]
        let boundaries = [
            ("early", speech.early), ("talkStart", speech.talkStart), ("talkEnd", speech.talkEnd),
            ("silenceStart", speech.silenceStart), ("silenceSteady", speech.silenceStart + 1.0),
            ("silenceEnd", speech.silenceEnd), ("resumeEnd", speech.silenceEnd + 2.0), ("stop", speech.stopAt),
        ]
        for (name, offset) in boundaries {
            try await clock.sleep(until: origin + .seconds(offset))
            checkpoints.append(try checkpoint(name))
        }
        controller.stop()
        checkpoints.append(try await waitForTerminal())
        guard let sourceStartedAt = await source.startedAt else { throw BenchError("未启动合成音源") }
        let requests = await engine.requests.filter { $0.at >= start.usage.at }.sorted { $0.at < $1.at }
        let receipts = await delivery.receipts.filter { $0.at >= start.usage.at }
        let final = requests.filter { $0.purpose == .final }
        let recording = checkpoints.dropFirst().dropLast()
        let result = SessionResult(temperature: temperature, sourceStartedAt: sourceStartedAt,
                                   modelReadyAt: expectedState == .unloaded ? readyAt : nil,
                                   controllerChanges: controllerChanges, panelChanges: panelChanges,
                                   checkpoints: checkpoints, requests: requests, receipts: receipts)
        let hidden = recording.filter { point in
            !(args.expectedScreenAwake ? point.panelVisible : point.panelRequestedVisible)
        }.map(\.name)
        let wrongScreen = recording.filter { $0.usage.screenAwake != args.expectedScreenAwake }.map(\.name)
        let stopDuration = checkpoints[checkpoints.count - 2].audioSeconds
        var complaints = [String]()
        if !hidden.isEmpty { complaints.append("浮窗缺失点=\(hidden)") }
        if !wrongScreen.isEmpty { complaints.append("屏幕状态不符=\(wrongScreen)") }
        if stopDuration < speech.stopAt - 0.35 { complaints.append("结束时已录=\(stopDuration) 秒") }
        if receipts.count != 1 || final.count != 1 || final.first?.outcome != "returned" {
            complaints.append("送达次数=\(receipts.count)，最终请求数=\(final.count)")
        }
        if let final = final.first, final.samples < speech.samples.count {
            complaints.append("最终样本数=\(final.samples)，目标至少=\(speech.samples.count)")
        }
        if args.previewEnabled ? controllerChanges.isEmpty : requests.count != 1 {
            complaints.append("识别请求数=\(requests.count)，预览文字变化次数=\(controllerChanges.count)")
        }
#if ENERGY_APP_POWER_HUD
        let badCapture = recording.filter { $0.captureCard != !args.previewEnabled || $0.didCapture != true }
        if !badCapture.isEmpty { complaints.append("收音卡状态不符=\(badCapture.map(\.name))") }
#endif
        if !complaints.isEmpty {
            let diagnostic = args.report.deletingPathExtension()
                .appendingPathExtension("invalid-\(ProcessInfo.processInfo.processIdentifier)")
            try JSONEncoder().encode(result).write(to: diagnostic, options: .atomic)
            throw BenchError("会话证据不完整（\(complaints.joined(separator: "，"))）")
        }
        return result
    }

    private func checkpoint(_ name: String) throws -> Checkpoint {
        Checkpoint(name: name, usage: try ProcessSample.read(), audioSeconds: duration,
                   panelVisible: panel.visible, panelRequestedVisible: panel.requestedVisible,
                   captureCard: panel.captureCard, didCapture: panel.didCapture)
    }

    private func observe(_ snapshot: SessionSnapshot) {
        duration = snapshot.duration
        if snapshot.engine == .ready, readyAt == nil { readyAt = monotonicSeconds() }
        let panelText = panel.apply(snapshot)
        guard snapshot.phase == .recording else { return }
        let at = monotonicSeconds()
        if snapshot.preview != lastControllerText {
            lastControllerText = snapshot.preview
            controllerChanges.append(.init(at: at, characters: snapshot.preview.count, panelVisible: panel.visible))
        }
        if panel.visible, panelText != lastPanelText {
            lastPanelText = panelText
            panelChanges.append(.init(at: at, characters: panelText.count, panelVisible: true))
        }
    }

    private func waitForTerminal() async throws -> Checkpoint {
        if let terminal { return try terminal.get() }
        let timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(40)) } catch { return }
            self?.complete(.failure(BenchError("等待会话送达超时")))
        }
        defer { timeout.cancel() }
        return try await withCheckedThrowingContinuation { terminalWaiter = $0 }
    }

    private func handleEvent(_ event: SessionEvent) {
        switch event {
        case .delivered(.inserted):
            complete(Result { try checkpoint("delivered") })
            panel.delivered()
        case let .failed(failure):
            complete(.failure(BenchError("会话失败：\(failure.kind)")))
        default:
            complete(.failure(BenchError("会话未成功送达")))
        }
    }

    private func complete(_ result: Result<Checkpoint, Error>) {
        guard terminal == nil else { return }
        terminal = result
        terminalWaiter?.resume(with: result)
        terminalWaiter = nil
    }
}

@main
struct CyanoEnergyHost {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task {
            do {
                let args = try Arguments(Array(CommandLine.arguments.dropFirst()))
                let speech = try await Task.detached {
                    try TimedSpeech(directory: args.samples, fixture: args.fixture)
                }.value
                let measurement = try EnergyMeasurement(args: args, speech: speech)
                let report = try await measurement.run()
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                let output = try encoder.encode(report)
                try output.write(to: args.report, options: .atomic)
                exit(EXIT_SUCCESS)
            } catch {
                let reason = (error as? BenchError)?.description ?? String(reflecting: type(of: error))
                FileHandle.standardError.write(Data((reason + "\n").utf8))
                exit(EXIT_FAILURE)
            }
        }
        app.run()
    }
}
