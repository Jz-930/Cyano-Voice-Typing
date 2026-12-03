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

    private(set) var permissions: PermissionSnapshot
    private(set) var plan: CapabilityPlan

    /// 设置界面上的全部选项。只经 `updateSettings` 改：改了立即生效并保存。
    private(set) var settingsValues: SettingsValues
    /// VoiceCore 和 SystemKit 都不管的几项设置。
    private(set) var preferences: AppPreferences
    /// 用户设置的快捷键（由 `settingsValues.hotkeys` 换算）；实际启用的见 `plan.effectiveHotkeys`。
    private(set) var hotkeyConfig: HotkeyConfiguration
    private(set) var hotkeyError: String?
    /// 各引擎的模型是否已装好（后台检查）。
    private(set) var modelInstalled: [EngineChoice: Bool] = [:]
    /// 浮窗位置：跟随光标（默认）或固定在屏幕底部。
    private(set) var panelPosition: PanelPositionPreference
    private(set) var engineMemoryBytes: Int64?
    private(set) var engineWasLoaded = false
    private(set) var microphones: [MicrophoneOption] = []
    private(set) var defaultMicrophoneName: String?
    private(set) var inputTestLevel: Float = 0
    private(set) var inputMeterEnabled = false
    private(set) var inputTestIssue: String?
    private(set) var loginItem = LoginItem.State()
    private(set) var loginItemBusy = false
    private(set) var resetIssue: String?
    private(set) var thirdPartyNotices: [ThirdPartyNotice] = []

    /// 录音会话。界面和菜单直接读它的 `phase` 等属性。
    let controller: RecordingSessionController

    @ObservationIgnored let hotkeys = HotkeyService()
    @ObservationIgnored let panel: FloatingPanelHost
    @ObservationIgnored let inserter: TextInserter
    @ObservationIgnored let panelModel = PanelModel()
    /// 浮窗内容的接入点：要换一套浮窗界面只换这一行。
    @ObservationIgnored private let panelFactory: PanelContentFactory = VoiceUIPanelFactory()
    @ObservationIgnored private var panelContent: PanelContent?
    /// 设置窗口、首次引导窗口的打开和关闭。
    @ObservationIgnored let windows = WindowRouter()
    @ObservationIgnored private let microphone: MicrophoneAudioSource
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let settingsStore: UserDefaultsSettingsStore
    @ObservationIgnored private var inputDeviceTask: Task<Void, Never>?
    @ObservationIgnored private var inputMeterTask: Task<Void, Never>?
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var isQuitting = false
    @ObservationIgnored private var isResetting = false
    @ObservationIgnored private var isCapturingShortcut = false
    private var monitoringIssue: String?
    @ObservationIgnored private var microphoneCatalogTask: Task<Void, Never>?
    @ObservationIgnored private var microphoneNotifications: MicrophoneNotifications?
    @ObservationIgnored private var engineMemoryBaseline: Int64?
    @ObservationIgnored private var microphonePermissionIssue = false
    @ObservationIgnored private var deliveryBlockReason: TextInserter.BlockReason?
    @ObservationIgnored private let deliveryPolicy = DeliveryPolicy()
    @ObservationIgnored private let permissionMonitor = PermissionMonitor()
    /// 新会话开始时正在取光标位置：取完浮窗才出现，免得先出现在旧位置再跳过去。
    @ObservationIgnored private var placementTask: Task<Void, Never>?
    @ObservationIgnored private var onboardingChecked = false
    @ObservationIgnored private var observedPhase: SessionPhase = .idle
    #if DEBUG
        @ObservationIgnored private var debugTriggers: DebugTriggers?
        @ObservationIgnored private let scriptedInput = ScriptedTestInput()
        @ObservationIgnored private let testTarget = DebugTextTarget()
        @ObservationIgnored private var scriptedRunActive = false
        @ObservationIgnored private var scriptedEvent: SessionEvent?
        @ObservationIgnored private var testReplacementEngine: (any SpeechEngine)?
    #endif

    let log = Logger(subsystem: "com.cyano.voicetyping", category: "app")
    private let sessionLog = Logger(subsystem: "com.cyano.voicetyping", category: "session")

    private enum Keys {
        /// 快捷键设置（VoiceUI 的 `HotkeySettings`，停用的方式也留着键和时长）。
        static let hotkeySettings = "hotkey.settings"
        /// B-02 及以前存的 `HotkeyConfiguration`，只在没有上面那一项时读一次。
        static let legacyHotkeys = "hotkey.configuration"
        static let panelPosition = "panel.positionPreference"
        static let voiceSettings = "voiceSettings"
    }

    var phase: SessionPhase { controller.phase }

    private init() {
        #if DEBUG
            let defaults = DebugDictation.isIsolated
                ? UserDefaults(suiteName: DebugDictation.preferencesDomain)! : UserDefaults.standard
        #else
            let defaults = UserDefaults.standard
        #endif
        self.defaults = defaults
        #if DEBUG
            inserter = DebugDictation.isIsolated
                ? TextInserter(pasteboardName: .init(rawValue: DebugDictation.preferencesDomain)) : TextInserter()
        #else
            inserter = TextInserter()
        #endif
        let store = UserDefaultsSettingsStore(defaults: defaults, key: Keys.voiceSettings)
        settingsStore = store
        panel = FloatingPanelHost(store: UserDefaultsPanelPlacementStore(defaults: defaults))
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

        let microphone = MicrophoneAudioSource(inputDeviceID: prefs.microphoneID)
        self.microphone = microphone
        var settings = store.load()
        SettingsBridge.migratePreferences(&settings, store: store, preferences: prefs, defaults: defaults)
        SettingsBridge.migratePreviewInterval(&settings, store: store, defaults: defaults)
        let idle = SettingsBridge.idleRelease(fromSeconds: settings.session.idleUnloadAfter)
        let savedChoice = SettingsBridge.engineChoice(forID: SettingsBridge.engineID(for: settings.engine)) ?? .primary
        if settings.session.idleUnloadAfter != idle.seconds || settings.engine != savedChoice {
            settings.session.idleUnloadAfter = idle.seconds
            settings.engine = savedChoice
            try? store.save(settings)
        }
        settingsValues = SettingsValues(
            hudPosition: SettingsBridge.hudPosition(from: position),
            temporaryClipboardOnly: prefs.temporaryClipboardOnly,
            selectedEngineID: SettingsBridge.engineID(for: settings.engine),
            modelIdleRelease: idle,
            hotkeys: hotkeySettings,
            microphoneID: prefs.microphoneID,
            text: SettingsBridge.textSettings(from: settings.textProcessing),
            powerSaving: !settings.session.previewEnabled
        )
        let policy = deliveryPolicy
        policy.method = prefs.temporaryClipboardOnly ? .clipboardOnly : .paste
        let systemDelivery = SystemKitTextDelivery(
            inserter: inserter,
            method: { policy.method },
            report: { policy.lastOutcome = $0 }
        )
        #if DEBUG
            let audio: any AudioSource = DebugDictation.isIsolated && !DebugDictation.usesRealMicrophone
                ? scriptedInput : microphone
            let target: any TextDelivering = DebugDictation.isIsolated ? testTarget : systemDelivery
        #else
            let audio = microphone
            let target = systemDelivery
        #endif
        let delivery = ClipboardOrderedDelivery(target: target, pendingCleanup: { policy.clipboardCleanup })
        controller = RecordingSessionController(engine: EngineSetup.makeEngine(for: settings.engine),
                                                audioSource: audio, delivery: delivery, settings: settings)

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
        panel.onScreenParametersChanged = { [weak self] in
            guard let self else { return }
            placementTask?.cancel()
            placementTask = nil
            applyPanelLayout(caretRect: nil)
        }
        controller.onEvent = { [weak self] in self?.sessionEnded($0) }
        observeSession()
        refreshModelStatus()
        refreshMicrophones()
        Task { [weak self] in
            let notices = await Task.detached(priority: .utility) { ThirdPartyNotices.load() }.value
            self?.thirdPartyNotices = notices
        }
        #if DEBUG
            if DebugDictation.isIsolated {
                debugTriggers = DebugTriggers(model: self)
                return
            }
        #endif
        hotkeys.onAction = { [weak self] in self?.handleHotkey($0) }
        hotkeys.onEscape = { [weak self] in self?.cancelSession() }
        hotkeys.onModifierMonitoringChange = { [weak self] active in self?.modifierMonitoringChanged(active) }
        permissionMonitor.onChange = { [weak self] in self?.permissionsChanged($0) }
        permissionMonitor.start()
        applyHotkeys(plan.effectiveHotkeys)
        microphoneNotifications = MicrophoneNotifications { [weak self] in self?.refreshMicrophones() }
        refreshLoginItem()
        log.notice("应用启动完成")
    }

    // MARK: - 权限

    func refreshPermissions() { permissionMonitor.refresh() }

    func request(_ kind: SystemKit.PermissionKind) {
        #if DEBUG
            guard !DebugDictation.isIsolated else { return }
        #endif
        Task {
            _ = await Permissions.request(kind)
            permissionMonitor.refresh()
        }
    }

    private func permissionsChanged(_ snapshot: PermissionSnapshot) {
        permissions = snapshot
        if snapshot.microphone != .granted { setInputMeter(false) }
        if snapshot.microphone == .granted { microphonePermissionIssue = false }
        let newPlan = CapabilityPlan.evaluate(snapshot, hotkeys: hotkeyConfig)
        let changed = newPlan.effectiveHotkeys != plan.effectiveHotkeys
        plan = newPlan
        if changed, !isCapturingShortcut { applyHotkeys(newPlan.effectiveHotkeys) }
    }

    // MARK: - 快捷键

    /// 换一套快捷键（调试菜单的预设用）。和在设置窗口里改走同一条路。
    func choose(_ config: HotkeyConfiguration) {
        var values = settingsValues
        values.hotkeys = SettingsBridge.hotkeySettings(from: config, base: values.hotkeys)
        updateSettings(values)
    }

    /// 验证配置和系统保留组合，再注册。失败时原来的快捷键仍可用。
    private func applyHotkeySettings(_ settings: HotkeySettings) -> Bool {
        let config = SettingsBridge.configuration(from: settings)
        let candidate = CapabilityPlan.evaluate(permissions, hotkeys: config)
        do {
            try config.validate()
            #if DEBUG
                if DebugDictation.isIsolated {
                    if let combo = config.combo,
                       SymbolicHotkey.conflicts(keyCode: combo.keyCode, modifiers: combo.modifiers, in: SymbolicHotkey.current()) {
                        throw HotkeyError.reservedBySystem
                    }
                } else {
                    _ = try hotkeys.apply(candidate.effectiveHotkeys)
                }
            #else
                _ = try hotkeys.apply(candidate.effectiveHotkeys)
            #endif
            hotkeyConfig = config
            plan = candidate
            hotkeyError = nil
            if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: Keys.hotkeySettings) }
            return true
        } catch {
            let title = config.summary
            let reason = (error as? HotkeyError)?.description ?? String(localized: "无法注册。")
            let previous = hotkeyConfig.summary
            hotkeyError = String(localized: "“\(title)”不可用。\(reason)仍使用 \(previous)。")
            log.error("更新快捷键失败")
            return false
        }
    }

    private func applyHotkeys(_ config: HotkeyConfiguration, clearPreviousError: Bool = true) {
        do {
            let applied = try hotkeys.apply(config)
            if clearPreviousError { hotkeyError = nil }
            modifierMonitoringChanged(applied.modifierMonitoringActive)
        } catch {
            let reason = error.description
            hotkeyError = String(localized: "无法注册快捷键。\(reason)")
            log.error("注册快捷键失败")
        }
    }

    var hotkeyIssue: String? {
        hotkeyError ?? monitoringIssue ?? (plan.hotkeysDegraded
            ? String(localized: "连按和长按需要输入监控权限。") : nil)
    }

    private func modifierMonitoringChanged(_ active: Bool) {
        monitoringIssue = !active && permissions.inputMonitoring == .granted
            && (hotkeyConfig.multiTap != nil || hotkeyConfig.hold != nil)
            ? String(localized: "暂时无法监听连按和长按，应用会自动恢复监听。") : nil
    }

    func setShortcutCapture(_ capturing: Bool) -> Bool {
        if capturing {
            guard controller.phase == .idle, startTask == nil, !isResetting, !isQuitting else { return false }
        }
        guard isCapturingShortcut != capturing else { return true }
        isCapturingShortcut = capturing
        #if DEBUG
            guard !DebugDictation.isIsolated else { return true }
        #endif
        if capturing { hotkeys.suspend() }
        else if !isQuitting, hotkeys.configuration != plan.effectiveHotkeys {
            applyHotkeys(plan.effectiveHotkeys, clearPreviousError: false)
        }
        return true
    }

    private func handleHotkey(_ action: HotkeyAction) {
        switch action {
        case .toggle: toggleSession()
        case .holdBegan: requestRecording()
        case .holdEnded:
            if startTask != nil { cancelPendingStart() } else { controller.stop() }
        case .holdCancelled: cancelSession()
        }
    }

    /// 按一次开始，再按一次结束。正在处理时只允许可取消阶段的 Esc。
    func toggleSession() {
        #if DEBUG
            guard !DebugDictation.isIsolated else { return }
        #endif
        if startTask != nil {
            cancelPendingStart()
            return
        }
        switch controller.phase {
        case .recording: controller.stop()
        case .idle, .failed: requestRecording()
        case .finishing, .transcribing, .delivering: break
        }
    }

    private func requestRecording() {
        guard !isResetting, !isQuitting, !isCapturingShortcut, startTask == nil else { return }
        switch controller.phase {
        case .idle: break
        case .failed:
            if controller.settings.engine != activeEngineChoice { cancelSession() }
        default: return
        }
        applyPendingEngineChange()
        let state = recordingPermission
        if state == .granted, inputDeviceTask == nil {
            controller.start()
            return
        }
        microphonePermissionIssue = false
        startTask = Task { [weak self] in
            guard let self else { return }
            let result = state == .notDetermined ? await Permissions.request(.microphone) : state
            guard !Task.isCancelled else { return }
            while let transition = inputDeviceTask {
                await transition.value
                guard !Task.isCancelled else { return }
            }
            startTask = nil
            refreshPermissions()
            if result == .granted, recordingPermission == .granted {
                controller.start()
            } else {
                microphonePermissionIssue = true
                applyPanelLayout(caretRect: nil)
                panelModel.previewText = ""
                panelModel.engineStatus = .ready
                panelModel.stage = .failed(kind: .microphoneUnavailable,
                                           message: Self.audioFailureTitle(.permissionDenied), canRetry: false)
                sessionLog.notice("没有麦克风权限，未开始录音")
                setEscapeCapture(true)
            }
        }
    }

    private var recordingPermission: PermissionStatus {
        #if DEBUG
            if DebugDictation.isIsolated, !DebugDictation.usesRealMicrophone { return .granted }
        #endif
        return Permissions.status(of: .microphone)
    }

    private func cancelPendingStart() {
        startTask?.cancel()
        startTask = nil
    }

    func cancelSession() {
        cancelPendingStart()
        if microphonePermissionIssue {
            microphonePermissionIssue = false
            panelModel.stage = .cancelled
            setEscapeCapture(false)
        }
        if controller.cancel(), deliveryPolicy.clipboardCleanup == nil {
            deliveryPolicy.clipboardCleanup = Task { [weak self] in
                guard let self else { return }
                await inserter.restorePendingClipboard()
                deliveryPolicy.clipboardCleanup = nil
            }
        }
    }

    private func setEscapeCapture(_ enabled: Bool) {
        #if DEBUG
            guard !DebugDictation.isIsolated else { return }
        #endif
        hotkeys.setEscapeCapture(enabled)
    }

    func retrySession() {
        guard !isResetting, !isQuitting else { return }
        controller.retry()
    }

    // MARK: - 引擎

    func chooseEngine(_ choice: EngineChoice) {
        var values = settingsValues
        values.selectedEngineID = SettingsBridge.engineID(for: choice)
        updateSettings(values)
    }

    var activeEngineChoice: EngineChoice {
        let id = controller.engine.model.id
        return SettingsBridge.engineChoice(forID: id) ?? .primary
    }

    /// 核心先更新模型指针，再等待上一模型释放。立即执行同步部分，让下一次按键不必等模型。
    private func applyPendingEngineChange() {
        let choice = controller.settings.engine
        guard !isQuitting, controller.phase == .idle, choice != activeEngineChoice else { return }
        engineWasLoaded = false
        engineMemoryBytes = nil
        engineMemoryBaseline = nil
        let engine: any SpeechEngine
        #if DEBUG
            if DebugDictation.isIsolated, let replacement = testReplacementEngine {
                engine = replacement
            } else {
                engine = EngineSetup.makeEngine(for: choice)
            }
        #else
            engine = EngineSetup.makeEngine(for: choice)
        #endif
        Task.immediate { @MainActor [controller] in await controller.replaceEngine(engine) }
    }

    // MARK: - 设置

    func updateSettings(_ new: SettingsValues) {
        let old = settingsValues
        guard !isResetting, !isQuitting, new != old else { return }
        var accepted = new
        var voice = controller.settings

        if new.hotkeys != old.hotkeys, !applyHotkeySettings(new.hotkeys) {
            accepted.hotkeys = old.hotkeys
        }
        if let choice = SettingsBridge.engineChoice(forID: new.selectedEngineID), modelInstalled[choice] != false {
            voice.engine = choice
        } else {
            accepted.selectedEngineID = old.selectedEngineID
        }
        voice.session.idleUnloadAfter = accepted.modelIdleRelease.seconds
        voice.session.previewEnabled = !accepted.powerSaving
        voice.textProcessing = SettingsBridge.coreTextSettings(from: accepted.text)

        if accepted.hudPosition != old.hudPosition {
            panelPosition = SettingsBridge.panelPosition(from: accepted.hudPosition)
            defaults.set(panelPosition.rawValue, forKey: Keys.panelPosition)
            if !panel.isVisible { applyPanelLayout(caretRect: nil) }
        }
        if accepted.launchAtLogin != old.launchAtLogin {
            updateLoginItem(to: accepted.launchAtLogin)
            accepted.launchAtLogin = old.launchAtLogin
        }
        if accepted.microphoneID != old.microphoneID {
            updateInputDevice(accepted.microphoneID)
        }

        settingsValues = accepted
        if voice != controller.settings {
            controller.settings = voice
            do { try settingsStore.save(voice) } catch { log.error("保存识别设置失败") }
        }
        preferences.temporaryClipboardOnly = accepted.temporaryClipboardOnly
        preferences.microphoneID = accepted.microphoneID
        preferences.save(to: defaults)
        deliveryPolicy.method = accepted.temporaryClipboardOnly ? .clipboardOnly : .paste
        applyPendingEngineChange()
    }

    func refreshLoginItem() { updateLoginItem(to: nil) }

    private func updateLoginItem(to value: Bool?) {
        #if DEBUG
            guard !DebugDictation.isIsolated else { return }
        #endif
        guard !loginItemBusy, !isResetting else { return }
        loginItemBusy = true
        Task {
            let state = await Task.detached(priority: .utility) {
                if let value { LoginItem.update(enabled: value) } else { LoginItem.state() }
            }.value
            loginItem = state
            settingsValues.launchAtLogin = state.enabled
            loginItemBusy = false
        }
    }

    func resetAppData() {
        guard !isResetting, !isQuitting else { return }
        guard controller.phase != .delivering, !loginItemBusy else {
            resetIssue = String(localized: "请在当前操作完成后再清空数据。")
            return
        }
        isResetting = true
        resetIssue = nil
        cancelSession()
        setInputMeter(false)
        Task {
            defer { isResetting = false }
            await inserter.restorePendingClipboard()
            guard !isQuitting else { return }
            let isolation: Bool
            #if DEBUG
                isolation = DebugDictation.isIsolated
            #else
                isolation = false
            #endif
            if !isolation {
                let result = await Task.detached(priority: .utility) {
                    let login = LoginItem.update(enabled: false)
                    let removedLegacyCache = (try? LegacyAppCache.removeSyntheticSpeech()) != nil
                    return (login, removedLegacyCache)
                }.value
                loginItem = result.0
                let loginNeedsAttention = loginItem.enabled || loginItem.issue != nil
                switch (loginNeedsAttention, result.1) {
                case (true, false): resetIssue = String(localized: "设置和词表已清空。登录项和旧调试缓存未能清理。")
                case (true, true): resetIssue = String(localized: "设置和词表已清空。登录项未能移除。")
                case (false, false): resetIssue = String(localized: "设置和词表已清空。旧调试缓存未能清理。")
                case (false, true): break
                }
            }
            guard !isQuitting else { return }
            let domain = isolation ? defaultsDomainForTest : Bundle.main.bundleIdentifier
            if let domain {
                defaults.removePersistentDomain(forName: domain)
            }
            preferences = AppPreferences()
            let voice = VoiceSettings.default
            settingsValues = SettingsValues(launchAtLogin: loginItem.enabled,
                                            selectedEngineID: SettingsBridge.engineID(for: voice.engine),
                                            powerSaving: !voice.session.previewEnabled)
            controller.settings = voice
            deliveryPolicy.method = .paste
            deliveryPolicy.lastOutcome = nil
            panel.resetPosition()
            panelPosition = .default
            applyPanelLayout(caretRect: nil)
            hotkeyConfig = .default
            plan = CapabilityPlan.evaluate(permissions, hotkeys: .default)
            hotkeyError = nil
            if !isolation {
                isCapturingShortcut = false
                hotkeys.suspend()
                applyHotkeys(plan.effectiveHotkeys)
            }
            updateInputDevice(nil)
            applyPendingEngineChange()
            Task.immediate { @MainActor [controller] in await controller.unloadEngine() }
        }
    }

    private var defaultsDomainForTest: String? {
        #if DEBUG
            return DebugDictation.preferencesDomain
        #else
            return nil
        #endif
    }

    func prepareToQuit() {
        guard !isQuitting else { return }
        isQuitting = true
        cancelPendingStart()
        setInputMeter(false)
        placementTask?.cancel()
        hotkeys.suspend()
        controller.shutdown()
        panelModel.previewText = ""
        panelModel.stage = .idle
        panel.hide()
        #if DEBUG
            if DebugDictation.isIsolated {
                testTarget.clear()
                defaults.removePersistentDomain(forName: DebugDictation.preferencesDomain)
            }
        #endif
    }

    /// 首次引导标记为已弹出过。
    func markOnboardingShown() {
        guard !preferences.onboardingShown else { return }
        preferences.onboardingShown = true
        preferences.save(to: defaults)
    }

    func refreshModelStatus() {
        Task {
            let status = await Task.detached(priority: .utility) {
                Dictionary(uniqueKeysWithValues: [EngineChoice.primary, .lightweight].map { ($0, EngineSetup.isInstalled($0)) })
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
        #if DEBUG
            guard !DebugDictation.isIsolated else { return }
        #endif
        guard missingPermission else { return }
        markOnboardingShown()
        windows.show(.onboarding)
    }

    /// 刷新设备列表和默认设备名。仅查询设备属性。
    func refreshMicrophones() {
        #if DEBUG
            if DebugDictation.isIsolated {
                microphones = [MicrophoneOption(id: "fixture-input", name: "隔离测试麦克风")]
                defaultMicrophoneName = "隔离测试麦克风"
                return
            }
        #endif
        microphoneCatalogTask?.cancel()
        microphoneCatalogTask = Task {
            let devices = await MicrophoneAudioSource.inputDevices()
            guard !Task.isCancelled else { return }
            microphones = devices.map { MicrophoneOption(id: $0.id, name: $0.name) }
            defaultMicrophoneName = devices.first(where: \.isSystemDefault)?.name
        }
    }

    private func updateInputDevice(_ id: String?) {
        setInputMeter(false)
        let previous = inputDeviceTask
        inputDeviceTask = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await microphone.setInputDeviceID(id)
            guard !Task.isCancelled else { return }
            inputDeviceTask = nil
        }
        previous?.cancel()
    }

    /// 只有用户主动打开电平检查并且已授权时，设置页才打开输入。
    func setInputMeter(_ enabled: Bool) {
        inputMeterTask?.cancel()
        inputMeterTask = nil
        inputTestLevel = 0
        inputMeterEnabled = false
        inputTestIssue = nil
        guard enabled, !isResetting, !isQuitting else { return }
        #if DEBUG
            guard !DebugDictation.isIsolated else {
                inputTestIssue = "隔离测试使用合成音频。"
                return
            }
        #endif
        guard Permissions.status(of: .microphone) == .granted else {
            inputTestIssue = String(localized: "检查输入电平需要麦克风权限。")
            return
        }
        inputMeterEnabled = true
        inputMeterTask = Task {
            do {
                let levels = try await microphone.inputLevels()
                for await level in levels {
                    guard !Task.isCancelled else { return }
                    inputTestLevel = level
                }
            } catch {
                if !Task.isCancelled { inputTestIssue = String(localized: "无法读取输入电平，请检查所选设备。") }
            }
            guard !Task.isCancelled else { return }
            inputTestLevel = 0
            inputMeterEnabled = false
            inputMeterTask = nil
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
        var activePreviewEnabled: Bool?
        var isCapturingAudio: Bool
    }

    private func observeSession() {
        let controller = controller
        let snapshots = Observations { @MainActor in
            SessionSnapshot(phase: controller.phase, preview: controller.previewText, engine: controller.engineState,
                            level: controller.audioLevel, duration: controller.recordedDuration,
                            activePreviewEnabled: controller.activePreviewEnabled,
                            isCapturingAudio: controller.isCapturingAudio)
        }
        Task { [weak self] in
            var lastEngine: VoiceCore.EngineState?
            for await snapshot in snapshots {
                guard let self else { return }
                self.apply(snapshot, previousEngine: lastEngine)
                lastEngine = snapshot.engine
            }
        }
    }

    private func apply(_ s: SessionSnapshot, previousEngine: VoiceCore.EngineState?) {
        if s.phase == controller.phase {
            panelModel.previewText = s.phase == .recording || s.phase == .finishing || s.phase == .transcribing ? s.preview : ""
            panelModel.powerSaving = s.activePreviewEnabled == false
            panelModel.captureStarted = s.isCapturingAudio
        }
        panelModel.audioLevel = s.level
        panelModel.recordedDuration = s.duration
        panelModel.engineStatus = switch s.engine {
        case .unloaded: .unloaded
        case .loading: .loading
        case .ready: .ready
        case .failed: .failed
        }
        if previousEngine != s.engine { engineStateChanged(s.engine) }
        if s.phase != observedPhase, s.phase == controller.phase {
            observedPhase = s.phase
            phaseChanged(s.phase)
            sessionLog.notice("会话阶段变化：\(s.phase.logLabel, privacy: .public)")
        }
    }

    /// 模型状态变了：估算占用内存，记下是否加载过。
    private func engineStateChanged(_ state: VoiceCore.EngineState) {
        switch state {
        case .loading:
            if engineMemoryBaseline == nil { engineMemoryBaseline = ProcessMemory.footprint() }
        case .ready:
            engineWasLoaded = true
            refreshEngineMemory()
        case .unloaded:
            if engineWasLoaded { log.notice("模型已从内存释放") }
            engineMemoryBytes = nil
            engineMemoryBaseline = nil
        case .failed:
            engineMemoryBytes = nil
            engineMemoryBaseline = nil
        }
    }

    /// 模型占用 ≈ 进程现在的内存 − 加载前的内存。只是约数（含识别时的缓存），加载前没量到就不报。
    private func refreshEngineMemory() {
        guard controller.engineState == .ready, let baseline = engineMemoryBaseline,
              let now = ProcessMemory.footprint() else { return }
        engineMemoryBytes = max(0, now - baseline)
    }

    private func phaseChanged(_ phase: SessionPhase) {
        // 录音、处理、失败期间才接管 Esc（送达阶段不能取消）。
        setEscapeCapture(phase.isCancellable)
        switch phase {
        case .idle:
            // 送达的提示由 sessionEnded 设置，浮窗自己停一会儿再收起；其余情况直接收起。
            switch panelModel.stage {
            case .delivered, .emptyResult, .cancelled: break
            default: panelModel.stage = .idle
            }
            applyPendingEngineChange()
        case .recording:
            microphonePermissionIssue = false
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
            let title = failure.kind == .delivery ? deliveryFailureTitle : failureTitle(failure)
            panelModel.stage = .failed(kind: kind, message: title, canRetry: failure.canRetry)
        }
    }

    private func sessionEnded(_ event: SessionEvent) {
        #if DEBUG
            if scriptedRunActive, scriptedEvent == nil { scriptedEvent = event }
        #endif
        panelModel.previewText = ""
        switch event {
        case let .delivered(method):
            deliveryBlockReason = nil
            let outcome = deliveryPolicy.lastOutcome
            deliveryPolicy.lastOutcome = nil
            if method == .copiedToClipboard {
                let reason: HUDCopyReason = switch outcome {
                case .copiedToClipboard(.markedText): .finishComposing
                case .copiedToClipboard(.targetChanged): .confirmLocation
                default: .standard
                }
                panelModel.stage = .delivered(.copiedToClipboard(reason: reason))
            } else {
                panelModel.stage = .delivered(.inserted)
            }
            refreshEngineMemory()
            sessionLog.notice("会话结束：已送达，方式=\(String(describing: method), privacy: .public)")
        case .emptyResult:
            panelModel.stage = .emptyResult
            sessionLog.notice("会话结束：没有识别到文字")
        case .cancelled:
            deliveryBlockReason = nil
            placementTask?.cancel()
            placementTask = nil
            panelModel.stage = panel.isVisible ? .cancelled : .idle
            sessionLog.notice("会话结束：已取消")
        case let .failed(failure):
            if case let .blocked(reason) = deliveryPolicy.lastOutcome { deliveryBlockReason = reason }
            deliveryPolicy.lastOutcome = nil
            // 原因是程序自己的固定代号，不含用户内容。
            sessionLog.notice("会话失败：\(String(describing: failure.kind), privacy: .public)，原因=\(failure.audioReason?.rawValue ?? "无", privacy: .public)，可重试=\(failure.canRetry)")
        }
    }

    private var deliveryFailureTitle: String {
        switch deliveryBlockReason {
        case .secureInput: String(localized: "请切换到普通输入框后重试")
        case .clipboardUnavailable: String(localized: "剪贴板暂时无法借用")
        case .deliveryUncertain: String(localized: "请核对输入框后重试")
        default: failureTitle(.delivery)
        }
    }

    private func panelClosed() {
        switch panelModel.stage {
        case .delivered, .emptyResult, .cancelled:
            panelModel.previewText = ""
            panelModel.stage = .idle
        default: break
        }
    }

    // MARK: - 浮窗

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
            if DebugDictation.isIsolated {
                applyPanelLayout(caretRect: debugCaretOverride)
                return
            }
        #endif
        placementTask = Task { [weak self] in
            let started = ContinuousClock.now
            let lookup = await CaretLocator.lookup()
            guard let self, !Task.isCancelled else { return }
            let screens = NSScreen.screens.map(\.frame)
            // 光标框是否可用（有高度、不过大、在某块屏幕上）沿用 SystemKit 的判断。
            let anchor = CaretPlacement.anchor(preference: preference, lookup: lookup, screens: screens)
            let caretRect: CGRect? = if case let .near(rect, _) = anchor { rect } else { nil }
            self.placementTask = nil
            self.applyPanelLayout(caretRect: caretRect)
            let ms = Int((ContinuousClock.now - started) / .milliseconds(1))
            self.log.notice("浮窗位置：\(self.panelModel.placement.rawValue, privacy: .public)，耗时=\(ms)毫秒")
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
        @ObservationIgnored private var debugCaretOverride: CGRect?

        func debugSetCaret(_ name: String) {
            guard DebugDictation.isIsolated, let frame = NSScreen.main?.visibleFrame else { return }
            switch name {
            case "above": debugCaretOverride = CGRect(x: frame.midX, y: frame.minY + 10, width: 2, height: 18)
            case "below": debugCaretOverride = CGRect(x: frame.midX, y: frame.midY, width: 2, height: 18)
            default: debugCaretOverride = nil
            }
        }

        func debugShowPanel(_ sample: String) {
            guard DebugDictation.isIsolated, controller.phase == .idle else { return }
            let short = "今天下午三点在三楼会议室"
            let long = "今天下午三点在三楼会议室讨论语音输入法的发布计划，请大家准时参加。"
            placePanelForNewSession()
            panelModel.engineStatus = .ready
            panelModel.previewText = ""
            panelModel.audioLevel = 0.4
            panelModel.recordedDuration = 9
            panelModel.powerSaving = false
            panelModel.captureStarted = true
            switch sample {
            case "loading": panelModel.engineStatus = .loading; panelModel.stage = .recording
            case "listening": panelModel.stage = .recording
            case "preview": panelModel.previewText = short; panelModel.stage = .recording
            case "previewLong": panelModel.previewText = long; panelModel.stage = .recording
            case "processing": panelModel.previewText = short; panelModel.stage = .processing
            case "typed": panelModel.stage = .delivered(.inserted)
            case "copied": panelModel.stage = .delivered(.copiedToClipboard(reason: .standard))
            case "copiedComposing": panelModel.stage = .delivered(.copiedToClipboard(reason: .finishComposing))
            case "copiedTarget": panelModel.stage = .delivered(.copiedToClipboard(reason: .confirmLocation))
            case "empty": panelModel.stage = .emptyResult
            case "failed": panelModel.stage = .failed(kind: .recognition, message: "", canRetry: true)
            case "micLost":
                panelModel.stage = .failed(kind: .microphoneInterrupted,
                                           message: Self.audioFailureTitle(.deviceDisconnected), canRetry: true)
            default: panelModel.stage = .idle
            }
        }

        static let debugPanelSamples = ["loading", "listening", "preview", "previewLong", "processing", "typed", "copied", "copiedComposing", "copiedTarget",
                                        "empty", "failed", "micLost", "hide"]

        func debugSetAppearance(_ name: String) {
            NSApp.appearance = switch name {
            case "light": NSAppearance(named: .aqua)
            case "dark": NSAppearance(named: .darkAqua)
            default: nil
            }
        }

        var settingsSummary: String {
            "选定引擎=\(settingsValues.selectedEngineID) 实际引擎=\(activeEngineChoice) 引擎已加载=\(controller.engineState == .ready) 闲置=\(settingsValues.modelIdleRelease.rawValue) 阶段=\(controller.phase.logLabel) 权限=\(permissions) 临时复制=\(preferences.temporaryClipboardOnly) 快捷键=\(hotkeyConfig.summary) 快捷键问题=\(hotkeyError != nil)"
        }

        func debugCheckSettings() async {
            guard DebugDictation.isIsolated, controller.phase == .idle, !isResetting, !isQuitting else { return }
            let old = Data("""
                {"restoreClipboard":false,"preloadModel":true,"launchAtLogin":true,"punctuation":"fullWidth",
                 "microphoneID":"fixture-microphone","onboardingShown":true}
                """.utf8)
            defaults.set(old, forKey: AppPreferences.key)
            let prefs = AppPreferences.load(from: defaults)
            var migrated = VoiceSettings.default
            SettingsBridge.migratePreferences(&migrated, store: settingsStore, preferences: prefs, defaults: defaults)
            let rewritten = defaults.data(forKey: AppPreferences.key)
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let migrationOK = !prefs.temporaryClipboardOnly && prefs.microphoneID == "fixture-microphone"
                && prefs.onboardingShown && rewritten?["restoreClipboard"] == nil && rewritten?["preloadModel"] == nil
                && rewritten?["launchAtLogin"] == nil && rewritten?["punctuation"] == nil
                && settingsStore.load().textProcessing.punctuation == .fullWidth

            var changed = settingsValues
            changed.temporaryClipboardOnly = true
            changed.hudPosition = .aboveDock
            changed.text.replacements = [.init(from: "样本甲", to: "样本乙")]
            updateSettings(changed)
            let settingsOK = AppPreferences.load(from: defaults).temporaryClipboardOnly
                && settingsStore.load().textProcessing.replacements.count == 1 && panelPosition == .bottom
            resetAppData()
            let deadline = ContinuousClock.now + .seconds(3)
            while isResetting, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
            let resetOK = !isResetting && (defaults.persistentDomain(forName: DebugDictation.preferencesDomain) ?? [:]).isEmpty
                && !settingsValues.temporaryClipboardOnly && settingsValues.text.replacements.isEmpty
                && settingsValues.modelIdleRelease == .seconds30 && activeEngineChoice == .primary
            let fixtures = await Task.detached {
                (DebugSettingsCheck.legacyCacheRemoval(), DebugSettingsCheck.previewIntervalMigration())
            }.value
            let (cache, preview) = fixtures
            DebugDictation.log.notice("隔离设置检查：偏好迁移=\(migrationOK) 设置落盘=\(settingsOK) 清空=\(resetOK) 旧缓存=\(cache.removed) 链接防护=\(cache.blockedLink)")
            DebugDictation.log.notice("隔离预览迁移：旧默认=\(preview.legacyDefault) 自定义=\(preview.custom) 已迁移=\(preview.versioned)")
        }

        func debugCheckStartDuringTransition() async {
            guard DebugDictation.isIsolated, !scriptedRunActive, !isQuitting, controller.phase == .idle else { return }
            scriptedRunActive = true
            scriptedEvent = nil
            let initialChoice = controller.settings.engine
            let oldUnload = DebugStepGate()
            let newLoad = DebugStepGate()
            let priorClipboard = DebugStepGate()
            let old = DebugGatedEngine(model: .qwen3ASR1_7B8bit, unloadGate: oldUnload)
            let next = DebugGatedEngine(model: EngineModel(id: "simulated", displayName: "隔离测试", approximateBytes: 0),
                                        loadGate: newLoad)
            defer {
                scriptedRunActive = false
                scriptedEvent = nil
                testReplacementEngine = nil
                if controller.phase != .idle { cancelSession() }
                testTarget.clear()
                chooseEngine(initialChoice)
            }
            await controller.replaceEngine(old)
            await deliveryPolicy.clipboardCleanup?.value
            deliveryPolicy.clipboardCleanup = Task { await priorClipboard.wait() }
            testReplacementEngine = next
            testTarget.open()
            var samples = Array(repeating: Float(0.125), count: SpeechAudio.sampleRate)
            samples[0] = DebugGatedEngine.firstSample
            await scriptedInput.setSamples(samples)
            chooseEngine(.simulated)
            requestRecording()
            let installedImmediately = controller.phase == .recording && controller.engine === next

            let capturedWhileUnloading = await debugWait {
                let unloading = await oldUnload.hasWaiter
                return unloading && controller.recordedDuration > 0
            }
            await oldUnload.allow()
            let capturedWhileLoading = await debugWait {
                let loading = await newLoad.hasWaiter
                return loading && controller.recordedDuration >= 0.2
            }
            controller.stop()
            await newLoad.allow()
            let heldDelivery = await debugWait {
                let cleaning = await priorClipboard.hasWaiter
                return cleaning && controller.phase == .delivering && scriptedEvent == nil && testTarget.deliveries == 0
            }
            await priorClipboard.allow()
            deliveryPolicy.clipboardCleanup = nil
            let delivered = await debugWait { scriptedEvent == .delivered(.inserted) && testTarget.deliveries == 1 }
            let keptFirstSample = await next.keptFirstSample
            DebugDictation.log.notice("隔离开头检查：立即录音=\(installedImmediately) 卸载中录音=\(capturedWhileUnloading) 加载中录音=\(capturedWhileLoading) 送达等恢复=\(heldDelivery) 首样未丢=\(keptFirstSample) 单次送达=\(delivered)")
        }

        private func debugWait(_ predicate: () async -> Bool) async -> Bool {
            let expiry = ContinuousClock.now + .seconds(3)
            while !isQuitting, ContinuousClock.now < expiry {
                if await predicate() { return true }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return false
        }

        func runScriptedSession(_ samples: [Float]) async {
            guard DebugDictation.isIsolated, !scriptedRunActive, !isQuitting, !isResetting, controller.phase == .idle else { return }
            scriptedRunActive = true
            scriptedEvent = nil
            defer {
                scriptedEvent = nil
                scriptedRunActive = false
                testTarget.clear()
            }
            guard !isQuitting, !isResetting, controller.phase == .idle else { return }
            testTarget.open()
            await scriptedInput.setSamples(samples)
            guard !isQuitting, !isResetting else {
                await scriptedInput.discardQueuedSamples()
                return
            }
            let start = ContinuousClock.now
            requestRecording()
            try? await Task.sleep(for: .seconds(Double(samples.count) / 16_000 + 0.3))
            if scriptedEvent == nil { controller.stop() }
            let stop = ContinuousClock.now
            while !isQuitting, scriptedEvent == nil, ContinuousClock.now - stop < .seconds(60) {
                try? await Task.sleep(for: .milliseconds(40))
            }
            let delivered = scriptedEvent == .delivered(.inserted)
            let elapsed = Int((ContinuousClock.now - start) / .milliseconds(1))
            DebugDictation.log.notice("隔离合成听写完成：已送达=\(delivered)，耗时=\(elapsed)毫秒")
            if !delivered { controller.cancel() }
            await scriptedInput.discardQueuedSamples()
            try? await Task.sleep(for: .milliseconds(600))
        }

        /// 隔离进程里用真实麦克风走一遍"开始、录几秒、结束"。文字写进专用测试窗口，日志只记结果和数字。
        func runMicrophoneSession(seconds: Double) async {
            guard DebugDictation.usesRealMicrophone, !scriptedRunActive, !isQuitting, !isResetting else { return }
            if case .failed = controller.phase { cancelSession() }
            guard controller.phase == .idle else { return }
            scriptedRunActive = true
            scriptedEvent = nil
            defer {
                scriptedEvent = nil
                scriptedRunActive = false
                testTarget.clear()
            }
            testTarget.open()
            let engineWasReady = controller.engineState == .ready
            let start = ContinuousClock.now
            requestRecording()
            try? await Task.sleep(for: .seconds(seconds))
            if scriptedEvent == nil, controller.phase == .recording { controller.stop() }
            let stop = ContinuousClock.now
            while !isQuitting, scriptedEvent == nil, startTask != nil || controller.phase != .idle,
                  ContinuousClock.now - stop < .seconds(60) {
                try? await Task.sleep(for: .milliseconds(40))
            }
            let result = switch scriptedEvent {
            case .delivered: "已送达"
            case .emptyResult: "没有识别到文字"
            case .cancelled: "已取消"
            case let .failed(failure): "失败(\(failure.kind))"
            case nil: "没有结果"
            }
            let recorded = String(format: "%.1f", controller.recordedDuration)
            let elapsed = Int((ContinuousClock.now - start) / .milliseconds(1))
            DebugDictation.log.notice("隔离真实麦克风听写完成：结果=\(result, privacy: .public)，录音=\(recorded, privacy: .public)秒，开始时模型已就绪=\(engineWasReady)，耗时=\(elapsed)毫秒")
            if controller.phase != .idle { cancelSession() }
            try? await Task.sleep(for: .milliseconds(600))
        }
    #endif
}

/// 只记录阶段，不把错误详情连同会话状态写进日志。
private extension SessionPhase {
    var logLabel: String {
        switch self {
        case .idle: "空闲"
        case .recording: "录音"
        case .finishing: "收尾"
        case .transcribing: "识别"
        case .delivering: "送达"
        case .failed: "失败"
        }
    }
}

@MainActor
private final class DeliveryPolicy {
    var method: TextInserter.Method = .paste
    var lastOutcome: TextInserter.Outcome?
    var clipboardCleanup: Task<Void, Never>?
}


/// 音频无需等待剪贴板恢复。只有后一次结果真正送达前，才让上一次恢复先完成。
private struct ClipboardOrderedDelivery: TextDelivering {
    let target: any TextDelivering
    let pendingCleanup: @MainActor @Sendable () -> Task<Void, Never>?

    func deliver(_ text: String) async throws -> DeliveryMethod {
        let cleanup = await pendingCleanup()
        await cleanup?.value
        try Task.checkCancellation()
        return try await target.deliver(text)
    }
}
