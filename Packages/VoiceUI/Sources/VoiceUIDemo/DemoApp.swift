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
    @State private var demo = DemoModel.shared

    init() {
        // AppKit 默认把落单的启动参数当成"要打开的文件"，那样就不开默认窗口了；演示程序的参数不是文件。
        UserDefaults.standard.register(defaults: ["NSTreatUnknownArgumentsAsOpen": "NO"])
    }

    var body: some Scene {
        WindowGroup("VoiceUI 演示") {
            DemoRoot()
        }
        .windowResizability(.contentSize)
        .commands {
            CommandMenu("演示") {
                Picker("页面", selection: $demo.tab) {
                    ForEach(Array(DemoModel.tabs.enumerated()), id: \.offset) { index, tab in
                        Text(tab.1).tag(tab.0).keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                    }
                }
                .pickerStyle(.inline)
                Picker("外观", selection: $demo.appearance) {
                    Text("跟随系统").tag("system")
                    Text("浅色").tag("light")
                    Text("深色").tag("dark")
                }
                .pickerStyle(.inline)
                Toggle("减弱动态效果", isOn: $demo.reduceMotion)
                Toggle("降低透明度", isOn: $demo.reduceTransparency)
            }
        }

        // 菜单栏里真的放一个图标，点开就是 `MenuBarMenu`。
        MenuBarExtra {
            MenuBarMenu(state: demo.menuState, actions: MenuBarActions(quit: { NSApp.terminate(nil) }))
        } label: {
            MenuBarLabel(style: demo.menuState.iconStyle)
        }
        .menuBarExtraStyle(.menu)
    }
}

final class DemoDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_: Notification) {
        if CommandLine.arguments.contains("--print-timeline") { printTimelineAndExit() }
        // 作为裸可执行文件运行（没有应用包），要自己声明成普通应用才有窗口和菜单。
        NSApp.setActivationPolicy(.regular)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { true }
}

struct DemoRoot: View {
    private let options = DemoOptions.current
    @Bindable private var demo = DemoModel.shared
    @State private var player = HUDDemoPlayer()

    var body: some View {
        Group {
            if demo.tab == "settings" {
                // 设置窗口占满整个窗口，和正式使用时一样；换页用菜单栏"演示"菜单或 ⌘1–⌘4。
                SettingsDemo(initialPage: options.page)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    toolbar
                    switch demo.tab {
                    case "menu": MenuDemo()
                    case "onboarding": OnboardingDemo()
                    default: HUDStage(player: player, placement: $demo.placement, busyWall: $demo.busyWall)
                    }
                }
                .padding(18)
                .frame(width: DemoMetrics.stageSize.width + 36, alignment: .topLeading)
                .background(Palette.page)
            }
        }
        .environment(\.voiceUIReduceMotionOverride, demo.reduceMotion ? true : nil)
        .environment(\.voiceUIReduceTransparencyOverride, demo.reduceTransparency ? true : nil)
        .preferredColorScheme(demo.colorScheme)
        .task { await start() }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Picker("", selection: $demo.tab) {
                ForEach(DemoModel.tabs, id: \.0) { Text($0.1).tag($0.0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 320)
            Spacer()
            Picker("外观", selection: $demo.appearance) {
                Text("跟随系统").tag("system")
                Text("浅色").tag("light")
                Text("深色").tag("dark")
            }
            .frame(width: 150)
            if demo.tab == "hud" {
                Picker("摆法", selection: $demo.placement) {
                    Text("光标下方").tag(HUDPlacement.caretBelow)
                    Text("光标上方").tag(HUDPlacement.caretAbove)
                    Text("屏幕底部").tag(HUDPlacement.aboveDock)
                }
                .frame(width: 150)
                Toggle("花哨壁纸", isOn: $demo.busyWall)
                Toggle("浅色网页", isOn: $demo.brightWall)
                Toggle("深色背景", isOn: $demo.nightWall)
            }
            Toggle("减弱动态效果", isOn: $demo.reduceMotion)
            Toggle("降低透明度", isOn: $demo.reduceTransparency)
        }
        .font(.system(size: 12))
        .fixedSize(horizontal: false, vertical: true)
    }

    /// 按启动参数开播，并把窗口编号写出去供截图脚本用。
    private func start() async {
        player.speed = options.speed
        player.model.update { $0.placement = demo.placement }
        try? await Task.sleep(for: .milliseconds(400))
        // 取面积最大的可见窗口（分栏视图等会另外带出小的辅助窗口）。
        let windows = NSApp.windows.filter(\.isVisible).sorted { $0.frame.width * $0.frame.height > $1.frame.width * $1.frame.height }
        if let path = options.windowIDFile, let window = windows.first {
            // 第二行：窗口区域，写成 screencapture -R 要的"左上角为原点"的 x,y,w,h。
            let top = (NSScreen.screens.first?.frame.maxY ?? 0) - window.frame.maxY
            let region = "\(Int(window.frame.minX)),\(Int(top)),\(Int(window.frame.width)),\(Int(window.frame.height))"
            try? "\(window.windowNumber)\n\(region)".write(toFile: path, atomically: true, encoding: .utf8)
        }
        if let path = options.openMenuFile { openStatusMenu(writingWindowIDTo: path) }
        guard options.tab == "hud" else { return }
        if let index = options.stateIndex {
            let samples = HUDSamples.gallery(placement: demo.placement)
            if samples.indices.contains(index) { player.show(samples[index].state, note: samples[index].name) }
        } else if let name = options.timeline {
            let steps = HUDDemoTimeline(rawValue: name)?.steps(placement: demo.placement) ?? HUDDemoTimeline.everything(placement: demo.placement)
            player.play(steps, loop: false)
        }
    }
}

/// `--open-menu`：点开菜单栏里的演示图标。菜单打开后主线程在菜单的事件循环里，
/// 所以用加进 `.common` 模式的计时器去找菜单窗口（本进程、弹出菜单层级），把编号写进文件。
@MainActor
private func openStatusMenu(writingWindowIDTo path: String) {
    let timer = Timer(timeInterval: 0.8, repeats: false) { _ in
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let menu = list.first {
            ($0[kCGWindowOwnerPID as String] as? Int32) == getpid()
                && ($0[kCGWindowLayer as String] as? Int ?? 0) >= Int(NSWindow.Level.popUpMenu.rawValue)
        }
        if let id = menu?[kCGWindowNumber as String] as? Int {
            try? "\(id)".write(toFile: path, atomically: true, encoding: .utf8)
        }
    }
    RunLoop.main.add(timer, forMode: .common)
    let button = NSApp.windows
        .filter { String(describing: type(of: $0)).contains("StatusBar") }
        .compactMap { $0.contentView.flatMap(findStatusButton) }
        .first
    button?.performClick(nil)
}

@MainActor
private func findStatusButton(in view: NSView) -> NSButton? {
    if let button = view as? NSButton { return button }
    for sub in view.subviews { if let found = findStatusButton(in: sub) { return found } }
    return nil
}

/// `--print-timeline`：打印所选时间线每一步的累计时刻（按 1× 速度），方便脚本对准某一段截图。
@MainActor
private func printTimelineAndExit() -> Never {
    let o = DemoOptions.current
    let steps = o.timeline.flatMap(HUDDemoTimeline.init(rawValue:))?.steps() ?? HUDDemoTimeline.everything()
    var t = 0.0
    var last = ""
    for step in steps {
        t += step.delay
        if !step.note.isEmpty, step.note != last {
            print(String(format: "%6.2f  %@", t, step.note))
            last = step.note
        }
    }
    print(String(format: "%6.2f  （结束）", t))
    exit(0)
}
