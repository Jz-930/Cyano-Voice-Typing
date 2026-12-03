#if DEBUG
import AppKit
import Darwin
import notify
import SystemKit

/// 只在显式启动的隔离调试进程中监听，通知名含本进程 PID。
@MainActor
final class DebugTriggers {
    private var tokens: [Int32] = []
    private let prefix = "com.cyano.voicetyping.dev.debug.\(getpid())."

    init(model: AppModel) {
        register("synthDictation") { [weak model] in
            guard let model else { return }
            DebugDictation.run(model: model)
        }
        register("selfCheckSettings") { [weak model] in
            Task { await model?.debugCheckSettings() }
        }
        register("selfCheckRecordingStart") { [weak model] in
            Task { await model?.debugCheckStartDuringTransition() }
        }
        for seconds in [4, 12] {
            register("micDictation.\(seconds)") { [weak model] in
                Task { await model?.runMicrophoneSession(seconds: Double(seconds)) }
            }
        }
        register("cancel") { [weak model] in model?.cancelSession() }
        register("engine.primary") { [weak model] in model?.chooseEngine(.primary) }
        register("engine.lightweight") { [weak model] in model?.chooseEngine(.lightweight) }
        register("engine.simulated") { [weak model] in model?.chooseEngine(.simulated) }
        for sample in AppModel.debugPanelSamples {
            register("hud." + sample) { [weak model] in model?.debugShowPanel(sample) }
        }
        for name in ["light", "dark", "system"] {
            register("appearance." + name) { [weak model] in model?.debugSetAppearance(name) }
        }
        for name in ["above", "below", "clear"] {
            register("caret." + name) { [weak model] in model?.debugSetCaret(name) }
        }
        for id in WindowRouter.WindowID.allCases {
            register("window." + id.rawValue) { [weak model] in model?.windows.show(id) }
        }
        register("window.close") { [weak model] in
            WindowRouter.WindowID.allCases.forEach { model?.windows.close($0) }
        }
        for (name, seconds) in [("30", 30.0), ("60", 60), ("never", nil)] as [(String, Double?)] {
            register("idle." + name) { [weak model] in
                guard let model else { return }
                var values = model.settingsValues
                values.modelIdleRelease = SettingsBridge.idleRelease(fromSeconds: seconds)
                model.updateSettings(values)
            }
        }
        register("hotkeySystemReserved") { [weak model] in
            model?.choose(HotkeyConfiguration(combo: ComboTrigger(keyCode: KeyCodes.space, modifiers: [.command])))
        }
        register("status") { [weak model] in
            guard let model else { return }
            let panel = model.panel
            var windows = WindowRouter.WindowID.allCases.compactMap { id -> String? in
                guard let window = WindowRouter.window(id), window.isVisible else { return nil }
                return "\(id.rawValue)#\(window.windowNumber)"
            }
            if panel.isVisible { windows.append("panel#\(panel.windowNumber)") }
            DebugDictation.log.notice("隔离状态：\(model.settingsSummary, privacy: .public) 许可条目=\(model.thirdPartyNotices.count) 浮窗可见=\(panel.isVisible) 鼠标穿透=\(panel.ignoresMouseEvents) 摆法=\(model.panelModel.placement.rawValue, privacy: .public) 窗口=\(windows.joined(separator: " "), privacy: .public)")
        }
        register("quit") { NSApp.terminate(nil) }
    }

    private func register(_ name: String, _ action: @escaping @MainActor () -> Void) {
        var token: Int32 = 0
        let status = notify_register_dispatch(prefix + name, &token, .main) { _ in
            MainActor.assumeIsolated { action() }
        }
        if status == NOTIFY_STATUS_OK { tokens.append(token) }
    }

    isolated deinit {
        tokens.forEach { notify_cancel($0) }
    }
}
#endif
