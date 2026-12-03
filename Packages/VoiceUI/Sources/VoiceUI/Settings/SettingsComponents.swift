import AppKit
import SwiftUI

/// 键帽条：`[右 ⌘] ×2`、`[⌥] [Space]`、`[右 ⌥] 按住`。后缀用墨绿点睛。
public struct KeycapChip: View {
    private let parts: [HotkeyChipPart]
    private let large: Bool

    public init(parts: [HotkeyChipPart], large: Bool = false) {
        self.parts = parts
        self.large = large
    }

    public var body: some View {
        HStack(spacing: 5) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                switch part {
                case let .key(text):
                    Keycap(text: text)
                case let .suffix(text):
                    Text(text)
                        .font(.system(size: large ? 13 : 12, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                }
            }
        }
        .padding(.horizontal, large ? 8 : 6)
        .padding(.vertical, large ? 5 : 4)
        .background(Palette.control, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// 单个键帽。
public struct Keycap: View {
    let text: String

    public init(text: String) { self.text = text }

    public var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .shadow(color: .black.opacity(0.22), radius: 0.5, y: 0.5)
    }
}

/// 输入电平：20 格，亮起的用墨绿。
struct LevelMeter: View {
    let level: Double
    private let bars = 20

    var body: some View {
        let lit = Int((min(max(level, 0), 1) * Double(bars)).rounded())
        HStack(spacing: 2) {
            ForEach(0 ..< bars, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(index < lit ? Palette.accent : Palette.controlStrong)
                    .frame(width: 5, height: 12)
            }
        }
        .animation(.easeOut(duration: 0.08), value: lit)
        .accessibilityElement()
        .accessibilityLabel(Strings.Settings.inputLevel)
        .accessibilityValue("\(lit * 100 / bars)%")
    }
}

/// "已就绪""已允许"这类带小对勾的状态字。对勾用墨绿，字用次要文字色。
struct CheckTag: View {
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.accent)
            Text(text).font(.system(size: 12)).foregroundStyle(Palette.ink2)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// 单选圆点。选中是墨绿底白点。
struct RadioMark: View {
    let isOn: Bool

    var body: some View {
        ZStack {
            Circle().fill(isOn ? Palette.accent : Palette.card)
            Circle().strokeBorder(Palette.controlStrong, lineWidth: isOn ? 0 : 1)
            Circle().fill(Palette.onAccent).frame(width: 6, height: 6).opacity(isOn ? 1 : 0)
        }
        .frame(width: 16, height: 16)
        .animation(.easeOut(duration: 0.12), value: isOn)
    }
}

/// 标题加一行小字说明。
struct TitledNote: View {
    let title: String
    var note: String?
    var tag: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(title)
                if let tag {
                    Text(tag)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Palette.ink2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Palette.control, in: Capsule())
                }
            }
            if let note {
                Text(note).font(Typography.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// 组合键录制：点"录制"后按下新的组合键；Esc 取消。只在本窗口内接收按键，不是全局监听。
// TODO(实现方): 录到的组合键没有做冲突检查（和系统快捷键、和已启用的其他触发方式）；
//   系统线的 `ComboTrigger.validate()` 能给出是否可注册，App 可在 `values` 变化时校验并提示。
struct ComboRecorder: View {
    @Binding var combo: ComboHotkey
    @State private var isRecording = false
    @State private var needsModifier = false
    @State private var monitor = MonitorBox()

    var body: some View {
        HStack(spacing: 10) {
            if isRecording {
                Text(needsModifier ? Strings.Hotkey.comboNeedsModifier : Strings.Hotkey.recorderPrompt)
                    .font(.system(size: 12))
                    .foregroundStyle(needsModifier ? Palette.ink : Palette.ink2)
                    .transition(.opacity)
            } else {
                KeycapChip(parts: HotkeyDisplay.parts(combo)).transition(.opacity)
            }
            Button(isRecording ? Strings.Hotkey.cancelRecord : Strings.Hotkey.record) {
                isRecording ? stop() : start()
            }
        }
        .animation(.easeOut(duration: 0.15), value: isRecording)
        .onDisappear(perform: stop)
    }

    private func start() {
        needsModifier = false
        isRecording = true
        monitor.token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { handle(event) }
            return nil // 录制期间按键不再传给界面
        }
    }

    private func stop() {
        if let token = monitor.token { NSEvent.removeMonitor(token) }
        monitor.token = nil
        isRecording = false
    }

    private func handle(_ event: NSEvent) {
        let modifiers = Self.modifiers(from: event.modifierFlags)
        if event.keyCode == 53, modifiers.isEmpty { // Esc：取消
            stop()
            return
        }
        guard !modifiers.isEmpty else {
            needsModifier = true
            return
        }
        combo.keyCode = event.keyCode
        combo.keyLabel = HotkeyDisplay.keyLabel(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers)
        combo.modifiers = modifiers
        stop()
    }

    static func modifiers(from flags: NSEvent.ModifierFlags) -> HotkeyModifierSet {
        var out: HotkeyModifierSet = []
        if flags.contains(.command) { out.insert(.command) }
        if flags.contains(.option) { out.insert(.option) }
        if flags.contains(.control) { out.insert(.control) }
        if flags.contains(.shift) { out.insert(.shift) }
        return out
    }

    /// 存事件监听的句柄。
    private final class MonitorBox {
        var token: Any?
    }
}

/// 应用图标：从标志规范复制来的满版方形图，这里加圆角（系统图标的圆角比例）。
public struct AppIconArt: View {
    private let size: CGFloat

    public init(size: CGFloat = 64) { self.size = size }

    public var body: some View {
        Image("AppIconArt", bundle: .module)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous).strokeBorder(.black.opacity(0.08), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
            .accessibilityHidden(true)
    }
}
