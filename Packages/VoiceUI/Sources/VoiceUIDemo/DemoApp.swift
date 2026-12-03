import AppKit
import SwiftUI
import VoiceUI

/// VoiceUI 的演示入口：把浮窗各状态按时间线自动走一遍，并能看菜单栏菜单、设置窗口、首次引导。
/// 全部用假数据，不录音、不识别、不向其他应用输入文字。
///
/// 构建和运行见 `Packages/VoiceUI/README.md`。
@main
struct VoiceUIDemoApp: App {
    @NSApplicationDelegateAdaptor(DemoDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("VoiceUI 演示") {
            DemoRoot()
        }
        .windowResizability(.contentSize)
    }
}

final class DemoDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_: Notification) {
        // 作为裸可执行文件运行（没有应用包），要自己声明成普通应用才有窗口和菜单。
        NSApp.setActivationPolicy(.regular)
    }

    func applicationDidFinishLaunching(_: Notification) {
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { true }
}

struct DemoRoot: View {
    private let options = DemoOptions.current

    @State private var tab: String
    @State private var player = HUDDemoPlayer()
    @State private var placement: HUDPlacement
    @State private var busyWall: Bool
    @State private var appearance: String
    @State private var reduceMotion: Bool
    @State private var reduceTransparency: Bool

    init() {
        let o = DemoOptions.current
        _tab = State(initialValue: o.tab)
        _placement = State(initialValue: o.placement)
        _busyWall = State(initialValue: o.busyWall)
        _appearance = State(initialValue: o.appearance ?? "system")
        _reduceMotion = State(initialValue: o.reduceMotion)
        _reduceTransparency = State(initialValue: o.reduceTransparency)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            toolbar
            Group {
                switch tab {
                case "menu": MenuDemo()
                case "settings": SettingsDemo(initialPage: options.page)
                case "onboarding": OnboardingDemo()
                default: HUDStage(player: player, placement: $placement, busyWall: $busyWall)
                }
            }
        }
        .padding(18)
        .frame(width: DemoMetrics.stageSize.width + 36, alignment: .topLeading)
        .background(Palette.page)
        .environment(\.voiceUIReduceMotionOverride, reduceMotion ? true : nil)
        .environment(\.voiceUIReduceTransparencyOverride, reduceTransparency ? true : nil)
        .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
        .task { await start() }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Picker("", selection: $tab) {
                Text("浮窗").tag("hud")
                Text("菜单栏").tag("menu")
                Text("设置窗口").tag("settings")
                Text("首次引导").tag("onboarding")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 320)
            Spacer()
            Picker("外观", selection: $appearance) {
                Text("跟随系统").tag("system")
                Text("浅色").tag("light")
                Text("深色").tag("dark")
            }
            .frame(width: 150)
            if tab == "hud" {
                Picker("摆法", selection: $placement) {
                    Text("光标下方").tag(HUDPlacement.caretBelow)
                    Text("光标上方").tag(HUDPlacement.caretAbove)
                    Text("程序坞上方").tag(HUDPlacement.aboveDock)
                    Text("菜单栏下方").tag(HUDPlacement.belowMenuBar)
                }
                .frame(width: 150)
                Toggle("花哨壁纸", isOn: $busyWall)
            }
            Toggle("减弱动态效果", isOn: $reduceMotion)
            Toggle("降低透明度", isOn: $reduceTransparency)
        }
        .font(.system(size: 12))
    }

    /// 按启动参数开播，并把窗口编号写出去供截图脚本用。
    private func start() async {
        player.speed = options.speed
        player.model.update { $0.placement = placement }
        try? await Task.sleep(for: .milliseconds(400))
        if let path = options.windowIDFile, let window = NSApp.windows.first(where: { $0.isVisible }) {
            try? String(window.windowNumber).write(toFile: path, atomically: true, encoding: .utf8)
        }
        guard options.tab == "hud" else { return }
        if let index = options.stateIndex {
            let samples = HUDSamples.gallery(placement: placement)
            if samples.indices.contains(index) { player.show(samples[index].state, note: samples[index].name) }
        } else if let name = options.timeline {
            let steps = HUDDemoTimeline(rawValue: name)?.steps(placement: placement) ?? HUDDemoTimeline.everything(placement: placement)
            player.play(steps, loop: false)
        }
    }
}

// 其余三页在各自的文件里；这里先放占位，后面换成真正的界面。
struct MenuDemo: View { var body: some View { Text("菜单栏").frame(width: 400, height: 200) } }
struct SettingsDemo: View { var initialPage: String?; var body: some View { Text("设置").frame(width: 400, height: 200) } }
struct OnboardingDemo: View { var body: some View { Text("引导").frame(width: 400, height: 200) } }
