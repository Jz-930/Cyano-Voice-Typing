import AppKit
import SystemKit
import VoiceCore
import VoiceUI

extension AppModel {
    var engineOptions: [EngineOption] {
        [(EngineModel.qwen3ASR1_7B8bit, EngineTier.full), (.qwen3ASR0_6B8bit, .light)].map { model, tier in
            let state = engineOptionState(for: .qwen(modelID: model.id))
            return EngineOption(id: model.id, tier: tier, state: state,
                                sizeLabel: ByteText.string(model.approximateBytes),
                                memoryBytes: state == .ready ? engineMemoryBytes : nil)
        }
    }

    private func engineOptionState(for choice: EngineChoice) -> VoiceUI.EngineState {
        guard modelInstalled[choice] ?? true else { return .notDownloaded }
        guard choice == activeEngineChoice else { return .downloaded }
        switch controller.engineState {
        case .unloaded: return engineWasLoaded ? .released : .downloaded
        case .loading: return .loading(progress: nil)
        case .ready: return .ready
        case .failed: return .failed(message: String(localized: "请检查应用安装后重试。"))
        }
    }

    var menuState: MenuBarState {
        let effective = SettingsBridge.hotkeySettings(from: plan.effectiveHotkeys, base: settingsValues.hotkeys)
        return MenuBarState(activity: menuActivity,
                            hotkeyLabel: HotkeyDisplay.primaryLabel(effective),
                            engines: engineOptions,
                            selectedEngineID: settingsValues.selectedEngineID,
                            microphones: microphones,
                            selectedMicrophoneID: settingsValues.microphoneID,
                            systemDefaultMicrophoneName: defaultMicrophoneName)
    }

    private var menuActivity: MenuBarActivity {
        switch controller.phase {
        case .recording: return .listening
        case .finishing, .transcribing, .delivering: return .processing
        case let .failed(failure): return .needsAttention(failureTitle(failure.kind))
        case .idle:
            if controller.engineState == .loading { return .loadingModel(progress: nil) }
            if let issue = attentionIssue { return .needsAttention(issue) }
            return .idle
        }
    }

    private var attentionIssue: String? {
        if permissions.microphone != .granted { return String(localized: "需要麦克风权限") }
        if modelInstalled[controller.settings.engine] == false { return String(localized: "安装包缺少识别模型") }
        if permissions.accessibility != .granted { return String(localized: "需要辅助功能权限") }
        return hotkeyIssue
    }

    func failureTitle(_ kind: SessionFailure.Kind) -> String {
        switch kind {
        case .audioStart: String(localized: "麦克风不可用")
        case .audioInterrupted: String(localized: "麦克风连接已中断")
        case .engineLoad: String(localized: "无法加载识别模型")
        case .recognition: String(localized: "识别失败")
        case .delivery: String(localized: "送达失败")
        }
    }

    var menuActions: MenuBarActions {
        MenuBarActions(
            toggleDictation: { [weak self] in self?.toggleSession() },
            selectEngine: { [weak self] id in
                guard let self else { return }
                var values = settingsValues
                values.selectedEngineID = id
                updateSettings(values)
            },
            selectMicrophone: { [weak self] id in
                guard let self else { return }
                var values = settingsValues
                values.microphoneID = id
                updateSettings(values)
            },
            openSettings: { [weak self] in
                self?.refreshMicrophones()
                self?.refreshLoginItem()
                self?.windows.show(.settings)
            },
            quit: { NSApplication.shared.terminate(nil) }
        )
    }

    var settingsStatus: SettingsStatus {
        SettingsStatus(engines: engineOptions,
                       microphones: microphones,
                       systemDefaultMicrophoneName: defaultMicrophoneName ?? "",
                       inputLevel: Double(max(inputTestLevel, dictationInputLevel)),
                       inputMeterEnabled: inputMeterEnabled,
                       inputTestIssue: inputTestIssue,
                       permissions: SettingsBridge.permissionItems(from: permissions),
                       appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                       loginItemIssue: loginItem.issue,
                       loginItemBusy: loginItemBusy,
                       resetIssue: resetIssue,
                       hotkeyIssue: hotkeyIssue,
                       thirdPartyNotices: thirdPartyNotices)
    }

    private var dictationInputLevel: Float {
        switch controller.phase {
        case .recording, .finishing: controller.audioLevel
        default: 0
        }
    }

    var settingsActions: SettingsActions {
        SettingsActions(
            requestPermission: { [weak self] kind in self?.request(kind) },
            setInputMeter: { [weak self] enabled in self?.setInputMeter(enabled) },
            setShortcutCapture: { [weak self] capturing in self?.setShortcutCapture(capturing) ?? false },
            resetData: { [weak self] in self?.resetAppData() },
            showOnboarding: { [weak self] in self?.windows.show(.onboarding) },
            open: { [weak self] link in self?.open(link) }
        )
    }

    private func request(_ kind: VoiceUI.PermissionKind) {
        guard let systemKind = SystemKit.PermissionKind(rawValue: kind.rawValue) else { return }
        request(systemKind)
    }

    private func open(_ link: SettingsLink) {
        #if DEBUG
            guard !DebugDictation.isIsolated else { return }
        #endif
        switch link {
        case .website:
            if let url = URL(string: "https://github.com/Jz-930/Cyano-Voice-Typing") { NSWorkspace.shared.open(url) }
        }
    }

    var onboardingState: OnboardingState {
        let effective = SettingsBridge.hotkeySettings(from: plan.effectiveHotkeys, base: settingsValues.hotkeys)
        return OnboardingState(permissions: SettingsBridge.permissionItems(from: permissions),
                               hotkeyInstruction: HotkeyDisplay.instruction(effective))
    }

    var onboardingActions: OnboardingActions {
        OnboardingActions(
            requestPermission: { [weak self] kind in self?.request(kind) },
            later: { [weak self] in self?.windows.close(.onboarding) },
            finish: { [weak self] in self?.windows.close(.onboarding) }
        )
    }
}
