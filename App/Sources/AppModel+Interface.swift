import AppKit
import SystemKit
import VoiceCore
import VoiceUI

// VoiceUI 的菜单、设置窗口、首次引导要的状态和回调。
// 状态都由 AppModel 里可观察的值现算（界面读到哪个值就跟着哪个值刷新），这里不存东西。

extension AppModel {
    // MARK: - 识别引擎（菜单和设置共用）

    /// 用户可选的两个模型，主力在前。模拟引擎只在调试菜单里。
    // TODO(实现方): 这几句说明是 App 里写死的中文，加英文时挪进字符串目录。
    private static let engineCatalog: [(model: EngineModel, tier: String, note: String)] = [
        (.qwen3ASR1_7B8bit, "标准", "准确度最高"),
        (.qwen3ASR0_6B8bit, "轻量", "更快、更省内存，准确度略低"),
    ]

    var engineOptions: [EngineOption] {
        Self.engineCatalog.map { entry in
            let choice = EngineChoice.qwen(modelID: entry.model.id)
            let size = ByteText.string(entry.model.approximateBytes)
            let state = engineOptionState(for: choice)
            return EngineOption(id: entry.model.id,
                                title: "\(entry.tier) · \(entry.model.displayName)",
                                detail: "\(entry.note)，约 \(size)",
                                sizeLabel: size,
                                state: state,
                                memoryBytes: state == .ready ? engineMemoryBytes : nil)
        }
    }

    /// 模型的现状：没下载 / 已下载 / 加载中 / 已加载 / 闲置后已释放 / 失败。
    private func engineOptionState(for choice: EngineChoice) -> VoiceUI.EngineState {
        // 还没查完磁盘时先当作已下载，免得一打开就闪一下"未下载"。
        guard modelInstalled[choice] ?? true else { return .notDownloaded }
        guard choice == controller.settings.engine else { return .downloaded }
        switch controller.engineState {
        case .unloaded: return engineWasLoaded ? .released : .downloaded
        case .loading: return .loading(progress: nil)
        case .ready: return .ready
        case let .failed(reason): return .failed(message: reason)
        }
    }

    // MARK: - 菜单栏

    var menuState: MenuBarState {
        // 写实际启用的快捷键：没有"输入监控"时连按、长按不可用，只剩组合键。
        let effective = SettingsBridge.hotkeySettings(from: plan.effectiveHotkeys, base: settingsValues.hotkeys)
        return MenuBarState(activity: menuActivity,
                            hotkeyLabel: HotkeyDisplay.primaryLabel(effective),
                            hasLastResult: controller.lastDeliveredText?.isEmpty == false,
                            engines: engineOptions,
                            selectedEngineID: settingsValues.selectedEngineID,
                            microphones: [],
                            selectedMicrophoneID: settingsValues.microphoneID,
                            systemDefaultMicrophoneName: defaultMicrophoneName)
    }

    private var menuActivity: MenuBarActivity {
        switch controller.phase {
        case .recording: return .listening
        case .finishing, .transcribing, .delivering: return .processing
        case let .failed(failure): return .needsAttention(failure.message)
        case .idle:
            if controller.engineState == .loading { return .loadingModel(progress: nil) }
            if let issue = attentionIssue { return .needsAttention(issue) }
            return .idle
        }
    }

    /// 空闲时有没有要用户处理的事（缺模型、缺必需的权限），按重要程度取第一件。
    private var attentionIssue: String? {
        if modelInstalled[controller.settings.engine] == false { return "还没有识别模型" }
        if permissions.microphone != .granted { return "需要麦克风权限" }
        if permissions.accessibility != .granted { return "需要辅助功能权限" }
        return nil
    }

    var menuActions: MenuBarActions {
        MenuBarActions(
            toggleDictation: { [weak self] in self?.toggleSession() },
            copyLastResult: { [weak self] in self?.copyLastResult() },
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
            openSettings: { [weak self] in self?.windows.show(.settings) },
            quit: { NSApplication.shared.terminate(nil) }
        )
    }

