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
        let sessionPowerSaving = controller.phase == .recording ? controller.activePreviewEnabled.map { !$0 } : nil
        return MenuBarState(activity: menuActivity,
                            hotkeyLabel: HotkeyDisplay.primaryLabel(effective),
                            engines: engineOptions,
                            selectedEngineID: settingsValues.selectedEngineID,
                            microphones: microphones,
                            selectedMicrophoneID: settingsValues.microphoneID,
                            systemDefaultMicrophoneName: defaultMicrophoneName,
                            powerSaving: settingsValues.powerSaving,
                            sessionPowerSaving: sessionPowerSaving)
    }

    private var menuActivity: MenuBarActivity {
        switch controller.phase {
        case .recording: return .listening
        case .finishing, .transcribing, .delivering: return .processing
        case let .failed(failure): return .needsAttention(failureTitle(failure))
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

    /// 失败提示的标题：麦克风一侧有具体原因时说具体原因，否则用这一类失败的说法。
    func failureTitle(_ failure: SessionFailure) -> String {
        failure.audioReason.map(Self.audioFailureTitle) ?? failureTitle(failure.kind)
    }

    /// 录音失败原因的人话。都是固定的短句。
    static func audioFailureTitle(_ reason: AudioFailureReason) -> String {
        switch reason {
        case .permissionDenied: String(localized: "需要麦克风权限")
        case .deviceNotFound: String(localized: "找不到输入设备")
        case .deviceOpenFailed: String(localized: "输入设备打不开")
        case .formatUnsupported: String(localized: "输入设备的格式不支持")
        case .busy: String(localized: "上一次录音还没结束")
        case .deviceDisconnected: String(localized: "输入设备已断开")
        case .deviceSwitched: String(localized: "输入设备已更换")
        case .captureRestartFailed: String(localized: "输入设备重新接入失败")
        case .noAudio: String(localized: "麦克风没有声音")
        case .processingFailed: String(localized: "录音处理出错")
        }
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
            setPowerSaving: { [weak self] enabled in
                guard let self else { return }
                var values = settingsValues
                values.powerSaving = enabled
                updateSettings(values)
            },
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
