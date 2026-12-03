import AppKit
import SwiftUI

/// 菜单栏下拉菜单的内容。放进 `MenuBarExtra { MenuBarMenu(...) } label: { MenuBarLabel(...) }`，用系统菜单样式
/// （`.menuBarExtraStyle(.menu)`）：选项平铺在一级，不进二级菜单。
public struct MenuBarMenu: View {
    private let state: MenuBarState
    private let actions: MenuBarActions

    public init(state: MenuBarState, actions: MenuBarActions) {
        self.state = state
        self.actions = actions
    }

    public var body: some View {
        Text(state.statusLine)

        Divider()

        // 快捷键写法放在第二行小字里：连按、长按不是系统认识的"键盘快捷键"，没法放进菜单项右侧那一栏。
        Button(action: actions.toggleDictation) {
            Text(state.isDictating ? Strings.Menu.stop : Strings.Menu.start)
            if let hotkey = state.hotkeyLabel { Text(hotkey) }
        }
        .disabled(!state.canToggleDictation)

        // 省电模式：录音时不出预览，说完后一次出字。和设置里是同一个开关。
        Toggle(isOn: Binding(get: { state.powerSaving }, set: { actions.setPowerSaving($0) })) {
            Text(Strings.Menu.powerSaving)
            Text(state.powerSavingNote)
        }

        if !state.engines.isEmpty {
            Section(Strings.Menu.engines) {
                ForEach(state.engines) { engine in
                    Toggle(isOn: Binding(get: { state.selectedEngineID == engine.id },
                                         set: { if $0 { actions.selectEngine(engine.id) } }))
                    {
                        Text(engine.title)
                        if let note = Self.note(for: engine) { Text(note) }
                    }
                    .disabled(!engine.state.isAvailable)
                }
            }
        }

        Section(Strings.Menu.microphones) {
            Toggle(isOn: Binding(get: { state.selectedMicrophoneID == nil },
                                 set: { if $0 { actions.selectMicrophone(nil) } }))
            {
                Text(Strings.Menu.systemDefaultMicrophone)
                if let name = state.systemDefaultMicrophoneName { Text(name) }
            }
            ForEach(state.microphones) { mic in
                Toggle(mic.name, isOn: Binding(get: { state.selectedMicrophoneID == mic.id },
                                               set: { if $0 { actions.selectMicrophone(mic.id) } }))
            }
        }

        Divider()

        Button(Strings.Menu.settings, action: actions.openSettings)
            .keyboardShortcut(",")
        Button(Strings.Menu.quit, action: actions.quit)
            .keyboardShortcut("q")
    }

    /// 引擎名旁边的小字：体积，或"未安装""加载中""加载失败：…"。
    static func note(for engine: EngineOption) -> String? {
        switch engine.state {
        case .notDownloaded: Strings.Engine.notInstalled
        case .loading: Strings.Settings.modelLoading
        case let .failed(message): Strings.Engine.loadFailed(message)
        case .downloaded, .released, .ready: engine.sizeLabel
        }
    }
}

/// 菜单栏上的图标。
public struct MenuBarLabel: View {
    private let style: MenuBarIconStyle

    public init(style: MenuBarIconStyle) {
        self.style = style
    }

    public var body: some View {
        Image(nsImage: MenuBarIcon.image(for: style))
            .accessibilityLabel(Strings.Menu.a11yIcon)
    }
}

/// 菜单栏图标的各种样子。都从同一张模板图标画出来（经 `BrandAssets` 取，资源里没有时是系统的麦克风符号），
/// 图形本身不改；结果仍是模板图像，由系统按菜单栏明暗着色。
public enum MenuBarIcon {
    /// 图标边长（点）。
    public static let side: CGFloat = 18

    @MainActor
    public static func image(for style: MenuBarIconStyle) -> NSImage {
        let base = BrandAssets.menuBarIcon(side: side)
        let image: NSImage
        switch style {
        case .idle:
            image = base
        case .loading:
            image = NSImage(size: base.size, flipped: false) { rect in
                base.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.4)
                return true
            }
        case .recording:
            // 实心胶囊，里面的标志镂空。
            let size = NSSize(width: 28, height: side)
            image = NSImage(size: size, flipped: false) { rect in
                NSColor.black.setFill()
                NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
                let glyph: CGFloat = 14
                let inner = NSRect(x: rect.midX - glyph / 2, y: rect.midY - glyph / 2, width: glyph, height: glyph)
                base.draw(in: inner, from: .zero, operation: .destinationOut, fraction: 1)
                return true
            }
        case .attention:
            let size = NSSize(width: side + 6, height: side)
            image = NSImage(size: size, flipped: false) { rect in
                base.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .sourceOver, fraction: 1)
                let mark = NSAttributedString(string: "!", attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .bold),
                    .foregroundColor: NSColor.black,
                ])
                let markSize = mark.size()
                mark.draw(at: NSPoint(x: rect.maxX - markSize.width - 0.5, y: rect.midY - markSize.height / 2))
                return true
            }
        }
        image.isTemplate = true
        return image
    }
}

// MARK: - 预览

#Preview("菜单栏 · 图标四态") {
    HStack(spacing: 24) {
        ForEach(Array(MenuBarIconStyle.allCases.enumerated()), id: \.offset) { _, style in
            MenuBarLabel(style: style)
        }
    }
    .padding(24)
}

#Preview("菜单栏 · 省电模式已打开") {
    Menu("点开看菜单") {
        MenuBarMenu(state: MenuBarSamples.powerSaving, actions: MenuBarActions())
    }
    .frame(width: 160)
    .padding(40)
}

#Preview("菜单栏 · 录音途中改了省电模式") {
    Menu("点开看菜单") {
        MenuBarMenu(state: MenuBarSamples.powerSavingNextTime, actions: MenuBarActions())
    }
    .frame(width: 160)
    .padding(40)
}

#Preview("菜单栏 · 菜单内容") {
    // 菜单内容要在真的菜单里才是菜单的样子；这里用下拉按钮承载，和菜单栏里点开一样。
    Menu("点开看菜单") {
        MenuBarMenu(state: MenuBarSamples.idle, actions: MenuBarActions())
    }
    .frame(width: 160)
    .padding(40)
}

/// 预览和演示用的假数据。
public enum MenuBarSamples {
    public static let engines = [
        EngineOption(id: "full", tier: .full, state: .ready, sizeLabel: "2.3 GB"),
        EngineOption(id: "light", tier: .light, state: .downloaded, sizeLabel: "1.0 GB"),
    ]
    public static let microphones = [
        MicrophoneOption(id: "builtin", name: "MacBook Pro 麦克风"),
        MicrophoneOption(id: "airpods", name: "AirPods Pro"),
    ]

    public static func state(_ activity: MenuBarActivity) -> MenuBarState {
        MenuBarState(activity: activity,
                     hotkeyLabel: HotkeyDisplay.primaryLabel(.default),
                     engines: engines,
                     selectedEngineID: "full",
                     microphones: microphones,
                     selectedMicrophoneID: nil,
                     systemDefaultMicrophoneName: "MacBook Pro 麦克风")
    }

    public static let idle = state(.idle)

    /// 省电模式已打开。
    public static let powerSaving: MenuBarState = {
        var s = state(.idle)
        s.powerSaving = true
        return s
    }()

    /// 正在录音（普通模式开始的），途中把省电模式打开了：提示下次听写生效。
    public static let powerSavingNextTime: MenuBarState = {
        var s = state(.listening)
        s.powerSaving = true
        s.sessionPowerSaving = false
        return s
    }()
}
