import Carbon.HIToolbox
import Foundation

// 快捷键设置用的朴素类型和显示文字。
// 这些类型只描述"用户选了什么"，不注册、不监听按键；App 把它们和系统线的 `HotkeyConfiguration` 互相映射
// （三种触发方式一一对应：`multiTap` / `combo` / `hold`，可以同时启用）。

/// 可以单独用来触发的修饰键，分左右。
public enum ModifierKeyChoice: String, CaseIterable, Identifiable, Codable, Sendable {
    case leftCommand, rightCommand
    case leftOption, rightOption
    case leftControl, rightControl
    case leftShift, rightShift
    case function

    public var id: String { rawValue }

    public enum Side: Sendable { case left, right }

    public var side: Side? {
        switch self {
        case .leftCommand, .leftOption, .leftControl, .leftShift: .left
        case .rightCommand, .rightOption, .rightControl, .rightShift: .right
        case .function: nil
        }
    }

    /// 键帽符号：⌘ ⌥ ⌃ ⇧ fn。
    public var symbol: String {
        switch self {
        case .leftCommand, .rightCommand: "⌘"
        case .leftOption, .rightOption: "⌥"
        case .leftControl, .rightControl: "⌃"
        case .leftShift, .rightShift: "⇧"
        case .function: "fn"
        }
    }

    /// 英文键名。
    public var name: String {
        switch self {
        case .leftCommand, .rightCommand: "Command"
        case .leftOption, .rightOption: "Option"
        case .leftControl, .rightControl: "Control"
        case .leftShift, .rightShift: "Shift"
        case .function: "fn"
        }
    }

    /// 短写法："右 ⌘""左 ⌥""fn"。
    public var shortLabel: String {
        switch side {
        case .left: "\(Strings.Hotkey.left) \(symbol)"
        case .right: "\(Strings.Hotkey.right) \(symbol)"
        case nil: symbol
        }
    }

    /// 选键菜单里的写法："右 ⌘ Command""fn（地球仪键）"。
    public var menuLabel: String {
        side == nil ? Strings.Hotkey.globeKey : "\(shortLabel) \(name)"
    }
}

/// 组合键里的修饰键（不分左右）。
public struct HotkeyModifierSet: OptionSet, Hashable, Codable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let command = HotkeyModifierSet(rawValue: 1 << 0)
    public static let option = HotkeyModifierSet(rawValue: 1 << 1)
    public static let control = HotkeyModifierSet(rawValue: 1 << 2)
    public static let shift = HotkeyModifierSet(rawValue: 1 << 3)

    /// 按系统惯例的顺序排：⌃ ⌥ ⇧ ⌘。
    public var symbols: [String] {
        var out: [String] = []
        if contains(.control) { out.append("⌃") }
        if contains(.option) { out.append("⌥") }
        if contains(.shift) { out.append("⇧") }
        if contains(.command) { out.append("⌘") }
        return out
    }
}

/// 连按修饰键：如"连按两次右 ⌘"。
public struct MultiTapHotkey: Equatable, Codable, Sendable {
    public var isEnabled: Bool
    public var key: ModifierKeyChoice
    /// 连按次数，2 或 3。
    public var count: Int
    /// 相邻两次按下的最大间隔（秒）。默认 0.35（D202）。
    public var interval: Double

    public init(isEnabled: Bool = true, key: ModifierKeyChoice = .rightCommand, count: Int = 2, interval: Double = 0.35) {
        self.isEnabled = isEnabled
        self.key = key
        self.count = count
        self.interval = interval
    }
}

/// 组合键：如 ⌥ Space。
public struct ComboHotkey: Equatable, Codable, Sendable {
    public var isEnabled: Bool
    public var keyCode: UInt16
    /// 主键的显示文字（录制时定下来，免得键盘布局不同显示错）。
    public var keyLabel: String
    public var modifiers: HotkeyModifierSet

