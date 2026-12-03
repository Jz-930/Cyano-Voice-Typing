#if DEBUG
    import SwiftUI
    import SystemKit
    import VoiceCore

    /// 调试菜单（只在 Debug 构建里，挂在菜单栏菜单最下面的"调试"里）。
    /// 正式的菜单、设置窗口、首次引导来自 VoiceUI；这里留着验证系统能力和主流程用的入口。
    struct DebugMenu: View {
        let model: AppModel

        var body: some View {
            Text("会话：\(String(describing: model.phase)) · 浮窗：\(String(describing: model.panelModel.stage))")
            Text("快捷键：\(model.plan.effectiveHotkeys.summary)")
            if let error = model.hotkeyError {
                Text("⚠︎ \(error)")
            }
            if !model.plan.missing.isEmpty {
                Text("⚠︎ 缺少权限：\(model.plan.missing.map(\.displayName).joined(separator: "、"))")
            }
            if case let .failed(failure) = model.phase {
                Text("⚠︎ \(failure.message)")
                if failure.canRetry { Button("重试（不用重说）") { model.retrySession() } }
                Button("放弃") { model.cancelSession() }
            }

            Divider()

            Button("3 秒后合成语音听写（结果送到前台应用）") {
                DebugDictation.run(delay: .seconds(3), protectClipboard: false, model: model)
            }
            .disabled(model.phase != .idle)
            Button("打开首次引导") { model.windows.show(.onboarding) }

            Menu("识别模型：\(model.controller.engine.model.displayName)") {
                ForEach(EngineSetup.choices, id: \.title) { item in
                    let installed = model.modelInstalled[item.choice]
                    Toggle(item.title + (installed == false ? "（未安装）" : ""), isOn: Binding(
                        get: { model.engineChoice == item.choice },
                        set: { if $0 { model.chooseEngine(item.choice) } }
                    ))
                }
                Divider()
                Text("模型目录：\(EngineSetup.modelsRoot.path)")
                Button("重新检查模型") { model.refreshModelStatus() }
            }
            .disabled(model.phase != .idle)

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

            Menu("快捷键预设") {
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

            Menu("浮窗") {
                // 不经会话直接显示某个状态；位置按当前的浮窗位置设置。
                ForEach(AppModel.debugPanelSamples, id: \.self) { sample in
                    Button("显示：\(sample)") { model.debugShowPanel(sample) }
                }
                Divider()
                // 拿不到光标时放屏幕底部；不提供"菜单栏下方"（D211）。
                ForEach(PanelPositionPreference.allCases, id: \.self) { preference in
                    Toggle(preference.title, isOn: Binding(
                        get: { model.panelPosition == preference },
                        set: { if $0 { model.choosePanelPosition(preference) } }
                    ))
                }
                if let lookup = model.lastCaretLookup {
                    Text("最近一次取光标：\(lookup)")
                }
            }

            Menu("跨应用输入") {
                ForEach(DebugInsertion.Case.allCases) { c in
                    Button("3 秒后向前台应用输入：\(c.title)") { DebugInsertion.run(c, delay: .seconds(3), model: model) }
                }
            }
            if let result = model.lastDebugResult {
                Divider()
                Text(result)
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

    extension PanelPositionPreference {
        var title: String {
            switch self {
            case .followCaret: "位置：跟随文字光标（取不到时放屏幕底部）"
            case .bottom: "位置：固定在屏幕底部"
            }
        }
    }
#endif
