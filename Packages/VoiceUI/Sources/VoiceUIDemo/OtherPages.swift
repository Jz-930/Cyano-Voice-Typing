import AppKit
import SwiftUI
import VoiceUI

// 演示程序的另外三页：菜单栏、设置窗口、首次引导。全部用假数据；按钮点了只改演示里的假状态。

// MARK: - 菜单栏

struct MenuDemo: View {
    @Bindable private var demo = DemoModel.shared
    @State private var log = "还没点过菜单项"
    @State private var engineID: String? = "qwen-1.7b-8bit"
    @State private var microphoneID: String?

    private var state: MenuBarState {
        var s = MenuBarSamples.state(DemoModel.activities[demo.menuActivity].1)
        s.selectedEngineID = engineID
        s.selectedMicrophoneID = microphoneID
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
        }
        .frame(height: 300, alignment: .topLeading)
    }

    private var actions: MenuBarActions {
        MenuBarActions(
            toggleDictation: { log = "点了：开始 / 结束听写" },
            copyLastResult: { log = "点了：复制上一次结果" },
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
    @State private var values = SettingsSamples.values
    @State private var status = DemoOptions.current.modelReleased ? SettingsSamples.released : SettingsSamples.status
    @State private var levelOn = false

    var body: some View {
        SettingsView(values: $values, status: status, actions: actions,
                     initialPage: initialPage.flatMap(SettingsPage.init(rawValue:)) ?? .recognition)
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
            downloadEngine: { id in simulateDownload(id) },
            cancelDownload: { id in set(id, .notDownloaded) },
            requestPermission: { kind in
                if let i = status.permissions.firstIndex(where: { $0.kind == kind }) { status.permissions[i].state = .granted }
            },
            setLevelMonitoring: { levelOn = $0 },
            showOnboarding: {},
            open: { _ in }
        )
    }

    private func set(_ id: String, _ state: EngineState) {
        if let i = status.engines.firstIndex(where: { $0.id == id }) { status.engines[i].state = state }
    }

    private func simulateDownload(_ id: String) {
        Task { @MainActor in
            for step in 0 ... 40 {
                guard let engine = status.engines.first(where: { $0.id == id }) else { return }
                if step > 0, case .notDownloaded = engine.state { return } // 中途取消了
                set(id, .downloading(fraction: Double(step) / 40))
                try? await Task.sleep(for: .milliseconds(90))
            }
            set(id, .downloaded)
        }
    }
}

// MARK: - 首次引导

struct OnboardingDemo: View {
    @State private var state = OnboardingSamples.inProgress
    @State private var preparing = true
    @State private var log = " "

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("从哪一刻开始看").foregroundStyle(.secondary)
                Button("刚打开") { state = OnboardingSamples.fresh; preparing = false }
                Button("进行中") { state = OnboardingSamples.inProgress; preparing = true }
                Button("全部就绪") { state = OnboardingSamples.complete; preparing = false }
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
        .task(id: preparing) {
            // 假的模型准备进度。
            while preparing, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard case let .preparing(done, total) = state.model.phase else { break }
                let next = done + 40_000_000
                state.model.phase = next >= total ? .ready : .preparing(doneBytes: next, totalBytes: total)
            }
        }
    }

    private var actions: OnboardingActions {
        OnboardingActions(
            requestPermission: { kind in
                if let i = state.permissions.firstIndex(where: { $0.kind == kind }) { state.permissions[i].state = .granted }
                log = "点了：授权\(kind.title)（演示里直接当作已允许）"
            },
            prepareModel: {
                state.model.phase = .preparing(doneBytes: 0, totalBytes: 2_300_000_000)
                preparing = true
            },
            later: { log = "点了：稍后" },
            finish: { log = "点了：继续" }
        )
    }
}