    public init(isEnabled: Bool = true, keyCode: UInt16 = 49, keyLabel: String = "Space", modifiers: HotkeyModifierSet = [.option]) {
        self.isEnabled = isEnabled
        self.keyCode = keyCode
        self.keyLabel = keyLabel
        self.modifiers = modifiers
    }

    /// 功能键可单独使用，其余按键需要普通修饰键。
    public var isValid: Bool { Self.isFunctionKey(keyCode) || (!modifiers.isEmpty && modifiers != [.shift]) }

    static func isFunctionKey(_ keyCode: UInt16) -> Bool {
        let keys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                    kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        return keys.contains(Int(keyCode))
    }
}

/// 长按修饰键说话：按住开始，松开结束。
public struct HoldHotkey: Equatable, Codable, Sendable {
    public var isEnabled: Bool
    public var key: ModifierKeyChoice
    /// 按住超过多少秒才算长按。
    public var minimumDuration: Double

    public init(isEnabled: Bool = false, key: ModifierKeyChoice = .rightOption, minimumDuration: Double = 0.3) {
        self.isEnabled = isEnabled
        self.key = key
        self.minimumDuration = minimumDuration
    }

    public static let durationChoices: [Double] = [0.2, 0.3, 0.5]
}

/// 三种触发方式，可以同时启用。默认：连按两次右 ⌘，另开 ⌥ Space 兜底，长按关闭（D201）。
public struct HotkeySettings: Equatable, Codable, Sendable {
    public var multiTap: MultiTapHotkey
    public var combo: ComboHotkey
    public var hold: HoldHotkey

    public init(multiTap: MultiTapHotkey = MultiTapHotkey(), combo: ComboHotkey = ComboHotkey(), hold: HoldHotkey = HoldHotkey()) {
        self.multiTap = multiTap
        self.combo = combo
        self.hold = hold
    }

    public static let `default` = HotkeySettings()

    /// 有没有用到要"输入监控"权限的方式（连按、长按）。
    public var needsInputMonitoring: Bool { multiTap.isEnabled || hold.isEnabled }
}

public enum HotkeyTriggerMode: String, CaseIterable, Identifiable, Sendable {
    case multiTap, combo, hold
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .multiTap: Strings.Hotkey.modeMultiTap
        case .combo: Strings.Hotkey.modeCombo
        case .hold: Strings.Hotkey.modeHold
        }
    }
}

/// 键帽条上的一段：普通键帽，或强调的后缀（"×2""按住"）。
public enum HotkeyChipPart: Equatable, Sendable {
    case key(String)
    case suffix(String)
}

/// 快捷键的显示文字。纯逻辑，可单测。
public enum HotkeyDisplay {
    /// 键帽条的各段。连按："右 ⌘" + "×2"；组合键："⌥" "Space"；长按："右 ⌥" + "按住"。
    public static func parts(_ hotkey: MultiTapHotkey) -> [HotkeyChipPart] {
        [.key(hotkey.key.shortLabel), .suffix("×\(hotkey.count)")]
    }

    public static func parts(_ hotkey: ComboHotkey) -> [HotkeyChipPart] {
        (hotkey.modifiers.symbols + [hotkey.keyLabel]).map { .key($0) }
    }

    public static func parts(_ hotkey: HoldHotkey) -> [HotkeyChipPart] {
        [.key(hotkey.key.shortLabel), .suffix(Strings.Hotkey.hold)]
    }

    /// 一行写法："右 ⌘ ×2""⌥ Space""右 ⌥ 按住"。
    public static func label(_ hotkey: MultiTapHotkey) -> String { join(parts(hotkey)) }
    public static func label(_ hotkey: ComboHotkey) -> String { join(parts(hotkey)) }
    public static func label(_ hotkey: HoldHotkey) -> String { join(parts(hotkey)) }

    private static func join(_ parts: [HotkeyChipPart]) -> String {
        parts.map { part in
            switch part {
            case let .key(text), let .suffix(text): text
            }
        }
        .joined(separator: " ")
    }

