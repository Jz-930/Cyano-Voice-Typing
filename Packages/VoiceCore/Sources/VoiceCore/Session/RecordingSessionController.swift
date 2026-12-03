import Foundation
import Observation

/// 录音会话控制器：把音频来源、识别引擎、文本后处理、文字送达串成一次"说话 → 预览 → 输入"。
///
/// 行为约定（继承自旧项目，界面可以重做，行为不能丢）：
/// - `start()` 立即开始录音；模型没就绪就在后台加载，录音先存着，就绪后补送，不丢开头。
/// - 录音期间定时用同一个引擎重识别已录部分，更新 `previewText`；预览只显示，不送到目标应用。
/// - `stop()` 立刻进入 `.finishing`（界面显示"正在处理"），继续采集 `tailDuration` 秒尾音，尾音计入最终识别。
/// - 最终文字只送达一次；送达前 `cancel()` 可取消，取消后迟到的结果不影响下一次录音（会话代次隔离）。
/// - 识别失败、麦克风中断、送达失败时保留录音或文字，`retry()` 直接重试，不用重说。
///
/// 在主线程上使用，属性可以直接给 SwiftUI 绑定。耗时的事都在引擎和音频来源各自的 actor 上做。
@MainActor
@Observable
public final class RecordingSessionController {
    // MARK: 给界面看的状态

    public private(set) var phase: SessionPhase = .idle
    /// 预览文字，已经过后处理。
    public private(set) var previewText = ""
    /// 引擎状态的最近一次快照。
    public private(set) var engineState: EngineState = .unloaded
    /// 最近一块音频的电平，0...1。
    public private(set) var audioLevel: Float = 0
    /// 本次会话已录的时长（秒），含尾音。下一次 `start()` 前保持不变。
    public private(set) var recordedDuration: TimeInterval = 0
    /// 最近一次送达的文字。
    public private(set) var lastDeliveredText: String?

    /// 会话结束时的回调。
    @ObservationIgnored public var onEvent: (@MainActor (SessionEvent) -> Void)?

    public var settings: VoiceSettings {
        didSet {
            if !fixedProcessor { processor = TextPostProcessor(settings: settings.textProcessing) }
        }
    }

    public private(set) var engine: any SpeechEngine

    // MARK: 内部

    @ObservationIgnored private let audioSource: any AudioSource
    @ObservationIgnored private let delivery: any TextDelivering
    @ObservationIgnored private var processor: any TextPostProcessing
    @ObservationIgnored private let fixedProcessor: Bool

    /// 会话代次。开始、取消、重试都加一，迟到的回调凭它丢弃。
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var audio: [Float] = []
    /// 送达失败时保留的文字。
    @ObservationIgnored private var pendingText: String?
    @ObservationIgnored private var captureTask: Task<Void, Never>?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var finishTask: Task<Void, Never>?
    @ObservationIgnored private var engineTask: Task<Void, Never>?
    @ObservationIgnored private var idleTask: Task<Void, Never>?
    /// 音频来源的开关操作串成一条链，保证"取消后马上开始"时旧的 stop 不会关掉新的录音。
    @ObservationIgnored private var lastSourceOperation: Task<Void, Never>?

    /// - Parameters:
    ///   - postProcessor: 不传时按 `settings.textProcessing` 用默认后处理，设置变化时跟着变；传了就固定用它。
    public init(engine: any SpeechEngine, audioSource: any AudioSource, delivery: any TextDelivering,
                settings: VoiceSettings = .default, postProcessor: (any TextPostProcessing)? = nil) {
        self.engine = engine
        self.audioSource = audioSource
        self.delivery = delivery
        self.settings = settings
        processor = postProcessor ?? TextPostProcessor(settings: settings.textProcessing)
        fixedProcessor = postProcessor != nil
    }

    // MARK: 操作

    /// 按一下开始、再按一下结束；失败状态下按一下开始新的录音（旧录音丢弃）。
    public func toggle() {
        if phase == .recording { stop() } else { start() }
    }

    /// 开始录音。只在空闲或失败状态下有效。
    public func start() {
        switch phase {
        case .idle, .failed: break
        default: return
        }
        generation += 1
        let current = generation
        resetSessionData()
        idleTask?.cancel()
        idleTask = nil
        phase = .recording
        prepareEngine()
        let pendingSourceOperation = lastSourceOperation
        captureTask = Task { await self.capture(generation: current, after: pendingSourceOperation) }
        if settings.session.previewEnabled {
            previewTask = Task { await self.previewLoop(generation: current) }
        }
    }

    /// 结束录音：继续收尾音，然后出最终结果并送达。
    public func stop() {
        guard phase == .recording else { return }
        phase = .finishing
        let current = generation
        finishTask = Task { await self.finish(generation: current) }
    }

    /// 取消当前会话，丢弃录音和结果。送达阶段不能取消，返回 false。
    @discardableResult
    public func cancel() -> Bool {
        guard phase.isCancellable else { return false }
        generation += 1
        stopAllTasks()
        stopSource()
        resetSessionData()
        phase = .idle
        onEvent?(.cancelled)
        scheduleIdleUnload()
        return true
    }

    /// 失败后重试：用保留的录音重新识别，或把保留的文字重新送达。
    public func retry() {
        guard case let .failed(failure) = phase, failure.canRetry else { return }
        generation += 1
        let current = generation
        finishTask = Task {
            if let text = self.pendingText {
                await self.deliver(text, generation: current)
            } else {
                await self.recognizeAndDeliver(generation: current)
            }
        }
    }

    /// 在后台准备引擎（可提前调用，比如应用启动或快捷键按下时）。重复调用无副作用。
    public func prepareEngine() {
        guard engineTask == nil else { return }
        let engine = engine
        engineTask = Task {
            if await engine.state != .ready { self.engineState = .loading }
            try? await engine.prepare()
            self.engineState = await engine.state
            self.engineTask = nil
        }
    }

