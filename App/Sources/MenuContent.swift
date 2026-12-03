import SwiftUI
import SystemKit

/// 菜单栏菜单。B-01 阶段以验证系统能力为主，正式的设置界面由界面线另做。
struct MenuContent: View {
    let model: AppModel

    var body: some View {
        Text("Cyano Voice Typing（开发版）")
        Text(statusLine)

        Divider()

        Menu("权限") {
            ForEach(PermissionKind.allCases, id: \.self) { kind in
                let status = model.permissions[kind]
                Button("\(kind.displayName)：\(status.title)\(status == .granted ? "" : " — 去授权…")") {
                    model.request(kind)
                }
                .disabled(status == .granted)
            }
            Divider()
            ForEach(PermissionKind.allCases, id: \.self) { kind in
                Button("打开“\(kind.displayName)”设置页") { Permissions.openSettings(for: kind) }
            }
            Button("重新检查") { model.refreshPermissions() }
        }

        Menu("快捷键：\(model.plan.effectiveHotkeys.summary)") {
            ForEach(AppModel.hotkeyPresets, id: \.title) { preset in
                Toggle(preset.title, isOn: Binding(
                    get: { model.hotkeyConfig == preset.config },
                    set: { if $0 { model.choose(preset.config) } }
                ))
            }
            if let action = model.lastHotkeyAction {
                Divider()
                Text("最近一次：\(action)")
            }
        }
        if let error = model.hotkeyError {
            Text("⚠︎ \(error)")
        }
        if !model.plan.missing.isEmpty {
            Text("⚠︎ 缺少权限：\(model.plan.missing.map(\.displayName).joined(separator: "、"))")
        }

        Menu("浮窗") {
            Button("演示会话：开始 / 结束") { model.toggleSession() }
            Button("显示占位浮窗") { model.showPanel() }
            Button("隐藏浮窗") { model.hidePanel() }
            Button("恢复胶囊默认位置") { model.resetPanelPosition() }
            Divider()
            Toggle("岛（贴摄像头开孔）", isOn: Binding(get: { model.panelMode == .island }, set: { if $0 { model.setPanelMode(.island) } }))
                .disabled(FloatingPanelHost.notch() == nil)
            Toggle("胶囊（程序坞上方）", isOn: Binding(get: { model.panelMode == .capsule }, set: { if $0 { model.setPanelMode(.capsule) } }))
        }

        Menu("调试") {
            ForEach(DebugInsertion.Case.allCases) { c in
                Button("3 秒后向前台应用输入：\(c.title)") { DebugInsertion.run(c, delay: .seconds(3), model: model) }
            }
            if let result = model.lastDebugResult {
                Divider()
                Text(result)
            }
        }

        Divider()
        Button("退出") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var statusLine: String {
        switch model.dictation {
        case .listening: "正在听（演示）· Esc 取消"
        case .processing: "正在处理（演示）"
        default: "空闲 · \(model.plan.effectiveHotkeys.summary)"
        }
    }
}

extension PermissionStatus {
    var title: String {
        switch self {
        case .granted: "已授权"
        case .denied: "未授权"
        case .notDetermined: "未询问"
        }
    }
}