    /// 已启用的各种方式的写法，按连按、组合键、长按的顺序。
    public static func enabledLabels(_ settings: HotkeySettings) -> [String] {
        var out: [String] = []
        if settings.multiTap.isEnabled { out.append(label(settings.multiTap)) }
        if settings.combo.isEnabled, settings.combo.isValid { out.append(label(settings.combo)) }
        if settings.hold.isEnabled { out.append(label(settings.hold)) }
        return out
    }

    /// 最主要的那一种的写法（菜单里"开始听写"右边显示）；都没启用时为 nil。
    public static func primaryLabel(_ settings: HotkeySettings) -> String? { enabledLabels(settings).first }

    /// 全部启用方式连起来："右 ⌘ ×2 / ⌥ Space"；都没启用时"未设置"。
    public static func summary(_ settings: HotkeySettings) -> String {
        let labels = enabledLabels(settings)
        return labels.isEmpty ? Strings.Hotkey.none : labels.joined(separator: " / ")
    }

    /// 设置页要显示的快捷键问题：先是 App 传来的原因，再是界面自己看得出来的（三种方式全关）。
    public static func problems(settings: HotkeySettings, issue: String?) -> [String] {
        var out: [String] = []
        if let issue = issue?.trimmingCharacters(in: .whitespacesAndNewlines), !issue.isEmpty { out.append(issue) }
        if enabledLabels(settings).isEmpty { out.append(Strings.Hotkey.allOff) }
        return out
    }

    /// 次数的说法："两次""三次"。
    public static func timesText(_ count: Int) -> String {
        switch count {
        case 2: Strings.Hotkey.twice
        case 3: Strings.Hotkey.thrice
        default: Strings.Hotkey.times(String(count))
        }
    }

    /// 秒数的写法：0.35 → "0.35"，0.3 → "0.3"。
    public static func secondsText(_ seconds: Double) -> String {
        var text = String(format: "%.2f", seconds)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// 引导页里的那句动作："连按两次右 ⌘""按 ⌥ Space""按住右 ⌥"；都没启用时为 nil。
    public static func instruction(_ settings: HotkeySettings) -> String? {
        if settings.multiTap.isEnabled {
            return Strings.Hotkey.instructionMultiTap(times: timesText(settings.multiTap.count), key: settings.multiTap.key.shortLabel)
        }
        if settings.combo.isEnabled, settings.combo.isValid {
            return Strings.Hotkey.instructionCombo(label(settings.combo))
        }
        if settings.hold.isEnabled {
            return Strings.Hotkey.instructionHold(key: settings.hold.key.shortLabel)
        }
        return nil
    }

    /// 设置页每种方式下面的说明。
    public static func hint(for mode: HotkeyTriggerMode, settings: HotkeySettings) -> String {
        switch mode {
        case .multiTap:
            Strings.Hotkey.hintMultiTap(interval: secondsText(settings.multiTap.interval),
                                        times: timesText(settings.multiTap.count),
                                        key: settings.multiTap.key.shortLabel,
                                        symbol: settings.multiTap.key.symbol)
        case .combo:
            Strings.Hotkey.hintCombo
        case .hold:
            Strings.Hotkey.hintHold(key: settings.hold.key.shortLabel, duration: secondsText(settings.hold.minimumDuration))
        }
    }

    /// 主键的显示文字。先查不随布局变的特殊键，再用按键事件给的字符，最后退到键码。
    public static func keyLabel(keyCode: UInt16, characters: String?) -> String {
        if let special = specialKeys[keyCode] { return special }
        if let characters, let first = characters.first, !first.isWhitespace, first.isLetter || first.isNumber || first.isPunctuation || first.isSymbol {
            return String(first).uppercased()
        }
        return "Key \(keyCode)"
    }

    static let specialKeys: [UInt16: String] = [
        49: "Space", 36: "↩", 76: "⌤", 48: "⇥", 53: "⎋", 51: "⌫", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]
}
