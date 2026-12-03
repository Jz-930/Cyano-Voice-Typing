import AppKit
import Observation
import os
import SystemKit
import VoiceCore
import VoiceEngines

/// 应用外壳：持有各模块，把快捷键、录音会话、浮窗、文字输入串起来。
///
/// - 快捷键 → `RecordingSessionController` 的 `toggle()` / `start()` / `stop()`，Esc → `cancel()`。
/// - 会话状态（阶段、预览、引擎、电平）→ `PanelModel` → 浮窗内容（`PanelContentFactory`）。
/// - 最终文字 → `SystemKitTextDelivery` → SystemKit 的 `TextInserter`。
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    /// 菜单里可选的快捷键预设。录制任意快捷键、调次数和时长的设置界面由界面线做。
    static let hotkeyPresets: [(title: String, config: HotkeyConfiguration)] = [
        ("连按两次右 ⌘（默认）", .default),
        ("连按两次右 ⇧", HotkeyConfiguration(combo: .optionSpace, multiTap: MultiTapTrigger(key: .rightShift, count: 2))),
        ("连按三次右 ⌥", HotkeyConfiguration(combo: .optionSpace, multiTap: MultiTapTrigger(key: .rightOption, count: 3))),
        ("长按 fn 说话", HotkeyConfiguration(combo: .optionSpace, hold: HoldTrigger(key: .function))),
        ("连按两次右 ⌘ + 长按右 ⌘", HotkeyConfiguration(combo: .optionSpace,
                                                   multiTap: MultiTapTrigger(key: .rightCommand, count: 2),
                                                   hold: HoldTrigger(key: .rightCommand))),
        ("只用 ⌥Space（不需要输入监控）", HotkeyConfiguration(combo: .optionSpace)),
    ]

    private(set) var permissions: PermissionSnapshot
    private(set) var plan: CapabilityPlan

    private(set) var hotkeyConfig: HotkeyConfiguration
    private(set) var hotkeyError: String?
    private(set) var lastHotkeyAction: String?
    private(set) var lastDebugResult: String?
    /// 各引擎的模型是否已装好（后台检查）。
    private(set) var modelInstalled: [EngineChoice: Bool] = [:]
    /// 浮窗位置：跟随光标（默认）或固定在屏幕底部。
    private(set) var panelPosition: PanelPositionPreference
    /// 最近一次取光标位置的结果，调试用。
    private(set) var lastCaretLookup: String?

    /// 录音会话。界面和菜单直接读它的 `phase` 等属性。
    let controller: RecordingSessionController

    @ObservationIgnored let hotkeys = HotkeyService()
    @ObservationIgnored let panel = FloatingPanelHost()
    @ObservationIgnored let inserter = TextInserter()
    @ObservationIgnored let panelModel = PanelModel()
    /// 浮窗内容的接入点：界面线做完 VoiceUI 后只换这一行。
    @ObservationIgnored private let panelFactory: PanelContentFactory = PlaceholderPanelFactory()
    @ObservationIgnored private let audio: SwitchableAudioSource
    @ObservationIgnored private let settingsStore = UserDefaultsSettingsStore()
    @ObservationIgnored private let deliveryPolicy = DeliveryPolicy()
    @ObservationIgnored private let permissionMonitor = PermissionMonitor()
    /// 送达/取消后短暂显示结果再隐藏浮窗的定时器。
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    /// 新会话开始时正在取光标位置：取完再显示浮窗，免得先出现在旧位置再跳过去。
    @ObservationIgnored private var placementTask: Task<Void, Never>?
    @ObservationIgnored private var observedPhase: SessionPhase = .idle
    /// 会话结束次数和最近一次结束事件，调试入口用来等一次会话跑完。
    @ObservationIgnored private var sessionEndCount = 0
    @ObservationIgnored private var lastSessionEvent: SessionEvent?
    /// 正在跑合成语音调试：这时日志里可以明文记预览（合成的句子，不是用户说的话）。
    @ObservationIgnored private var scriptedRunActive = false
    #if DEBUG
        @ObservationIgnored private var debugTriggers: DebugTriggers?
    #endif

    let log = Logger(subsystem: "com.cyano.voicetyping", category: "app")
    private let sessionLog = Logger(subsystem: "com.cyano.voicetyping", category: "session")

    private enum Keys {
        static let hotkeys = "hotkey.configuration"
        static let panelPosition = "panel.positionPreference"
    }

    var phase: SessionPhase { controller.phase }

    var menuBarSymbol: String {
        switch controller.phase {
        case .recording: "waveform.circle.fill"
        case .finishing, .transcribing, .delivering: "ellipsis.circle"
        case .failed: "exclamationmark.circle"
        case .idle: "waveform"
        }
    }

    private init() {
        let saved = UserDefaults.standard.data(forKey: Keys.hotkeys)
            .flatMap { try? JSONDecoder().decode(HotkeyConfiguration.self, from: $0) } ?? .default
        let snapshot = Permissions.snapshot()
        hotkeyConfig = saved
        permissions = snapshot
        panelPosition = UserDefaults.standard.string(forKey: Keys.panelPosition)
            .flatMap(PanelPositionPreference.init(rawValue:)) ?? .default
        plan = CapabilityPlan.evaluate(snapshot, hotkeys: saved)

        // TODO(实现方): 真实麦克风采集见 VoiceEngines 的 MicrophoneAudioSource；开始录音前按 plan.canRecord
        //   检查麦克风权限，未询问时先请求，被拒时提示去授权（CapabilityPlan 表格第一行）。
        audio = SwitchableAudioSource(live: MicrophoneAudioSource())
        let settings = settingsStore.load()
        let policy = deliveryPolicy
        let delivery = SystemKitTextDelivery(
            inserter: inserter,
            method: { policy.method },
            report: { policy.lastOutcome = $0 }
        )
        controller = RecordingSessionController(engine: EngineSetup.makeEngine(for: settings.engine),
                                                audioSource: audio, delivery: delivery, settings: settings)
        panelModel.modelName = controller.engine.model.displayName

        panel.setContent(panelFactory.makeContent(model: panelModel))
        controller.onEvent = { [weak self] in self?.sessionEnded($0) }
        observeSession()
        hotkeys.onAction = { [weak self] in self?.handleHotkey($0) }
        hotkeys.onEscape = { [weak self] in self?.controller.cancel() }
        permissionMonitor.onChange = { [weak self] in self?.permissionsChanged($0) }
        permissionMonitor.start()
        applyHotkeys(plan.effectiveHotkeys)
        refreshModelStatus()
        #if DEBUG
            debugTriggers = DebugTriggers(model: self)
        #endif
        log.notice("启动完成：快捷键=\(self.plan.effectiveHotkeys.summary, privacy: .public) 引擎=\(self.controller.engine.model.id, privacy: .public) 模型目录=\(EngineSetup.modelsRoot.path, privacy: .public) 麦克风=\(self.permissions.microphone.rawValue, privacy: .public) 辅助功能=\(self.permissions.accessibility.rawValue, privacy: .public) 输入监控=\(self.permissions.inputMonitoring.rawValue, privacy: .public)")
    }

    // MARK: - 权限

    func refreshPermissions() { permissionMonitor.refresh() }

    func request(_ kind: PermissionKind) {
        Task {
            _ = await Permissions.request(kind)
            permissionMonitor.refresh()
        }
    }

    private func permissionsChanged(_ snapshot: PermissionSnapshot) {
        permissions = snapshot
        let newPlan = CapabilityPlan.evaluate(snapshot, hotkeys: hotkeyConfig)
        let changed = newPlan.effectiveHotkeys != plan.effectiveHotkeys
        plan = newPlan
        if changed { applyHotkeys(newPlan.effectiveHotkeys) }
    }

    // MARK: - 快捷键

    /// 换一套快捷键。组合键注册失败时保留原设置并提示。
    func choose(_ config: HotkeyConfiguration) {
        let candidate = CapabilityPlan.evaluate(permissions, hotkeys: config)
        do {
            try hotkeys.apply(candidate.effectiveHotkeys)
            hotkeyConfig = config
            plan = candidate
            hotkeyError = degradedNotice(candidate)
            if let data = try? JSONEncoder().encode(config) { UserDefaults.standard.set(data, forKey: Keys.hotkeys) }
        } catch {
            hotkeyError = "“\(config.summary)”不可用：\(error.description)。仍使用 \(hotkeys.configuration?.summary ?? "无")"
            log.error("\(self.hotkeyError ?? "", privacy: .public)")
        }
    }

    private func applyHotkeys(_ config: HotkeyConfiguration) {
        do {
            let result = try hotkeys.apply(config)
            hotkeyError = result.modifierMonitoringUnavailable ? "连按/长按未启用：缺“输入监控”权限" : degradedNotice(plan)
        } catch {
            hotkeyError = "快捷键 \(config.summary) 注册失败：\(error.description)"
            log.error("\(self.hotkeyError ?? "", privacy: .public)")
        }
    }

    private func degradedNotice(_ plan: CapabilityPlan) -> String? {
        plan.hotkeysDegraded ? "连按/长按需要“输入监控”权限，暂时只能用 \(plan.effectiveHotkeys.combo?.displayString ?? "组合键")" : nil
    }

    private func handleHotkey(_ action: HotkeyAction) {
        lastHotkeyAction = "\(action) @ \(Date.now.formatted(date: .omitted, time: .standard))"
        log.notice("快捷键动作：\(String(describing: action), privacy: .public)，当前=\(String(describing: self.controller.phase), privacy: .public)")
        switch action {
        case .toggle:
            toggleSession()
        case .holdBegan:
            controller.start() // 只在空闲或失败时生效
        case .holdEnded:
            controller.stop() // 只在录音中生效
        case .holdCancelled:
            controller.cancel()
        }
    }

    /// 按一下开始、再按一下结束；处理中再按不打断（Esc 才取消）。
    func toggleSession() {
        switch controller.phase {
        case .finishing, .transcribing, .delivering: break
        default: controller.toggle()
        }
    }

    func cancelSession() { controller.cancel() }

    func retrySession() { controller.retry() }

    // MARK: - 引擎

    var engineChoice: EngineChoice { controller.settings.engine }

    /// 换引擎（主力 / 轻量 / 模拟）。只在空闲时生效；设置随之保存。
    func chooseEngine(_ choice: EngineChoice) {
        guard choice != controller.settings.engine, controller.phase == .idle else { return }
        var settings = controller.settings
        settings.engine = choice
        controller.settings = settings
        do { try settingsStore.save(settings) } catch {
            log.error("保存设置失败：\(error.localizedDescription, privacy: .public)")
        }
        let engine = EngineSetup.makeEngine(for: choice)
        panelModel.modelName = engine.model.displayName
        Task {
            await controller.replaceEngine(engine)
            log.notice("已切换引擎：\(engine.model.id, privacy: .public)")
        }
        // TODO(实现方): 录音中切换要等本次会话结束再换（现在直接忽略）；缺模型时提示下载（核心线《交给实现方的活》第 5、8 条）。
    }

    func refreshModelStatus() {
        Task {
            let status = await Task.detached(priority: .utility) {
                Dictionary(uniqueKeysWithValues: EngineSetup.choices.map { ($0.choice, EngineSetup.isInstalled($0.choice)) })
            }.value
            modelInstalled = status
        }
    }

    // MARK: - 会话状态 → 浮窗、Esc

    /// 会话状态的一份快照，用来观察变化。
    private struct SessionSnapshot: Equatable, Sendable {
        var phase: SessionPhase
        var preview: String
        var engine: EngineState
        var level: Float
        var duration: TimeInterval
    }

    private func observeSession() {
        let controller = controller
        let snapshots = Observations { @MainActor in
            SessionSnapshot(phase: controller.phase, preview: controller.previewText, engine: controller.engineState,
                            level: controller.audioLevel, duration: controller.recordedDuration)
        }
        Task { [weak self] in
            var last: SessionSnapshot?
            for await snapshot in snapshots {
                guard let self else { return }
                self.apply(snapshot, previous: last)
                last = snapshot
            }
        }
    }

    private func apply(_ s: SessionSnapshot, previous: SessionSnapshot?) {
        panelModel.previewText = s.preview
        panelModel.audioLevel = s.level
        panelModel.recordedDuration = s.duration
        panelModel.engineStatus = switch s.engine {
        case .unloaded: .unloaded
        case .loading: .loading
        case .ready: .ready
        case let .failed(reason): .failed(reason)
        }
        if s.phase != observedPhase {
            observedPhase = s.phase
            phaseChanged(s.phase)
        }
        if previous?.phase != s.phase || previous?.preview != s.preview || previous?.engine != s.engine {
            let preview = s.preview
            if scriptedRunActive {
                sessionLog.notice("会话：阶段=\(String(describing: s.phase), privacy: .public) 引擎=\(String(describing: s.engine), privacy: .public) 已录=\(String(format: "%.1f", s.duration), privacy: .public)秒 预览=\(preview, privacy: .public)")
            } else {
                sessionLog.notice("会话：阶段=\(String(describing: s.phase), privacy: .public) 引擎=\(String(describing: s.engine), privacy: .public) 已录=\(String(format: "%.1f", s.duration), privacy: .public)秒 预览=\(preview.count)字")
            }
        }
    }

    private func phaseChanged(_ phase: SessionPhase) {
        // 录音、处理、失败期间才接管 Esc（送达阶段不能取消）。
        hotkeys.setEscapeCapture(phase.isCancellable)
        switch phase {
        case .idle:
            // 送达、取消的提示由 sessionEnded 设置，到时自己隐藏；其余情况直接隐藏。
            switch panelModel.stage {
            case .delivered, .cancelled: break
            default: setStage(.idle)
            }
        case .recording:
            placePanelForNewSession()
            setStage(.recording)
        case .finishing, .transcribing, .delivering:
            setStage(.processing)
        case let .failed(failure):
            // 浮窗保持显示，录音或文字由控制器保留，可以重试。
            // TODO(实现方): 浮窗上给"重试""放弃"按钮（VoiceUI）；现在从菜单重试，Esc 放弃。
            setStage(.failed(message: failure.message, canRetry: failure.canRetry))
        }
    }

    private func sessionEnded(_ event: SessionEvent) {
        sessionEndCount += 1
        lastSessionEvent = event
        switch event {
        case let .delivered(text, method):
            if method == .copiedToClipboard {
                let reason = if case let .copiedToClipboard(r) = deliveryPolicy.lastOutcome { r.userFacingText } else { "" }
                setStage(.delivered(.copiedToClipboard(reason: reason)), hideAfter: .seconds(3))
            } else {
                setStage(.delivered(.inserted), hideAfter: .milliseconds(900))
            }
            sessionLog.notice("会话结束：已送达 \(text.count) 字，方式=\(String(describing: method), privacy: .public) 详情=\(String(describing: self.deliveryPolicy.lastOutcome), privacy: .public)")
        case .emptyResult:
            // TODO(实现方): 没识别到文字时给一个轻提示（VoiceUI）。
            setStage(.idle)
            sessionLog.notice("会话结束：没有识别到文字")
        case .cancelled:
            setStage(.cancelled, hideAfter: .milliseconds(700))
            sessionLog.notice("会话结束：已取消")
        case let .failed(failure):
            sessionLog.notice("会话失败：\(String(describing: failure.kind), privacy: .public) \(failure.message, privacy: .public) 可重试=\(failure.canRetry)")
        }
    }

    /// 设置浮窗阶段并显示/隐藏。`hideAfter` 不为空时到时回到空闲（期间有新会话则作废）。
    private func setStage(_ stage: PanelStage, hideAfter: Duration? = nil) {
        hideTask?.cancel()
        hideTask = nil
        panelModel.stage = stage
        if stage == .idle {
            panel.hide()
            return
        }
        if placementTask == nil { panel.show() } // 正在取光标位置时，取完再显示
        if let hideAfter {
            hideTask = Task { [weak self] in
                try? await Task.sleep(for: hideAfter)
                guard !Task.isCancelled, let self, self.panelModel.stage == stage else { return }
                self.setStage(.idle)
            }
        }
    }

    // MARK: - 浮窗

    /// 换浮窗位置设置，下一次开始录音时生效。
    func choosePanelPosition(_ preference: PanelPositionPreference) {
        panelPosition = preference
        UserDefaults.standard.set(preference.rawValue, forKey: Keys.panelPosition)
        if preference == .bottom { panel.setAnchor(CaretPlacement.fallbackAnchor) }
    }

    /// 新会话开始时定下浮窗位置，录音过程中不再跟着光标移动。
    /// 跟随光标：取一次光标矩形（最多 250 毫秒），拿到就摆在光标下方，拿不到放屏幕底部；不跟鼠标（D17）。
    /// 固定底部：用屏幕底部锚点，保留用户拖出来的位置。
    private func placePanelForNewSession() {
        placementTask?.cancel()
        placementTask = nil
        guard panelPosition == .followCaret else {
            panel.setAnchor(CaretPlacement.fallbackAnchor, forgetDraggedPosition: false)
            return
        }
        let preference = panelPosition
        placementTask = Task { [weak self] in
            let started = ContinuousClock.now
            let lookup = await CaretLocator.lookup()
            guard let self, !Task.isCancelled else { return }
            let screens = NSScreen.screens.map(\.frame)
            let anchor = CaretPlacement.anchor(preference: preference, lookup: lookup, screens: screens)
            let ms = Int((ContinuousClock.now - started) / .milliseconds(1))
            self.lastCaretLookup = "\(lookup) → \(anchor)，\(ms) 毫秒"
            self.log.notice("浮窗位置：取光标=\(String(describing: lookup), privacy: .public) 锚点=\(String(describing: anchor), privacy: .public) 耗时=\(ms)毫秒")
            // 每次会话按本次光标重新定位，拖动只在本次会话内有效。
            self.panel.setAnchor(anchor, forgetDraggedPosition: true)
            self.placementTask = nil
            if self.panelModel.stage != .idle { self.panel.show() }
        }
    }

    func showPanel() {
        panelModel.previewText = "浮窗占位"
        setStage(.recording)
    }

    func hidePanel() {
        if controller.phase == .idle { setStage(.idle) } else { panel.hide() }
    }

    func resetPanelPosition() { panel.resetPosition() }
    func setPanelAnchor(_ anchor: PanelAnchor) { panel.setAnchor(anchor) }

    // MARK: - 调试

    func setDebugResult(_ text: String) { lastDebugResult = text }

    /// 合成语音调试的结果。
    struct ScriptedRunResult {
        var event: SessionEvent?
        var stage: PanelStage
        var deliveredText: String?
        var summary: String
    }

    /// 用一段样本代替麦克风跑一次完整会话：开始 → 送完样本后按结束 → 等会话结束。只在调试入口用。
    func runScriptedSession(_ samples: [Float]) async -> ScriptedRunResult {
        switch controller.phase {
        case .idle, .failed: break
        default: return ScriptedRunResult(stage: panelModel.stage, summary: "已有会话在进行，没有开始")
        }
        scriptedRunActive = true
        defer { scriptedRunActive = false }
        await audio.useScriptForNextStart(samples)
        let endsBefore = sessionEndCount
        let started = ContinuousClock.now
        controller.start()
        try? await Task.sleep(for: .seconds(Double(samples.count) / 16_000 + 0.3))
        // 期间被取消或失败过就不再按结束，免得停掉之后别人开始的新会话。
        if sessionEndCount == endsBefore { controller.stop() }
        let stopped = ContinuousClock.now
        // 等会话结束（送达、空结果、取消或失败），最多 60 秒。
        while sessionEndCount == endsBefore, ContinuousClock.now - stopped < .seconds(60) {
            try? await Task.sleep(for: .milliseconds(50))
        }
        let total = ContinuousClock.now - started
        let afterStop = ContinuousClock.now - stopped
        let ms = { (d: Duration) in Int(d / .milliseconds(1)) }
        guard sessionEndCount != endsBefore, let event = lastSessionEvent else {
            return ScriptedRunResult(stage: panelModel.stage, summary: "60 秒内没有结束，阶段=\(controller.phase)")
        }
        let text: String? = if case let .delivered(t, _) = event { t } else { nil }
        let summary = "\(event)，按结束到出结果 \(ms(afterStop)) 毫秒（含尾音 \(controller.settings.session.tailDuration) 秒），全程 \(ms(total)) 毫秒，浮窗=\(panelModel.stage)"
        return ScriptedRunResult(event: event, stage: panelModel.stage, deliveredText: text, summary: summary)
    }
}

/// 送达方式和最近一次送达结果。送达适配器在后台调用，经主线程读写这里。
@MainActor
private final class DeliveryPolicy {
    /// 默认粘贴。缺辅助功能权限、安全输入框时由 TextInserter 自己退回剪贴板并给出原因，这里不预先降级。
    // TODO(实现方): 设置里加"只复制到剪贴板"开关时改这里。
    var method: TextInserter.Method = .paste
    var lastOutcome: TextInserter.Outcome?
}
