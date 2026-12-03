import AppKit
import Observation
import os
import SystemKit

/// 应用外壳：持有各模块，把快捷键、听写会话、浮窗、文字输入串起来。
///
/// 现在的会话是 `DemoDictationSession`（不录音），用来验证整条链路；B-02 换成真实会话。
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

    private(set) var dictation: DictationState = .idle
    private(set) var permissions: PermissionSnapshot
    private(set) var plan: CapabilityPlan
    private(set) var hotkeyConfig: HotkeyConfiguration
    private(set) var hotkeyError: String?
    private(set) var lastHotkeyAction: String?
    private(set) var lastDebugResult: String?
    private(set) var panelMode: PanelPlacementMode = .capsule

    @ObservationIgnored let hotkeys = HotkeyService()
    @ObservationIgnored let panel = FloatingPanelHost()
    @ObservationIgnored let inserter = TextInserter()
    @ObservationIgnored private let panelModel = PanelModel()
    @ObservationIgnored private let session: DictationSession = DemoDictationSession()
    @ObservationIgnored private let panelFactory: PanelContentFactory = PlaceholderPanelFactory()
    @ObservationIgnored private let permissionMonitor = PermissionMonitor()
    #if DEBUG
        @ObservationIgnored private var debugTriggers: DebugTriggers?
    #endif

    let log = Logger(subsystem: "com.cyano.voicetyping", category: "app")

    private enum Keys {
        static let hotkeys = "hotkey.configuration"
    }

    var menuBarSymbol: String {
        switch dictation {
        case .listening: "waveform.circle.fill"
        case .processing: "ellipsis.circle"
        default: "waveform"
        }
    }

    var isActive: Bool {
        switch dictation {
        case .listening, .processing: true
        default: false
        }
    }

    private init() {
        let saved = UserDefaults.standard.data(forKey: Keys.hotkeys)
            .flatMap { try? JSONDecoder().decode(HotkeyConfiguration.self, from: $0) } ?? .default
        let snapshot = Permissions.snapshot()
        hotkeyConfig = saved
        permissions = snapshot
        plan = CapabilityPlan.evaluate(snapshot, hotkeys: saved)

        panel.setContent(panelFactory.makeContent(model: panelModel))
        panelMode = panel.setMode(.island) // 主形态"上岛"；没有开孔的屏幕自动退回胶囊
        session.onStateChange = { [weak self] in self?.sessionChanged($0) }
        hotkeys.onAction = { [weak self] in self?.handleHotkey($0) }
        hotkeys.onEscape = { [weak self] in self?.session.cancel() }
        permissionMonitor.onChange = { [weak self] in self?.permissionsChanged($0) }
        permissionMonitor.start()
        applyHotkeys(plan.effectiveHotkeys)
        #if DEBUG
            debugTriggers = DebugTriggers(model: self)
        #endif
        log.notice("启动完成：快捷键=\(self.plan.effectiveHotkeys.summary, privacy: .public) 麦克风=\(self.permissions.microphone.rawValue, privacy: .public) 辅助功能=\(self.permissions.accessibility.rawValue, privacy: .public) 输入监控=\(self.permissions.inputMonitoring.rawValue, privacy: .public)")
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
        log.notice("快捷键动作：\(String(describing: action), privacy: .public)，当前=\(String(describing: self.dictation), privacy: .public)")
        switch action {
        case .toggle:
            toggleSession()
        case .holdBegan:
            if !isActive { session.start() }
        case .holdEnded:
            if case .listening = dictation { session.finish() }
        case .holdCancelled:
            session.cancel()
        }
    }

    func toggleSession() {
        switch dictation {
        case .listening: session.finish()
        case .processing: break
        default: session.start()
        }
    }

    // MARK: - 会话状态 → 浮窗、Esc、文字输入

    private func sessionChanged(_ state: DictationState) {
        dictation = state
        panelModel.update(state)
        switch state {
        case .listening, .processing:
            hotkeys.setEscapeCapture(true) // 录音和处理期间才接管 Esc
            panel.show()
        case let .finished(text):
            hotkeys.setEscapeCapture(false)
            panel.hide()
            commit(text)
        case .failed:
            hotkeys.setEscapeCapture(false)
            // TODO(实现方): 失败时浮窗保持显示并提供"重试"，录音由会话保留。
        case .cancelled:
            hotkeys.setEscapeCapture(false)
        case .idle:
            hotkeys.setEscapeCapture(false)
            panel.hide()
        }
    }

    /// 最终文字只提交一次。
    private func commit(_ text: String) {
        guard !text.isEmpty else { return }
        let method: TextInserter.Method = plan.insertionMode == .paste ? .paste : .clipboardOnly
        Task {
            let outcome = await inserter.insert(text, method: method)
            if case let .copiedToClipboard(reason) = outcome {
                log.notice("文字已留在剪贴板：\(reason.rawValue, privacy: .public)")
                // TODO(实现方): 在浮窗或通知里提示"已复制，请按 ⌘V 粘贴"及原因（安全输入框 / 缺辅助功能权限）。
            }
        }
    }

    // MARK: - 浮窗

    func showPanel() {
        panelModel.update(.listening(preview: "浮窗占位"))
        panel.show()
    }

    func hidePanel() { panel.hide() }
    func setPanelMode(_ mode: PanelPlacementMode) { panelMode = panel.setMode(mode) }
    func resetPanelPosition() { panel.resetPosition() }

    // MARK: - 调试

    func setDebugResult(_ text: String) { lastDebugResult = text }
}
