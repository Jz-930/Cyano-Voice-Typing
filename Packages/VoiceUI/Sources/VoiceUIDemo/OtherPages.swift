import AppKit
import SwiftUI
import VoiceUI

// 演示程序的另外三页：菜单栏、设置窗口、首次引导。全部用假数据；按钮点了只改演示里的假状态。

// MARK: - 菜单栏

struct MenuDemo: View {
    @Bindable private var demo = DemoModel.shared
    @State private var log = "还没点过菜单项"
    @State private var engineID: String? = "full"
    @State private var microphoneID: String?
    @State private var powerSaving = DemoOptions.current.powerSaving
    /// 假装的"这次听写开始时用的值"：切到"聆听中"那一刻记下来，之后再改开关就提示"下次听写生效"。
    @State private var sessionPowerSaving: Bool?

    private var state: MenuBarState {
        var s = MenuBarSamples.state(DemoModel.activities[demo.menuActivity].1)
        s.selectedEngineID = engineID
        s.selectedMicrophoneID = microphoneID
        s.powerSaving = powerSaving
        s.sessionPowerSaving = s.activity == .listening ? sessionPowerSaving : nil
        return s
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("菜单栏图标四种样子（模板图像，随菜单栏明暗着色；图形不变）").font(.system(size: 12)).foregroundStyle(.secondary)
            HStack(spacing: 14) {
                ForEach(Array(zip(MenuBarIconStyle.allCases, ["空闲", "模型加载中", "录音中", "需要处理"])), id: \.1) { style, name in
                    iconTile(style, name)
                }
            }
            Divider()
            HStack(spacing: 12) {
                Picker("状态", selection: $demo.menuActivity) {
                    ForEach(Array(DemoModel.activities.enumerated()), id: \.offset) { index, item in Text(item.0).tag(index) }
                }
                .frame(width: 200)
                Menu("点开看菜单") {
                    MenuBarMenu(state: state, actions: actions)
                }
                .frame(width: 130)
                Text("屏幕右上角菜单栏里也有一个真的图标，跟着这里的状态变，可以点开。").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Text(log).font(.system(size: 12)).foregroundStyle(.secondary)
            Text("省电模式：\(powerSaving ? "开" : "关")　小字：\(state.powerSavingNote)　（切到\"聆听中\"后再改开关，小字变成\"下次听写生效\"）")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .frame(height: 300, alignment: .topLeading)
        .onChange(of: demo.menuActivity, initial: true) { _, _ in sessionPowerSaving = powerSaving }
    }

    private var actions: MenuBarActions {
        MenuBarActions(
            toggleDictation: { log = "点了：开始 / 结束听写" },
            setPowerSaving: { powerSaving = $0; log = "省电模式：\($0 ? "打开" : "关闭")" },
            selectEngine: { engineID = $0; log = "选了引擎：\($0)" },
            selectMicrophone: { microphoneID = $0; log = "选了麦克风：\($0 ?? "系统默认")" },
            openSettings: { log = "点了：设置…" },
            quit: { log = "点了：退出（演示里不退出）" }
        )
    }

    /// 在浅、深两条假菜单栏上各放一个图标，看模板着色。
    private func iconTile(_ style: MenuBarIconStyle, _ name: String) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                MenuBarLabel(style: style).foregroundStyle(.black)
                    .frame(width: 56, height: 28).background(Color(white: 0.93))
                MenuBarLabel(style: style).foregroundStyle(.white)
                    .frame(width: 56, height: 28).background(Color(white: 0.14))
            }
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(name).font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - 设置窗口

struct SettingsDemo: View {
    var initialPage: String?
    @State private var values = { var v = SettingsSamples.values; v.powerSaving = DemoOptions.current.powerSaving; return v }()
    @State private var status = DemoOptions.current.modelReleased ? SettingsSamples.released
        : DemoOptions.current.hotkeyBroken ? SettingsSamples.hotkeyBroken : SettingsSamples.status
    @State private var levelOn = false

    var body: some View {
        SettingsView(values: $values, status: status, actions: actions,
                     initialPage: initialPage.flatMap(SettingsPage.init(rawValue:)) ?? .recognition,
                     opensThirdPartyNotices: initialPage == "notices")
            .task(id: levelOn) {
                // 假的输入电平：页面要了才动。
                var t = 0.0
                while levelOn, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(80))
                    t += 0.08
                    status.inputLevel = 0.3 + 0.3 * abs(sin(t * 3.1)) + 0.15 * abs(sin(t * 7.7))
                }
            }
    }

    private var actions: SettingsActions {
        SettingsActions(
            requestPermission: { kind in
                if let i = status.permissions.firstIndex(where: { $0.kind == kind }) { status.permissions[i].state = .granted }
            },
            setInputMeter: { levelOn = $0; status.inputMeterEnabled = $0 },
            showOnboarding: {},
            open: { _ in }
        )
    }
}

// MARK: - 首次引导

struct OnboardingDemo: View {
    @State private var state = OnboardingSamples.inProgress
    @State private var log = " "

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("从哪一刻开始看").foregroundStyle(.secondary)
                Button("刚打开") { state = OnboardingSamples.fresh }
                Button("进行中") { state = OnboardingSamples.inProgress }
                Button("全部就绪") { state = OnboardingSamples.complete }
                Text(log).foregroundStyle(.secondary)
            }
            .font(.system(size: 12))
            .controlSize(.small)
            OnboardingView(state: state, actions: actions)
                .background(Palette.page, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.separator))
                .shadow(color: .black.opacity(0.18), radius: 24, y: 12)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
        }
    }

    private var actions: OnboardingActions {
        OnboardingActions(
            requestPermission: { kind in
                if let i = state.permissions.firstIndex(where: { $0.kind == kind }) { state.permissions[i].state = .granted }
                log = "点了：授权\(kind.title)（演示里直接当作已允许）"
            },
            later: { log = "点了：稍后" },
            finish: { log = "点了：继续" }
        )
    }
}
