import AppKit
import Observation
import os
import SystemKit
import VoiceCore
import VoiceEngines
import VoiceUI

/// 应用外壳：持有各模块，把快捷键、录音会话、浮窗、文字输入、设置串起来。
///
/// - 快捷键 → `RecordingSessionController` 的 `toggle()` / `start()` / `stop()`，Esc → `cancel()`。
/// - 会话状态（阶段、预览、引擎、电平）→ `PanelModel` → 浮窗内容（`PanelContentFactory`，现在是 VoiceUI 的浮窗）。
/// - 最终文字 → `SystemKitTextDelivery` → SystemKit 的 `TextInserter`。
/// - 设置界面改 `settingsValues`（经 `updateSettings`）→ 立即生效并保存；菜单、设置、引导要的状态见 `AppModel+Interface.swift`。
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    /// 调试菜单里的快捷键预设（正式的设置在设置窗口里）。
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

    /// 设置界面上的全部选项。只经 `updateSettings` 改：改了立即生效并保存。
    private(set) var settingsValues: SettingsValues
    /// VoiceCore 和 SystemKit 都不管的几项设置。
    private(set) var preferences: AppPreferences
    /// 用户设置的快捷键（由 `settingsValues.hotkeys` 换算）；实际启用的见 `plan.effectiveHotkeys`。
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
    /// 当前模型加载后占用的内存（进程内存相对加载前的增量，约数）；没加载或量不到时为 nil。
    private(set) var engineMemoryBytes: Int64?
    /// 当前模型这次运行里是否加载过（用来区分"已下载，还没加载过"和"闲置后已释放"）。
    private(set) var engineWasLoaded = false
    /// 系统默认输入设备的名字（后台取一次）。
    private(set) var defaultMicrophoneName: String?

    /// 录音会话。界面和菜单直接读它的 `phase` 等属性。
    let controller: RecordingSessionController

    @ObservationIgnored let hotkeys = HotkeyService()
    @ObservationIgnored let panel = FloatingPanelHost()
    @ObservationIgnored let inserter = TextInserter()
    @ObservationIgnored let panelModel = PanelModel()
    /// 浮窗内容的接入点：要换一套浮窗界面只换这一行。
    @ObservationIgnored private let panelFactory: PanelContentFactory = VoiceUIPanelFactory()
    @ObservationIgnored private var panelContent: PanelContent?
    /// 设置窗口、首次引导窗口的打开和关闭。
    @ObservationIgnored let windows = WindowRouter()
    @ObservationIgnored private let audio: SwitchableAudioSource
    @ObservationIgnored private let settingsStore = UserDefaultsSettingsStore()
    @ObservationIgnored private let deliveryPolicy = DeliveryPolicy()
    @ObservationIgnored private let permissionMonitor = PermissionMonitor()
    /// 新会话开始时正在取光标位置：取完浮窗才出现，免得先出现在旧位置再跳过去。
    @ObservationIgnored private var placementTask: Task<Void, Never>?
    /// 改了"闲置后释放内存"以后按新时长重新计时的任务（控制器只在会话结束时排一次）。
    @ObservationIgnored private var idleOverrideTask: Task<Void, Never>?
    /// 模型加载前的进程内存，用来估算模型占用。
    @ObservationIgnored private var memoryBaseline: Int64?
    @ObservationIgnored private var onboardingChecked = false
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
        /// 快捷键设置（VoiceUI 的 `HotkeySettings`，停用的方式也留着键和时长）。
        static let hotkeySettings = "hotkey.settings"
        /// B-02 及以前存的 `HotkeyConfiguration`，只在没有上面那一项时读一次。
        static let legacyHotkeys = "hotkey.configuration"
        static let panelPosition = "panel.positionPreference"
    }

    var phase: SessionPhase { controller.phase }

    private init() {
        let defaults = UserDefaults.standard
        let hotkeySettings: HotkeySettings = defaults.data(forKey: Keys.hotkeySettings)
            .flatMap { try? JSONDecoder().decode(HotkeySettings.self, from: $0) }
            ?? defaults.data(forKey: Keys.legacyHotkeys)
            .flatMap { try? JSONDecoder().decode(HotkeyConfiguration.self, from: $0) }
            .map { SettingsBridge.hotkeySettings(from: $0) }
            ?? .default
        let saved = SettingsBridge.configuration(from: hotkeySettings)
        let snapshot = Permissions.snapshot()
        let position = defaults.string(forKey: Keys.panelPosition)
            .flatMap(PanelPositionPreference.init(rawValue:)) ?? .default
        let prefs = AppPreferences.load(from: defaults)
        hotkeyConfig = saved
        permissions = snapshot
        panelPosition = position
        preferences = prefs
        plan = CapabilityPlan.evaluate(snapshot, hotkeys: saved)

        // TODO(实现方): 真实麦克风采集见 VoiceEngines 的 MicrophoneAudioSource；开始录音前按 plan.canRecord
        //   检查麦克风权限，未询问时先请求，被拒时提示去授权（CapabilityPlan 表格第一行）。
        audio = SwitchableAudioSource(live: MicrophoneAudioSource())
        var settings = settingsStore.load()
        // 存的闲置时长不在界面的选项里（比如旧默认的 600 秒）时按默认 30 秒处理（D22）。
        let idle = SettingsBridge.idleRelease(fromSeconds: settings.session.idleUnloadAfter)
        if settings.session.idleUnloadAfter != idle.seconds {
            settings.session.idleUnloadAfter = idle.seconds
            try? settingsStore.save(settings)
        }
        settingsValues = SettingsValues(
            hudPosition: SettingsBridge.hudPosition(from: position),
            restoreClipboard: prefs.restoreClipboard,
            launchAtLogin: prefs.launchAtLogin,
            preloadModel: prefs.preloadModel,
            selectedEngineID: SettingsBridge.engineID(for: settings.engine),
            modelIdleRelease: idle,
            hotkeys: hotkeySettings,
            microphoneID: prefs.microphoneID,
            text: SettingsBridge.textSettings(from: settings.textProcessing, punctuation: prefs.punctuation)
        )
        let policy = deliveryPolicy
        let delivery = SystemKitTextDelivery(
            inserter: inserter,
            method: { policy.method },
            report: { policy.lastOutcome = $0 }
        )
        controller = RecordingSessionController(engine: EngineSetup.makeEngine(for: settings.engine),
                                                audioSource: audio, delivery: delivery, settings: settings)
        panelModel.modelName = controller.engine.model.displayName

        let content = panelFactory.makeContent(model: panelModel, hooks: PanelHostHooks(
            retry: { [weak self] in self?.retrySession() },
            cancel: { [weak self] in self?.cancelSession() },
            setOnScreen: { [weak self] visible in
                guard let self else { return }
                if visible { self.panel.show() } else { self.panel.hide() }
            },
            setAcceptsMouse: { [weak self] accepts in self?.panel.ignoresMouseEvents = !accepts },
            closed: { [weak self] in self?.panelClosed() }
        ))
        panelContent = content
        panel.setContent(content.view)
        applyPanelLayout(caretRect: nil)
        if !prefs.restoreClipboard { applyInserterOptions() }
        controller.onEvent = { [weak self] in self?.sessionEnded($0) }
        observeSession()
        hotkeys.onAction = { [weak self] in self?.handleHotkey($0) }
        hotkeys.onEscape = { [weak self] in self?.controller.cancel() }
        permissionMonitor.onChange = { [weak self] in self?.permissionsChanged($0) }
        permissionMonitor.start()
        applyHotkeys(plan.effectiveHotkeys)
        refreshModelStatus()
        refreshDefaultMicrophone()
        #if DEBUG
            debugTriggers = DebugTriggers(model: self)
        #endif
        log.notice("启动完成：快捷键=\(self.plan.effectiveHotkeys.summary, privacy: .public) 引擎=\(self.controller.engine.model.id, privacy: .public) 模型目录=\(EngineSetup.modelsRoot.path, privacy: .public) 麦克风=\(self.permissions.microphone.rawValue, privacy: .public) 辅助功能=\(self.permissions.accessibility.rawValue, privacy: .public) 输入监控=\(self.permissions.inputMonitoring.rawValue, privacy: .public)")
    }

    // MARK: - 权限

    func refreshPermissions() { permissionMonitor.refresh() }

    func request(_ kind: SystemKit.PermissionKind) {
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

    /// 换一套快捷键（调试菜单的预设用）。和在设置窗口里改走同一条路。
    func choose(_ config: HotkeyConfiguration) {
        var values = settingsValues
        values.hotkeys = SettingsBridge.hotkeySettings(from: config, base: values.hotkeys)
        updateSettings(values)
    }

    /// 让一套快捷键设置生效并保存。无效、被系统占用或注册失败时保留原设置并给出原因，返回 false。
    private func applyHotkeySettings(_ settings: HotkeySettings) -> Bool {
        let config = SettingsBridge.configuration(from: settings)
        let candidate = CapabilityPlan.evaluate(permissions, hotkeys: config)
        do {
            try config.validate()
            try hotkeys.apply(candidate.effectiveHotkeys)
            hotkeyConfig = config
            plan = candidate
            hotkeyError = degradedNotice(candidate)
            if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: Keys.hotkeySettings) }
            return true
        } catch {
            // TODO(实现方): 设置窗口里还没有地方显示这句原因（界面线待做），现在只进日志和调试菜单。
            hotkeyError = "“\(config.summary)”不可用：\(error.description)。仍使用 \(hotkeys.configuration?.summary ?? "无")"
            log.error("\(self.hotkeyError ?? "", privacy: .public)")
            return false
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

    /// 换引擎（主力 / 轻量 / 模拟）。和在设置窗口、菜单里选走同一条路。
    func chooseEngine(_ choice: EngineChoice) {
        var values = settingsValues
        values.selectedEngineID = SettingsBridge.engineID(for: choice)
        updateSettings(values)
    }

    /// 把会话控制器的引擎换掉。调用前已确认空闲。
    private func switchEngine(to choice: EngineChoice) {
        let engine = EngineSetup.makeEngine(for: choice)
        panelModel.modelName = engine.model.displayName
        engineWasLoaded = false
        engineMemoryBytes = nil
        memoryBaseline = nil
        Task {
            await controller.replaceEngine(engine)
            log.notice("已切换引擎：\(engine.model.id, privacy: .public)")
        }
    }

    // MARK: - 设置

    /// 设置界面改了值：逐项让它生效并保存。不能生效的项（快捷键被占用、录音中换引擎）退回原值。
    func updateSettings(_ new: SettingsValues) {
        let old = settingsValues
        guard new != old else { return }
        var accepted = new
        var voice = controller.settings

        if new.hotkeys != old.hotkeys, !applyHotkeySettings(new.hotkeys) {
            accepted.hotkeys = old.hotkeys
        }
        if new.selectedEngineID != old.selectedEngineID {
            // TODO(实现方): 录音中切换要等本次会话结束再换（现在不接受）；缺模型时提示下载（核心线《交给实现方的活》第 5、8 条）。
            if let choice = SettingsBridge.engineChoice(forID: new.selectedEngineID), controller.phase == .idle {
                voice.engine = choice
                switchEngine(to: choice)
            } else {
                accepted.selectedEngineID = old.selectedEngineID
            }
        }
        voice.session.idleUnloadAfter = accepted.modelIdleRelease.seconds
        voice.textProcessing = SettingsBridge.coreTextSettings(from: accepted.text)

        if accepted.hudPosition != old.hudPosition {
            panelPosition = SettingsBridge.panelPosition(from: accepted.hudPosition)
            UserDefaults.standard.set(panelPosition.rawValue, forKey: Keys.panelPosition)
            // 下一次开始录音时按新位置摆；浮窗不在屏幕上时先把框挪好。
            if !panel.isVisible { applyPanelLayout(caretRect: nil) }
        }

        var prefs = preferences
        prefs.restoreClipboard = accepted.restoreClipboard
        prefs.launchAtLogin = accepted.launchAtLogin
        prefs.preloadModel = accepted.preloadModel
        prefs.microphoneID = accepted.microphoneID
        prefs.punctuation = accepted.text.punctuation.rawValue

        settingsValues = accepted
        if voice != controller.settings {
            controller.settings = voice
            do { try settingsStore.save(voice) } catch {
                log.error("保存设置失败：\(error.localizedDescription, privacy: .public)")
            }
        }
        if prefs != preferences {
            let clipboardChanged = prefs.restoreClipboard != preferences.restoreClipboard
            preferences = prefs
            prefs.save()
            if clipboardChanged { applyInserterOptions() }
        }
        if accepted.modelIdleRelease != old.modelIdleRelease { restartIdleCountdown() }
        log.notice("设置已更新：\(self.settingsSummary, privacy: .public)")
    }

    /// 当前设置的一行摘要，写日志和调试用。
    var settingsSummary: String {
        let idle = controller.settings.session.idleUnloadAfter.map { "\(Int($0))秒" } ?? "从不"
        return "引擎=\(settingsValues.selectedEngineID) 闲置释放=\(idle) 浮窗位置=\(panelPosition.rawValue) 快捷键=\(hotkeyConfig.summary) 恢复剪贴板=\(preferences.restoreClipboard)"
    }

    private func applyInserterOptions() {
        var options = TextInserter.Options()
        options.restoreClipboard = preferences.restoreClipboard
        let inserter = inserter
        Task { await inserter.setOptions(options) }
    }

    /// 改了闲置时长后按新值重新计时。控制器只在会话结束时排一次释放，这里补上"改了立即生效"：
    /// 模型加载着、又没有会话时，从现在起按新时长计时。
    // TODO(实现方): 控制器里已经排好的那一次计时从外面取消不了，所以把时长改长或改成"从不"时，
    //   旧的那一次仍会按旧时长释放一回（之后都按新值）。在 VoiceCore 的 settings.didSet 里重新排一次即可根治。
    private func restartIdleCountdown() {
        idleOverrideTask?.cancel()
        idleOverrideTask = nil
        guard controller.phase == .idle, controller.engineState == .ready,
              let seconds = controller.settings.session.idleUnloadAfter else { return }
        idleOverrideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.controller.phase == .idle else { return }
            await self.controller.unloadEngine()
        }
    }

    /// 首次引导标记为已弹出过。
    func markOnboardingShown() {
        guard !preferences.onboardingShown else { return }
        preferences.onboardingShown = true
        preferences.save()
    }

    func refreshModelStatus() {
        Task {
            let status = await Task.detached(priority: .utility) {
                Dictionary(uniqueKeysWithValues: EngineSetup.choices.map { ($0.choice, EngineSetup.isInstalled($0.choice)) })
            }.value
            modelInstalled = status
            showOnboardingIfNeeded()
        }
    }

    /// 首次启动且缺必需的权限或缺模型时，自动打开首次引导（只弹一次，之后从设置里打开）。
    private func showOnboardingIfNeeded() {
        guard !onboardingChecked else { return }
        onboardingChecked = true
        guard !preferences.onboardingShown else { return }
        let missingPermission = permissions.microphone != .granted || permissions.accessibility != .granted
        let missingModel = modelInstalled[controller.settings.engine] == false
        guard missingPermission || missingModel else { return }
        markOnboardingShown()
        log.notice("首次启动：缺权限=\(missingPermission) 缺模型=\(missingModel)，打开首次引导")
        windows.show(.onboarding)
    }

    /// 取系统默认输入设备的名字（设置里"系统默认"后面显示）。只查名字，不打开设备、不触发权限询问。
    private func refreshDefaultMicrophone() {
        Task {
            defaultMicrophoneName = await Task.detached(priority: .utility) { DefaultMicrophone.name() }.value
        }
    }

    // MARK: - 会话状态 → 浮窗、Esc

    /// 会话状态的一份快照，用来观察变化。
    private struct SessionSnapshot: Equatable, Sendable {
        var phase: SessionPhase
        var preview: String
        var engine: VoiceCore.EngineState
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
        if previous?.engine != s.engine { engineStateChanged(s.engine) }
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

    /// 模型状态变了：估算占用内存，记下是否加载过。
    private func engineStateChanged(_ state: VoiceCore.EngineState) {
        switch state {
        case .loading:
            if memoryBaseline == nil { memoryBaseline = ProcessMemory.footprint() }
        case .ready:
            engineWasLoaded = true
            refreshEngineMemory()
        case .unloaded:
            if engineWasLoaded { log.notice("模型已从内存释放") }
            engineMemoryBytes = nil
            memoryBaseline = nil
            idleOverrideTask?.cancel()
            idleOverrideTask = nil
        case .failed:
            engineMemoryBytes = nil
            memoryBaseline = nil
        }
    }

    /// 模型占用 ≈ 进程现在的内存 − 加载前的内存。只是约数（含识别时的缓存），加载前没量到就不报。
    private func refreshEngineMemory() {
        guard controller.engineState == .ready, let baseline = memoryBaseline,
              let now = ProcessMemory.footprint() else { return }
        engineMemoryBytes = max(0, now - baseline)
    }

    private func phaseChanged(_ phase: SessionPhase) {
        // 录音、处理、失败期间才接管 Esc（送达阶段不能取消）。
        hotkeys.setEscapeCapture(phase.isCancellable)
        switch phase {
        case .idle:
            // 送达的提示由 sessionEnded 设置，浮窗自己停一会儿再收起；其余情况直接收起。
            switch panelModel.stage {
            case .delivered, .cancelled: break
            default: panelModel.stage = .idle
            }
        case .recording:
            idleOverrideTask?.cancel()
            idleOverrideTask = nil
            placePanelForNewSession()
            panelModel.stage = .recording
        case .finishing, .transcribing, .delivering:
            panelModel.stage = .processing
        case let .failed(failure):
            // 浮窗保持显示，录音或文字由控制器保留；浮窗上有"重试"和"×"，Esc 也能放弃。
            let kind: PanelFailureKind = switch failure.kind {
            case .audioStart: .microphoneUnavailable
            case .audioInterrupted: .microphoneInterrupted
            case .engineLoad: .modelUnavailable
            case .recognition: .recognition
            case .delivery: .delivery
            }
            panelModel.stage = .failed(kind: kind, message: failure.message, canRetry: failure.canRetry)
        }
    }

    private func sessionEnded(_ event: SessionEvent) {
        sessionEndCount += 1
        lastSessionEvent = event
        switch event {
        case let .delivered(text, method):
            // 停多久再收起由浮窗界面定（"已输入"600 毫秒、"已复制"2.4 秒），收起后经 panelClosed 回到空闲。
            if method == .copiedToClipboard {
                let reason = if case let .copiedToClipboard(r) = deliveryPolicy.lastOutcome { r.userFacingText } else { "" }
                panelModel.stage = .delivered(.copiedToClipboard(reason: reason))
            } else {
                panelModel.stage = .delivered(.inserted)
            }
            refreshEngineMemory()
            sessionLog.notice("会话结束：已送达 \(text.count) 字，方式=\(String(describing: method), privacy: .public) 详情=\(String(describing: self.deliveryPolicy.lastOutcome), privacy: .public)")
        case .emptyResult:
            // TODO(实现方): 没识别到文字时给一个轻提示（VoiceUI 里还没有对应的界面）。
            panelModel.stage = .idle
            sessionLog.notice("会话结束：没有识别到文字")
        case .cancelled:
            // 浮窗在屏幕上时等它收起动画放完再回到空闲；不在屏幕上就直接回。
            panelModel.stage = panel.isVisible ? .cancelled : .idle
            sessionLog.notice("会话结束：已取消")
        case let .failed(failure):
            sessionLog.notice("会话失败：\(String(describing: failure.kind), privacy: .public) \(failure.message, privacy: .public) 可重试=\(failure.canRetry)")
        }
    }

    /// 浮窗收起动画放完（窗口已撤掉）。送达、取消后的阶段到这里才回到空闲。
    private func panelClosed() {
        switch panelModel.stage {
        case .delivered, .cancelled: panelModel.stage = .idle
        default: break
        }
    }

    // MARK: - 浮窗

    /// 换浮窗位置设置，下一次开始录音时生效。和在设置窗口里改走同一条路。
    func choosePanelPosition(_ preference: PanelPositionPreference) {
        var values = settingsValues
        values.hudPosition = SettingsBridge.hudPosition(from: preference)
        updateSettings(values)
    }

    /// 新会话开始时定下浮窗位置，录音过程中不再跟着光标移动。
    /// 跟随光标：取一次光标矩形（最多 250 毫秒），拿到就摆在光标下方（放不下摆上方），拿不到放屏幕底部；不跟鼠标（D17）。
    /// 固定底部：屏幕底部正中、程序坞上方。
    /// 位置定好之前浮窗不出现（`PanelModel.placementReady`）。
    private func placePanelForNewSession() {
        placementTask?.cancel()
        placementTask = nil
        guard panelPosition == .followCaret else {
            applyPanelLayout(caretRect: nil)
            return
        }
        panelModel.placementReady = false
        let preference = panelPosition
        #if DEBUG
            let override = debugCaretOverride
        #else
            let override: CGRect? = nil
        #endif
        placementTask = Task { [weak self] in
            let started = ContinuousClock.now
            let lookup: CaretLookup = if let override { .found(override) } else { await CaretLocator.lookup() }
            guard let self, !Task.isCancelled else { return }
            let screens = NSScreen.screens.map(\.frame)
            // 光标框是否可用（有高度、不过大、在某块屏幕上）沿用 SystemKit 的判断。
            let anchor = CaretPlacement.anchor(preference: preference, lookup: lookup, screens: screens)
            let caretRect: CGRect? = if case let .near(rect, _) = anchor { rect } else { nil }
            self.placementTask = nil
            self.applyPanelLayout(caretRect: caretRect)
            let ms = Int((ContinuousClock.now - started) / .milliseconds(1))
            self.lastCaretLookup = "\(lookup) → \(self.panelModel.placement.rawValue)，\(ms) 毫秒"
            self.log.notice("浮窗位置：取光标=\(String(describing: lookup), privacy: .public) 摆法=\(self.panelModel.placement.rawValue, privacy: .public) 窗口框=\(NSStringFromRect(self.panel.explicitFrame ?? .zero), privacy: .public) 耗时=\(ms)毫秒")
        }
    }

    /// 按光标框（可无）算出这一次的摆法和窗口框，交给宿主，并把摆法写回 `PanelModel`。
    /// 固定大小的画布按算好的框摆，不可拖动（跟随光标时不该能拖；固定底部时窗口平时对鼠标透明，也拖不了，D212）。
    private func applyPanelLayout(caretRect: CGRect?) {
        defer { panelModel.placementReady = true }
        guard let content = panelContent,
              let visible = FloatingPanelHost.visibleFrame(containing: caretRect) else { return }
        let result = content.layout(PanelLayoutRequest(caretRect: caretRect, visibleFrame: visible, preference: panelPosition))
        panelModel.placement = result.placement
        panel.setExplicitFrame(result.frame)
    }

    #if DEBUG
        /// 调试：拿这个矩形冒充文字光标框（本机没授辅助功能时，用它看"跟随光标"的摆法）。nil 为不冒充。
        @ObservationIgnored var debugCaretOverride: CGRect?

        /// 调试：不经会话，直接让浮窗显示某个状态（截图自查用）。再发 `hud.hide` 收起。
        func debugShowPanel(_ sample: String) {
            guard controller.phase == .idle else { return }
            let short = "今天下午三点在三楼会议室"
            let long = "今天下午三点在三楼会议室讨论语音输入法的发布计划，请大家准时参加，会后把纪要发到群里。"
            placePanelForNewSession()
            panelModel.engineStatus = .ready
            panelModel.previewText = ""
            panelModel.audioLevel = 0.4
            panelModel.recordedDuration = 9
            switch sample {
            case "loading": panelModel.engineStatus = .loading; panelModel.stage = .recording
            case "listening": panelModel.stage = .recording
            case "preview": panelModel.previewText = short; panelModel.stage = .recording
            case "previewLong": panelModel.previewText = long; panelModel.stage = .recording
            case "processing": panelModel.previewText = short; panelModel.stage = .processing
            case "typed": panelModel.stage = .delivered(.inserted)
            case "copied": panelModel.stage = .delivered(.copiedToClipboard(reason: ""))
            case "failed": panelModel.stage = .failed(kind: .recognition, message: "识别失败", canRetry: true)
            case "micLost": panelModel.stage = .failed(kind: .microphoneInterrupted, message: "麦克风断开", canRetry: true)
            default: panelModel.stage = .idle
            }
        }

        static let debugPanelSamples = ["loading", "listening", "preview", "previewLong", "processing", "typed", "copied",
                                        "failed", "micLost", "hide"]

        /// 调试：强制应用的外观（截图自查浅色、深色用），不改系统设置。
        func debugSetAppearance(_ name: String) {
            NSApp.appearance = switch name {
            case "light": NSAppearance(named: .aqua)
            case "dark": NSAppearance(named: .darkAqua)
            default: nil
            }
        }
    #endif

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
