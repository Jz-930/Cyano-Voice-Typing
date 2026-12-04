import Foundation
import Observation
import OSLog

/// 录音会话控制器：把音频来源、识别引擎、文本后处理、文字送达串成一次"说话 → 预览 → 输入"。
///
/// 行为约定（继承自旧项目，界面可以重做，行为不能丢）：
/// - `start()` 立即开始录音；模型没就绪就在后台加载，录音先存着，就绪后补送，不丢开头。
/// - 录音期间按新音频活动安排同一引擎预览已录部分，更新 `previewText`；预览只显示，不送到目标应用。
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
    /// 本次会话的预览开关。开始时取当前设置，会话结束后清空。
    public private(set) var activePreviewEnabled: Bool?
    /// 收到首块非空 PCM 后为真，音频流结束后复位。静音也是有效 PCM。
    public private(set) var isCapturingAudio = false
    /// 预览文字，已经过后处理。
    public private(set) var previewText = ""
    /// 引擎状态的最近一次快照。
    public private(set) var engineState: EngineState = .unloaded
    /// 最近一块音频的电平，0...1。
    public private(set) var audioLevel: Float = 0
    /// 本次会话已录的时长（秒），含尾音。下一次 `start()` 前保持不变。
    public private(set) var recordedDuration: TimeInterval = 0

    /// 会话结束时的回调。
    @ObservationIgnored public var onEvent: (@MainActor (SessionEvent) -> Void)?

    public var settings: VoiceSettings {
        didSet {
            if !fixedProcessor { processor = TextPostProcessor(settings: settings.textProcessing) }
            if oldValue.session.idleUnloadAfter != settings.session.idleUnloadAfter, canReleaseEngine {
                scheduleIdleUnload()
            }
            if phase == .recording, previewContext != nil,
               oldValue.language != settings.language || oldValue.vocabulary != settings.vocabulary {
                discardPreview()
                previewContext = PreviewTranscriptionContext()
            }
        }
    }

    public private(set) var engine: any SpeechEngine

    // MARK: 内部

    @ObservationIgnored private let audioSource: any AudioSource
    @ObservationIgnored private let delivery: any TextDelivering
    @ObservationIgnored private var processor: any TextPostProcessing
    @ObservationIgnored private let fixedProcessor: Bool
    @ObservationIgnored private let retryRetention: Duration
    @ObservationIgnored private let continuousPreviewInterval: Double?
    @ObservationIgnored private var isShutDown = false

    /// 会话代次。开始、取消、重试都加一，迟到的回调凭它丢弃。
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var audio: [Float] = []
    /// 送达失败时保留的文字。
    @ObservationIgnored private var pendingText: String?
    @ObservationIgnored private var captureTask: Task<Void, Never>?
    private static let previewLog = Logger(subsystem: "com.cyano.voicetyping", category: "preview")
    @ObservationIgnored private var previewContext: PreviewTranscriptionContext?
    @ObservationIgnored private var previewActivity: PreviewActivity?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var scheduledPreview: ContinuousClock.Instant?
    @ObservationIgnored private var previewPace: (last: ContinuousClock.Instant, next: ContinuousClock.Instant)?
    @ObservationIgnored private var previewFailures = 0
    @ObservationIgnored private var finishTask: Task<Void, Never>?
    @ObservationIgnored private var engineTask: Task<Void, Never>?
    @ObservationIgnored private var engineTransition: Task<Void, Never>?
    @ObservationIgnored private var engineRevision = 0
    @ObservationIgnored private var unloadingEngineRevision: Int?
    @ObservationIgnored private var idleTask: Task<Void, Never>?
    @ObservationIgnored private var memoryPressureSource: (any DispatchSourceMemoryPressure)?
    @ObservationIgnored private var releaseForMemoryPressure = false

    private var canReleaseEngine: Bool {
        if case .failed = phase { return true }
        return phase == .idle
    }
    @ObservationIgnored private var retryExpiryTask: Task<Void, Never>?
    @ObservationIgnored private var retryDeadline: ContinuousClock.Instant?
    @ObservationIgnored private var retryFailure: SessionFailure?
    @ObservationIgnored private var deliveryInFlight = false
    /// 音频来源的开关操作串成一条链，保证"取消后马上开始"时旧的 stop 不会关掉新的录音。
    @ObservationIgnored private var lastSourceOperation: Task<Void, Never>?

    /// - Parameters:
    ///   - postProcessor: 不传时按 `settings.textProcessing` 用默认后处理，设置变化时跟着变；传了就固定用它。
    ///   - continuousPreviewInterval: 持续说话时的实验节奏（秒）。不传时沿用会话预览间隔。
    public init(engine: any SpeechEngine, audioSource: any AudioSource, delivery: any TextDelivering,
                settings: VoiceSettings = .default, postProcessor: (any TextPostProcessing)? = nil,
                retryRetention: Duration = .seconds(60), continuousPreviewInterval: Double? = nil) {
        self.engine = engine
        self.audioSource = audioSource
        self.delivery = delivery
        self.settings = settings
        processor = postProcessor ?? TextPostProcessor(settings: settings.textProcessing)
        fixedProcessor = postProcessor != nil
        self.retryRetention = retryRetention
        self.continuousPreviewInterval = continuousPreviewInterval.flatMap {
            $0.isFinite && $0 > 0 ? $0 : nil
        }
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical],
                                                               queue: .global(qos: .utility))
        pressure.setEventHandler { @Sendable [weak self] in
            Task { @MainActor in self?.handleMemoryPressure() }
        }
        memoryPressureSource = pressure
        pressure.activate()
    }

    // MARK: 操作

    /// 按一下开始、再按一下结束；失败状态下按一下开始新的录音（旧录音丢弃）。
    public func toggle() {
        if phase == .recording { stop() } else { start() }
    }

    /// 开始录音。只在空闲或失败状态下有效。
    public func start() {
        guard !isShutDown else { return }
        switch phase {
        case .idle, .failed: break
        default: return
        }
        generation += 1
        let current = generation
        resetSessionData()
        idleTask?.cancel()
        idleTask = nil
        activePreviewEnabled = settings.session.previewEnabled
        phase = .recording
        prepareEngine()
        let sourceStart = startSource(generation: current)
        captureTask = Task { await self.capture(generation: current, starting: sourceStart) }
        if activePreviewEnabled == true {
            previewContext = PreviewTranscriptionContext()
            previewActivity = PreviewActivity()
            let now = ContinuousClock.now
            previewPace = (now, now + previewCadence(for: nil))
            schedulePreview()
        }
    }

    /// 结束录音：继续收尾音，然后出最终结果并送达。
    public func stop() {
        guard phase == .recording else { return }
        phase = .finishing
        stopPreview()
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
        scheduleIdleUnload()
        onEvent?(.cancelled)
        return true
    }

    /// 失败后重试：用保留的录音重新识别，或把保留的文字重新送达。
    public func retry() {
        guard case let .failed(failure) = phase, failure.canRetry, !expireRetryIfNeeded() else { return }
        generation += 1
        let current = generation
        idleTask?.cancel()
        idleTask = nil
        phase = pendingText == nil ? .transcribing : .delivering
        finishTask = Task {
            guard self.generation == current else { return }
            if let text = self.pendingText {
                await self.deliver(text, generation: current)
            } else {
                await self.recognizeAndDeliver(generation: current)
            }
        }
    }

    /// 应用退出时同步丢弃会话内容；关闭设备在音频来源上异步完成。
    public func shutdown() {
        guard !isShutDown else { return }
        isShutDown = true
        generation += 1
        stopAllTasks()
        stopSource()
        invalidateEnginePreparation()
        idleTask?.cancel()
        idleTask = nil
        memoryPressureSource?.cancel()
        memoryPressureSource = nil
        resetSessionData()
        phase = .idle
        onEvent = nil
    }

    /// 在后台准备引擎。待旧引擎关闭后再加载，录音可同时开始。
    public func prepareEngine() {
        guard !isShutDown, engineTask == nil else { return }
        let engine = engine
        let revision = engineRevision
        let transition = engineTransition
        engineTask = Task { [weak self] in
            await transition?.value
            guard let self, self.engineIsCurrent(revision) else { return }
            defer {
                if self.engineRevision == revision {
                    self.engineTask = nil
                    if self.canReleaseEngine, self.engineState == .ready, self.idleTask == nil {
                        self.scheduleIdleUnload()
                    }
                }
            }
            let before = await engine.state
            guard self.engineIsCurrent(revision) else { return }
            if before != .ready {
                self.engineState = .loading
                try? await engine.prepare()
            }
            let after = await engine.state
            guard self.engineIsCurrent(revision) else { return }
            self.engineState = after
            self.schedulePreview()
        }
    }

    /// 空闲或失败待重试时可释放模型。重试的录音和文字独立于模型保留。
    public func unloadEngine() async {
        if let transition = engineTransition {
            let revision = engineRevision
            let alreadyUnloading = unloadingEngineRevision == revision
            await transition.value
            guard !alreadyUnloading, engineRevision == revision else { return }
        }
        guard !isShutDown, !Task.isCancelled, canReleaseEngine, engineTransition == nil else { return }
        releaseForMemoryPressure = false
        let engine = engine
        invalidateEnginePreparation()
        let revision = engineRevision
        let transition = Task { [weak self] in
            await engine.unload()
            let state = await engine.state
            guard let self, self.engineIsCurrent(revision) else { return }
            self.engineState = state
            self.engineTransition = nil
            self.unloadingEngineRevision = nil
            if self.canReleaseEngine { self.releaseForMemoryPressure = false }
        }
        unloadingEngineRevision = revision
        engineTransition = transition
        await transition.value
    }

    /// 空闲时选择新模型。选择同步生效，后台关闭旧引擎；随后的录音先采集、再等新模型。
    public func replaceEngine(_ newEngine: any SpeechEngine) async {
        guard !isShutDown, phase == .idle, engine !== newEngine else { return }
        let previous = engine
        let previousTransition = engineTransition
        invalidateEnginePreparation()
        let revision = engineRevision
        idleTask?.cancel()
        idleTask = nil
        engine = newEngine
        engineState = .unloaded
        let transition = Task { [weak self] in
            await previousTransition?.value
            await previous.unload()
            let state = await newEngine.state
            guard let self, self.engineIsCurrent(revision) else { return }
            self.engineState = state
            self.engineTransition = nil
            if self.canReleaseEngine, state == .ready || self.releaseForMemoryPressure { self.scheduleIdleUnload() }
        }
        engineTransition = transition
        await transition.value
    }

    private func engineIsCurrent(_ revision: Int) -> Bool {
        !isShutDown && !Task.isCancelled && engineRevision == revision
    }

    private func invalidateEnginePreparation() {
        engineRevision += 1
        engineTask?.cancel()
        engineTask = nil
    }

    // MARK: 流程

    private func capture(generation current: Int,
                         starting startup: Task<AsyncThrowingStream<AudioChunk, Error>, Error>) async {
        let stream: AsyncThrowingStream<AudioChunk, Error>
        do {
            stream = try await startup.value
        } catch {
            guard generation == current else { return }
            let reason = (error as? AudioSourceError)?.reason
            let message = reason == .permissionDenied ? "没有麦克风权限" : "麦克风不可用"
            fail(.init(kind: .audioStart, message: message, canRetry: false, audioReason: reason))
            return
        }
        guard generation == current else { return }
        defer {
            if generation == current {
                isCapturingAudio = false
                audioLevel = 0
            }
        }
        do {
            for try await chunk in stream {
                guard generation == current else { return }
                guard !chunk.samples.isEmpty else { continue }
                audio += chunk.samples
                if !isCapturingAudio { isCapturingAudio = true }
                audioLevel = chunk.level
                recordedDuration = SpeechAudio.duration(ofSampleCount: audio.count)
                previewActivity?.append(chunk.samples)
                schedulePreview()
            }
        } catch {
            guard generation == current else { return }
            if phase == .recording || phase == .finishing {
                fail(.init(kind: .audioInterrupted, message: "录音中断", canRetry: !audio.isEmpty,
                           audioReason: (error as? AudioSourceError)?.reason))
            }
        }
    }

    private func schedulePreview() {
        guard let pace = previewPace, phase == .recording,
              previewTask == nil || scheduledPreview != nil else { return }

        let pending = previewActivity?.pending
        let pacedDeadline = pending == nil || pending == .speech
            ? pace.next
            : min(pace.next, pace.last + previewCadence(for: pending))
        let now = ContinuousClock.now
        // 短停顿沿用普通拍点，长停顿后首个活动块立即安排预览。
        let earlyResume = pending == .resumedAfterLongPause && canTranscribePreview
        let deadline = earlyResume ? min(now, scheduledPreview ?? now) : pacedDeadline
        if scheduledPreview == deadline { return }

        previewTask?.cancel()
        scheduledPreview = deadline
        let current = generation
        previewTask = Task { [weak self] in
            try? await ContinuousClock().sleep(until: deadline)
            guard !Task.isCancelled, let self, self.generation == current, self.phase == .recording else { return }
            self.scheduledPreview = nil
            await self.runPreview(generation: current, earlyResume: earlyResume)
        }
    }

    private func previewCadence(for request: PreviewActivity.Request?) -> Duration {
        let ordinary = settings.session.previewInterval
        let interval = request == .speech ? (continuousPreviewInterval ?? ordinary) : ordinary
        let delay = interval.isFinite && interval > 0 ? interval : SessionSettings.default.previewInterval
        return .seconds(delay)
    }

    private var canTranscribePreview: Bool {
        engineTransition == nil && engineState == .ready && recordedDuration >= settings.session.minimumPreviewAudio
    }

    private func runPreview(generation current: Int, earlyResume: Bool) async {
        defer {
            if !Task.isCancelled, generation == current, phase == .recording {
                if earlyResume, let pace = previewPace {
                    let now = ContinuousClock.now
                    let interval = pace.last.duration(to: pace.next)
                    if pace.next <= now, interval > .zero {
                        // 略过抢先识别占用的普通拍点，下一拍继续沿用原有相位。
                        let skipped = (pace.next.duration(to: now) / interval).rounded(.down) + 1
                        let next = pace.next + interval * skipped
                        previewPace = (next - interval, next)
                    }
                }
                previewTask = nil
                schedulePreview()
            }
        }

        let pending = canTranscribePreview ? previewActivity?.pending : nil
        if !earlyResume {
            // 每个普通拍点按 0.1.1 的方式推进，即使当前安静或模型尚未就绪。
            let now = ContinuousClock.now
            previewPace = (now, now + previewCadence(for: pending))
        }
        guard let context = previewContext, pending != nil else { return }
        previewActivity?.consumeRequest(through: audio.count)
        let request = TranscriptionRequest(samples: audio, language: settings.language,
                                           vocabulary: settings.vocabulary, purpose: .preview, previewContext: context)
        do {
            let result = try await engine.transcribe(request)
            guard previewIsCurrent(current, context: context) else { return }
            previewText = processor.process(result.text)
            previewFailures = 0
        } catch is CancellationError {
            return
        } catch {
            guard previewIsCurrent(current, context: context) else { return }
            previewFailures += 1
            if previewFailures == 3 {
                Self.previewLog.notice("连续三次预览失败，会话继续录音")
                stopPreview()
            }
        }
    }

    private func previewIsCurrent(_ current: Int, context: PreviewTranscriptionContext) -> Bool {
        !Task.isCancelled && generation == current && phase == .recording && previewContext === context
    }

    private func finish(generation current: Int) async {
        try? await Task.sleep(for: .seconds(settings.session.tailDuration))
        guard !Task.isCancelled, generation == current, phase == .finishing else { return }
        let capture = captureTask
        await stopSource().value
        await capture?.value
        guard !Task.isCancelled, generation == current, phase == .finishing else { return }
        captureTask = nil
        await recognizeAndDeliver(generation: current)
    }

    private func recognizeAndDeliver(generation current: Int) async {
        phase = .transcribing
        var samples = audio
        guard !samples.isEmpty else {
            endSession(.emptyResult)
            return
        }
        let engine = engine
        let revision = engineRevision
        do {
            await engineTransition?.value
            guard generation == current, engineIsCurrent(revision) else { return }
            let before = await engine.state
            guard generation == current, engineIsCurrent(revision) else { return }
            if before != .ready { engineState = .loading }
            try await engine.prepare()
            let after = await engine.state
            guard generation == current, engineIsCurrent(revision), !expireRetryIfNeeded() else { return }
            engineState = after
            let result = try await engine.transcribe(
                TranscriptionRequest(samples: samples, language: settings.language,
                                     vocabulary: settings.vocabulary, purpose: .final))
            samples = []
            guard generation == current, !expireRetryIfNeeded() else { return }
            await deliver(processor.process(result.text), generation: current)
        } catch is CancellationError {
            return
        } catch {
            let state = await engine.state
            guard generation == current, engineIsCurrent(revision) else { return }
            engineState = state
            let kind: SessionFailure.Kind = switch error as? EngineError {
            case .loadFailed, .modelNotInstalled: .engineLoad
            default: .recognition
            }
            let message = kind == .engineLoad ? "识别模型加载失败" : "识别失败"
            fail(.init(kind: kind, message: message, canRetry: true))
        }
    }

    private func deliver(_ text: String, generation current: Int) async {
        guard generation == current, !expireRetryIfNeeded() else { return }
        guard !text.isEmpty else {
            endSession(.emptyResult)
            return
        }
        audio = []
        previewText = ""
        pendingText = nil
        phase = .delivering
        deliveryInFlight = true
        do {
            let method = try await delivery.deliver(text)
            guard generation == current else { return }
            deliveryInFlight = false
            endSession(.delivered(method))
        } catch {
            guard generation == current else { return }
            deliveryInFlight = false
            let canRetry = !retryDeadlineHasPassed
            if canRetry { pendingText = text }
            fail(.init(kind: .delivery, message: "文字送达失败", canRetry: canRetry))
        }
    }

    // MARK: 工具

    private var retryDeadlineHasPassed: Bool {
        retryDeadline.map { ContinuousClock.now >= $0 } ?? false
    }

    private func expireRetryIfNeeded() -> Bool {
        guard retryDeadlineHasPassed, let deadline = retryDeadline else { return false }
        expireRetry(at: deadline)
        return true
    }

    private func expireRetry(at deadline: ContinuousClock.Instant) {
        // 送达已实际开始时由它返回结果。若收到失败，原期限仍阻止再次保留正文。
        guard retryDeadline == deadline, var failure = retryFailure, !deliveryInFlight else { return }
        let wasActive = !canReleaseEngine
        generation += 1
        stopAllTasks()
        resetSessionData()
        failure.canRetry = false
        phase = .failed(failure)
        if wasActive { scheduleIdleUnload() }
        onEvent?(.failed(failure))
    }

    private func fail(_ failure: SessionFailure) {
        stopAllTasks()
        stopSource()
        previewText = ""
        audioLevel = 0
        activePreviewEnabled = nil
        var failure = failure
        if failure.canRetry, !retryDeadlineHasPassed {
            retryFailure = failure
            if retryDeadline == nil {
                let deadline = ContinuousClock.now + retryRetention
                retryDeadline = deadline
                retryExpiryTask = Task { [weak self] in
                    try? await ContinuousClock().sleep(until: deadline)
                    guard !Task.isCancelled else { return }
                    self?.expireRetry(at: deadline)
                }
            }
        } else {
            failure.canRetry = false
            resetSessionData()
        }
        phase = .failed(failure)
        scheduleIdleUnload()
        onEvent?(.failed(failure))
    }

    private func endSession(_ event: SessionEvent) {
        audio = []
        pendingText = nil
        previewText = ""
        deliveryInFlight = false
        clearRetryExpiry()
        finishTask = nil
        activePreviewEnabled = nil
        phase = .idle
        scheduleIdleUnload()
        onEvent?(event)
    }

    private func resetSessionData() {
        clearRetryExpiry()
        deliveryInFlight = false
        audio = []
        pendingText = nil
        previewText = ""
        audioLevel = 0
        activePreviewEnabled = nil
        recordedDuration = 0
    }

    private func clearRetryExpiry() {
        retryExpiryTask?.cancel()
        retryExpiryTask = nil
        retryDeadline = nil
        retryFailure = nil
    }

    private func discardPreview() {
        previewContext?.discard()
        previewContext = nil
    }

    private func stopPreview() {
        previewTask?.cancel()
        previewTask = nil
        scheduledPreview = nil
        previewPace = nil
        previewFailures = 0
        previewActivity = nil
        discardPreview()
    }

    private func stopAllTasks() {
        stopPreview()
        isCapturingAudio = false
        captureTask?.cancel()
        finishTask?.cancel()
        captureTask = nil
        finishTask = nil
    }

    private func startSource(generation current: Int) -> Task<AsyncThrowingStream<AudioChunk, Error>, Error> {
        let previous = lastSourceOperation
        let startup = Task {
            await previous?.value
            guard generation == current else { throw CancellationError() }
            return try await audioSource.start()
        }
        lastSourceOperation = Task { _ = try? await startup.value }
        return startup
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

    func handleMemoryPressure() {
        guard !isShutDown else { return }
        releaseForMemoryPressure = true
        if canReleaseEngine { scheduleIdleUnload() }
    }

    private func scheduleIdleUnload() {
        idleTask?.cancel()
        idleTask = nil
        guard !isShutDown, canReleaseEngine else { return }
        let delay = releaseForMemoryPressure ? 0 : settings.session.idleUnloadAfter
        guard let delay, delay.isFinite, delay >= 0 else { return }
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, self.canReleaseEngine else { return }
            await self.unloadEngine()
            if !Task.isCancelled { self.idleTask = nil }
        }
    }
}