    /// 菜单"复制上次结果"。用户主动点的，直接放进剪贴板，不恢复。
    func copyLastResult() {
        guard let text = controller.lastDeliveredText, !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        log.notice("已把上次结果复制到剪贴板：\(text.count) 字")
    }

    // MARK: - 设置窗口

    var settingsStatus: SettingsStatus {
        SettingsStatus(engines: engineOptions,
                       // TODO(实现方): 输入设备列表和输入电平随真实麦克风采集一起接（`setLevelMonitoring`）。
                       microphones: [],
                       systemDefaultMicrophoneName: defaultMicrophoneName ?? "",
                       inputLevel: 0,
                       permissions: SettingsBridge.permissionItems(from: permissions),
                       appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
    }

    var settingsActions: SettingsActions {
        SettingsActions(
            downloadEngine: { [weak self] id in self?.downloadModel(id) },
            cancelDownload: { [weak self] id in self?.log.notice("取消下载 \(id, privacy: .public)：下载尚未实现") },
            requestPermission: { [weak self] kind in self?.request(kind) },
            setLevelMonitoring: { _ in },
            showOnboarding: { [weak self] in self?.windows.show(.onboarding) },
            open: { [weak self] link in self?.open(link) }
        )
    }

    /// 界面上的权限种类和 SystemKit 的同名类型一一对应。
    func request(_ kind: VoiceUI.PermissionKind) {
        guard let systemKind = SystemKit.PermissionKind(rawValue: kind.rawValue) else { return }
        request(systemKind)
    }

    // TODO(实现方): 模型下载还没有（核心线《交给实现方的活》第 5、8 条：下到临时目录、校验后原子替换，报进度）。
    //   做好后在这里启动下载，并把进度填进 `engineOptionState`（`.downloading(fraction:)`）和首次引导的 `.preparing`。
    private func downloadModel(_ id: String) {
        log.notice("下载模型 \(id, privacy: .public)：尚未实现。开发期把模型放到 \(EngineSetup.modelsRoot.path, privacy: .public)")
        refreshModelStatus()
    }

    private func open(_ link: SettingsLink) {
        switch link {
        case .website:
            if let url = URL(string: "https://github.com/Jz-930/Cyano-Voice-Typing") { NSWorkspace.shared.open(url) }
        case .acknowledgements:
            // TODO(实现方): 致谢页（用到的开源库和模型的许可）还没有内容。
            log.notice("致谢页尚未实现")
        }
    }

    // MARK: - 首次引导

    var onboardingState: OnboardingState {
        // 引导里准备的是当前选的模型；选的是模拟引擎时按主力模型报。
        let model = EngineModel.supported.first { EngineChoice.qwen(modelID: $0.id) == controller.settings.engine }
            ?? .qwen3ASR1_7B8bit
        let installed = modelInstalled[.qwen(modelID: model.id)] ?? false
        let effective = SettingsBridge.hotkeySettings(from: plan.effectiveHotkeys, base: settingsValues.hotkeys)
        return OnboardingState(
            permissions: SettingsBridge.permissionItems(from: permissions),
            model: OnboardingModelStatus(name: model.displayName,
                                         phase: installed ? .ready : .waiting(totalBytes: model.approximateBytes)),
            hotkeyInstruction: HotkeyDisplay.instruction(effective)
        )
    }

    var onboardingActions: OnboardingActions {
        OnboardingActions(
            requestPermission: { [weak self] kind in self?.request(kind) },
            prepareModel: { [weak self] in
                guard let self else { return }
                downloadModel(SettingsBridge.engineID(for: controller.settings.engine))
            },
            later: { [weak self] in self?.windows.close(.onboarding) },
            finish: { [weak self] in self?.windows.close(.onboarding) }
        )
    }
}
