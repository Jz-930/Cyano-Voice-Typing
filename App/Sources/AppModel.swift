import AppKit
import Observation
import os
import SystemKit

/// 应用外壳的状态与各模块的组装。
///
/// B-01 阶段还没有录音和识别，快捷键驱动的是一个"演示会话"：
/// 按下开始 → 浮窗显示"正在听" → 再按结束 → "正在处理"约 1 秒 → 收起；期间 Esc 取消。
/// 演示会话不会向任何应用输入文字。
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    enum Phase: Equatable {
        case idle
        case listening
        case processing
        case cancelled
    }

    enum TriggerMode: String, CaseIterable, Identifiable {
        case toggle
        case hold
        var id: String { rawValue }
        var title: String { self == .toggle ? "按一下开始、再按一下结束" : "按住说话" }
    }

    /// 菜单里可选的快捷键预设。录制任意快捷键的界面以后由界面线做。
    static let hotkeyPresets: [HotkeyBinding] = [
        .default,
        .combo(keyCode: KeyCodes.space, modifiers: [.control, .option]),
        .combo(keyCode: 0x69, modifiers: []), // F13
        .soloModifier(.rightOption),
        .soloModifier(.rightCommand),
        .soloModifier(.function),
    ]

    private(set) var phase: Phase = .idle
    private(set) var permissions: PermissionSnapshot
    private(set) var plan: CapabilityPlan
    private(set) var preferredHotkey: HotkeyBinding
    private(set) var hotkeyError: String?
    private(set) var lastHotkeyEvent: String?
    private(set) var lastDebugResult: String?
    var triggerMode: TriggerMode {
        didSet { UserDefaults.standard.set(triggerMode.rawValue, forKey: Keys.triggerMode) }
    }

    @ObservationIgnored let hotkeys = HotkeyService()
    @ObservationIgnored let panel = FloatingPanelHost()
    @ObservationIgnored let panelState = PanelState()
    @ObservationIgnored let inserter = TextInserter()
    @ObservationIgnored private let permissionMonitor = PermissionMonitor()
    /// 会话代次：迟到的回调（例如已取消会话的"处理完成"）对不上代次就丢弃。
    @ObservationIgnored private var generation = 0
    /// 本次按压是否刚开始了一次会话（单按修饰键被打断时用来撤销）。
    @ObservationIgnored private var startedByCurrentPress = false
    #if DEBUG
        @ObservationIgnored private var debugTriggers: DebugTriggers?
    #endif

    let log = Logger(subsystem: "com.cyano.voicetyping", category: "app")

    private enum Keys {
        static let hotkey = "hotkey.binding"
        static let triggerMode = "hotkey.triggerMode"
    }

    var menuBarSymbol: String {
        switch phase {
        case .idle, .cancelled: "waveform"
        case .listening: "waveform.circle.fill"
        case .processing: "ellipsis.circle"
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        let preferred = defaults.data(forKey: Keys.hotkey)
            .flatMap { try? JSONDecoder().decode(HotkeyBinding.self, from: $0) } ?? .default
        let snapshot = Permissions.snapshot()
        preferredHotkey = preferred
        triggerMode = defaults.string(forKey: Keys.triggerMode).flatMap(TriggerMode.init(rawValue:)) ?? .toggle
        permissions = snapshot
        plan = CapabilityPlan.evaluate(snapshot, preferredHotkey: preferred)

        panel.setContent(PanelPlaceholderView(state: panelState))
        hotkeys.onEvent = { [weak self] in self?.handleHotkey($0) }
        hotkeys.onEscape = { [weak self] in self?.cancel(reason: "Esc") }
        permissionMonitor.onChange = { [weak self] in self?.permissionsChanged($0) }
        permissionMonitor.start()
        applyHotkeyPlan()
        #if DEBUG
            debugTriggers = DebugTriggers(model: self)
        #endif
        log.notice("启动完成：快捷键=\(self.plan.effectiveHotkey.displayString, privacy: .public) 麦克风=\(self.permissions.microphone.rawValue, privacy: .public) 辅助功能=\(self.permissions.accessibility.rawValue, privacy: .public) 输入监控=\(self.permissions.inputMonitoring.rawValue, privacy: .public)")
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
        let newPlan = CapabilityPlan.evaluate(snapshot, preferredHotkey: preferredHotkey)
        let hotkeyChanged = newPlan.effectiveHotkey != plan.effectiveHotkey
        plan = newPlan
        if hotkeyChanged { applyHotkeyPlan() }
    }

    // MARK: - 快捷键

    func choose(_ binding: HotkeyBinding) {
        let previous = preferredHotkey
        preferredHotkey = binding
        let candidate = CapabilityPlan.evaluate(permissions, preferredHotkey: binding)
        do {
            try hotkeys.activate(candidate.effectiveHotkey)
            plan = candidate
            hotkeyError = candidate.hotkeyFellBack
                ? "“\(binding.displayString)”需要输入监控权限，暂时改用 \(candidate.effectiveHotkey.displayString)"
                : nil
            if let data = try? JSONEncoder().encode(binding) { UserDefaults.standard.set(data, forKey: Keys.hotkey) }
        } catch {
            // 注册失败：保留原设置。
            preferredHotkey = previous
            hotkeyError = "“\(binding.displayString)”不可用：\(error.description)。仍使用 \(hotkeys.binding?.displayString ?? "无")"
            log.error("\(self.hotkeyError ?? "", privacy: .public)")
        }
    }

    private func applyHotkeyPlan() {
        do {
            try hotkeys.activate(plan.effectiveHotkey)
            hotkeyError = plan.hotkeyFellBack
                ? "“\(preferredHotkey.displayString)”需要输入监控权限，暂时改用 \(plan.effectiveHotkey.displayString)"
                : nil
        } catch {
            hotkeyError = "快捷键 \(plan.effectiveHotkey.displayString) 注册失败：\(error.description)"
            log.error("\(self.hotkeyError ?? "", privacy: .public)")
        }
    }

    private func handleHotkey(_ event: HotkeyEvent) {
        lastHotkeyEvent = "\(event) @ \(Date.now.formatted(date: .omitted, time: .standard))"
        log.notice("快捷键事件：\(String(describing: event), privacy: .public)，模式=\(self.triggerMode.rawValue, privacy: .public)，阶段=\(String(describing: self.phase), privacy: .public)")
        switch (triggerMode, event) {
        case (.toggle, .pressed):
            startedByCurrentPress = false
            if phase == .listening { finish() } else if phase != .processing {
                start()
                startedByCurrentPress = true
            }
        case (.toggle, .interrupted):
            if startedByCurrentPress, phase == .listening { cancel(reason: "组合键打断") }
        case (.hold, .pressed):
            if phase != .listening, phase != .processing { start() }
        case (.hold, .released):
            if phase == .listening { finish() }
        case (.hold, .interrupted):
            if phase == .listening { cancel(reason: "组合键打断") }
        case (.toggle, .released):
            break
        }
    }

    // MARK: - 演示会话

    func toggleDemo() {
        if phase == .listening { finish() } else if phase != .processing { start() }
    }

    private func start() {
        generation += 1
        phase = .listening
        panelState.update(.listening)
        panel.show()
        hotkeys.setEscapeCapture(true)
    }

    private func finish() {
        phase = .processing
        panelState.update(.processing)
        let gen = generation
        Task {
            // 演示"继续采集约 1 秒尾音并处理"。
            try? await Task.sleep(for: .seconds(1))
            guard gen == generation, phase == .processing else { return }
            phase = .idle
            hotkeys.setEscapeCapture(false)
            panel.hide()
        }
    }

    func cancel(reason: String) {
        guard phase == .listening || phase == .processing else { return }
        log.notice("会话取消：\(reason, privacy: .public)")
        generation += 1
        phase = .cancelled
        hotkeys.setEscapeCapture(false)
        panelState.update(.cancelled)
        let gen = generation
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard gen == generation else { return }
            phase = .idle
            panel.hide()
        }
    }

    // MARK: - 浮窗

    func showPanel() {
        panelState.update(.listening)
        panel.show()
    }

    func hidePanel() { panel.hide() }
    func resetPanelPosition() { panel.resetPosition() }

    // MARK: - 调试：跨应用输入

    func setDebugResult(_ text: String) { lastDebugResult = text }
}