    /// 释放引擎内存。只在空闲时有效。
    public func unloadEngine() async {
        guard phase == .idle else { return }
        await engine.unload()
        engineState = await engine.state
    }

    /// 换引擎（例如在主力与轻量模型之间切换）。只在空闲时有效，旧引擎会被释放。
    public func replaceEngine(_ newEngine: any SpeechEngine) async {
        guard phase == .idle else { return }
        engineTask?.cancel()
        engineTask = nil
        await engine.unload()
        engine = newEngine
        engineState = await newEngine.state
    }

    // MARK: 流程

    private func capture(generation current: Int, after pending: Task<Void, Never>?) async {
        await pending?.value
        let stream: AsyncThrowingStream<AudioChunk, Error>
        do {
            stream = try await audioSource.start()
        } catch {
            guard generation == current else { return }
            fail(.init(kind: .audioStart, message: error.localizedDescription, canRetry: false))
            return
        }
        guard generation == current else {
            stopSource()
            return
        }
        do {
            for try await chunk in stream {
                guard generation == current else { return }
                audio += chunk.samples
                audioLevel = chunk.level
                recordedDuration = SpeechAudio.duration(ofSampleCount: audio.count)
            }
        } catch {
            guard generation == current else { return }
            // 收尾音阶段断开：已有的录音照常出结果。录音阶段断开：保留录音，等用户重试。
            if phase == .recording {
                fail(.init(kind: .audioInterrupted, message: error.localizedDescription, canRetry: !audio.isEmpty))
            }
        }
        audioLevel = 0
    }

    private func previewLoop(generation current: Int) async {
        while generation == current, phase == .recording {
            try? await Task.sleep(for: .seconds(settings.session.previewInterval))
            guard !Task.isCancelled, generation == current, phase == .recording else { return }
            guard recordedDuration >= settings.session.minimumPreviewAudio,
                  await engine.state == .ready else { continue }
            let request = TranscriptionRequest(samples: audio, language: settings.language,
                                               vocabulary: settings.vocabulary, purpose: .preview)
            do {
                let result = try await engine.transcribe(request)
                guard generation == current, phase == .recording else { return }
                previewText = processor.process(result.text)
            } catch is CancellationError {
                return
            } catch {
                // 预览失败不影响录音，下一轮再试。
                // TODO(实现方): 连续失败时记日志，必要时停掉预览。
            }
        }
    }

    private func finish(generation current: Int) async {
        try? await Task.sleep(for: .seconds(settings.session.tailDuration))
        guard generation == current else { return }
        previewTask?.cancel()
        previewTask = nil
        await stopSource().value
        await captureTask?.value
        captureTask = nil
        guard generation == current, phase == .finishing else { return }
        await recognizeAndDeliver(generation: current)
    }

    private func recognizeAndDeliver(generation current: Int) async {
        phase = .transcribing
        let samples = audio
        guard !samples.isEmpty else {
            endSession(.emptyResult)
            return
        }
        do {
            if await engine.state != .ready { engineState = .loading }
            try await engine.prepare()
            engineState = await engine.state
            guard generation == current else { return }
            let result = try await engine.transcribe(
                TranscriptionRequest(samples: samples, language: settings.language,
                                     vocabulary: settings.vocabulary, purpose: .final))
            guard generation == current else { return }
            await deliver(processor.process(result.text), generation: current)
        } catch is CancellationError {
            return
        } catch {
            guard generation == current else { return }
            engineState = await engine.state
            let kind: SessionFailure.Kind = switch error as? EngineError {
            case .loadFailed, .modelNotInstalled: .engineLoad
            default: .recognition
            }
            fail(.init(kind: kind, message: error.localizedDescription, canRetry: true))
        }
    }

    private func deliver(_ text: String, generation current: Int) async {
        guard !text.isEmpty else {
            endSession(.emptyResult)
            return
        }
        phase = .delivering
        pendingText = text
        do {
            let method = try await delivery.deliver(text)
            guard generation == current else { return }
            lastDeliveredText = text
            endSession(.delivered(text, method))
        } catch {
            guard generation == current else { return }
            fail(.init(kind: .delivery, message: error.localizedDescription, canRetry: true))
        }
    }

    // MARK: 工具

    private func fail(_ failure: SessionFailure) {
        previewTask?.cancel()
        previewTask = nil
        stopSource()
        phase = .failed(failure)
        onEvent?(.failed(failure))
    }

    private func endSession(_ event: SessionEvent) {
        audio = []
        pendingText = nil
        previewText = ""
        phase = .idle
        onEvent?(event)
        scheduleIdleUnload()
    }

    private func resetSessionData() {
        audio = []
        pendingText = nil
        previewText = ""
        audioLevel = 0
        recordedDuration = 0
    }

    private func stopAllTasks() {
        captureTask?.cancel()
        previewTask?.cancel()
        finishTask?.cancel()
        captureTask = nil
        previewTask = nil
        finishTask = nil
    }

    @discardableResult
    private func stopSource() -> Task<Void, Never> {
        let previous = lastSourceOperation
        let source = audioSource
        let operation = Task {
            await previous?.value
            await source.stop()
        }
        lastSourceOperation = operation
        return operation
    }

    private func scheduleIdleUnload() {
        idleTask?.cancel()
        guard let delay = settings.session.idleUnloadAfter else { return }
        // TODO(实现方): 闲置释放的时长和策略待实测（卸载、重载耗时和内存），可能改成按内存压力释放。
        idleTask = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, self.phase == .idle else { return }
            await self.unloadEngine()
        }
    }
}
