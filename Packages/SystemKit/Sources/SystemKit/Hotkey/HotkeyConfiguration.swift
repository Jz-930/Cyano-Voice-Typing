import Foundation

// 快捷键口径（D12）：三种触发方式并存，各自可开关和设置。
// 1. 普通组合键（如 ⌥Space）：按一下切换开始/结束。
// 2. 连按某个修饰键两次或三次（如连按两次右 ⌘）：切换开始/结束。
// 3. 长按某个修饰键说话，松开结束。
// 修饰键区分左右。

/// 组合键用到的修饰键集合（不分左右，Carbon 注册不区分左右）。
public struct HotkeyModifiers: OptionSet, Hashable, Codable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let command = HotkeyModifiers(rawValue: 1 << 0)
    public static let option = HotkeyModifiers(rawValue: 1 << 1)
    public static let control = HotkeyModifiers(rawValue: 1 << 2)
    public static let shift = HotkeyModifiers(rawValue: 1 << 3)

    /// 按系统惯例的显示顺序：⌃⌥⇧⌘。
    public var symbols: String {
        var s = ""
        if contains(.control) { s += "⌃" }
        if contains(.option) { s += "⌥" }
        if contains(.shift) { s += "⇧" }
        if contains(.command) { s += "⌘" }
        return s
    }
}

/// 区分左右的修饰键，用于连按和长按。
public enum ModifierKey: String, CaseIterable, Codable, Sendable {
    case leftShift, rightShift
    case leftCommand, rightCommand
    case leftOption, rightOption
    case leftControl, rightControl
    case function

    /// 物理键码（kVK_*）。
    public var keyCode: UInt16 {
        switch self {
        case .leftShift: 0x38
        case .rightShift: 0x3C
        case .leftCommand: 0x37
        case .rightCommand: 0x36
        case .leftOption: 0x3A
        case .rightOption: 0x3D
        case .leftControl: 0x3B
        case .rightControl: 0x3E
        case .function: 0x3F
        }
    }

    public init?(keyCode: UInt16) {
        guard let k = Self.allCases.first(where: { $0.keyCode == keyCode }) else { return nil }
        self = k
    }

    public var displayName: String {
        switch self {
        case .leftShift: "左 ⇧"
        case .rightShift: "右 ⇧"
        case .leftCommand: "左 ⌘"
        case .rightCommand: "右 ⌘"
        case .leftOption: "左 ⌥"
        case .rightOption: "右 ⌥"
        case .leftControl: "左 ⌃"
        case .rightControl: "右 ⌃"
        case .function: "fn"
        }
    }
}

/// 普通组合键。
public struct ComboTrigger: Hashable, Codable, Sendable {
    public var keyCode: UInt16
    public var modifiers: HotkeyModifiers

    public init(keyCode: UInt16, modifiers: HotkeyModifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public static let optionSpace = ComboTrigger(keyCode: KeyCodes.space, modifiers: [.option])

    public var displayString: String { modifiers.symbols + KeyCodes.displayName(for: keyCode) }

    /// 必须带修饰键（功能键 F1–F20 除外）；不能只带 ⇧；主键不能是修饰键。
    public func validate() throws(HotkeyError) {
        if KeyCodes.isModifierKey(keyCode) { throw .invalidBinding("主键不能是修饰键") }
        if modifiers.isEmpty, !KeyCodes.isFunctionKey(keyCode) {
            throw .invalidBinding("不带修饰键的组合只允许功能键")
        }
        if modifiers == [.shift], !KeyCodes.isFunctionKey(keyCode) {
            throw .invalidBinding("只带 ⇧ 的组合会和正常打字冲突")
        }
    }
}

/// 连按某个修饰键 N 次。
public struct MultiTapTrigger: Hashable, Codable, Sendable {
    public var key: ModifierKey
    /// 2 或 3。
    public var count: Int
    /// 相邻两次按下之间的最长间隔（秒）。
    public var maxInterval: Double

    public init(key: ModifierKey, count: Int = 2, maxInterval: Double = 0.35) {
        self.key = key
        self.count = count
        self.maxInterval = maxInterval
    }

    public var displayString: String { "连按 \(count) 次 \(key.displayName)" }

    public func validate() throws(HotkeyError) {
        guard (2 ... 3).contains(count) else { throw .invalidBinding("连按次数只能是 2 或 3") }
        guard (0.15 ... 1.0).contains(maxInterval) else { throw .invalidBinding("连按间隔应在 0.15–1 秒之间") }
    }
}

/// 长按某个修饰键说话、松开结束。
public struct HoldTrigger: Hashable, Codable, Sendable {
    public var key: ModifierKey
    /// 按住多久才算长按（秒）。比这短的按压算"轻按"，可以参与连按计数。
    public var minimumDuration: Double

    public init(key: ModifierKey, minimumDuration: Double = 0.3) {
        self.key = key
        self.minimumDuration = minimumDuration
    }

    public var displayString: String { "长按 \(key.displayName)" }

    public func validate() throws(HotkeyError) {
        guard (0.15 ... 2.0).contains(minimumDuration) else { throw .invalidBinding("长按判定时长应在 0.15–2 秒之间") }
    }
}

/// 一套完整的快捷键设置。三种方式各自为 nil 表示关闭。
public struct HotkeyConfiguration: Hashable, Codable, Sendable {
    public var combo: ComboTrigger?
    public var multiTap: MultiTapTrigger?
    public var hold: HoldTrigger?

    public init(combo: ComboTrigger? = nil, multiTap: MultiTapTrigger? = nil, hold: HoldTrigger? = nil) {
        self.combo = combo
        self.multiTap = multiTap
        self.hold = hold
    }

    /// 默认：连按两次右 ⌘ 开始/结束；长按关闭；另保留 ⌥Space 组合键（不需要任何权限，没授"输入监控"时也能用）。
    public static let `default` = HotkeyConfiguration(
        combo: .optionSpace,
        multiTap: MultiTapTrigger(key: .rightCommand, count: 2),
        hold: nil
    )

    /// 连按和长按要监听修饰键，需要"输入监控"权限。
    public var needsModifierMonitoring: Bool { multiTap != nil || hold != nil }

    public func validate() throws(HotkeyError) {
        try combo?.validate()
        try multiTap?.validate()
        try hold?.validate()
        if combo == nil, multiTap == nil, hold == nil { throw .invalidBinding("至少要开启一种触发方式") }
    }

    public var summary: String {
        [combo?.displayString, multiTap?.displayString, hold?.displayString].compactMap(\.self).joined(separator: " / ")
    }
}

/// 快捷键服务报告给应用的动作。
public enum HotkeyAction: Equatable, Sendable {
    /// 组合键或连按：开始/结束切换。
    case toggle
    /// 长按达到判定时长：开始说话。
    case holdBegan
    /// 长按后松开：结束。
    case holdEnded
    /// 长按期间按了别的键（用户其实在打组合键）：应当取消这次会话。
    case holdCancelled
}

public enum HotkeyError: Error, Equatable, Sendable, CustomStringConvertible {
    case invalidBinding(String)
    /// 组合已被系统快捷键占用（如 ⌘Space 聚焦搜索）。
    case reservedBySystem
    /// 组合已被其他应用独占注册，或注册失败。
    case registrationFailed(status: Int32)
    /// 连按 / 长按需要"输入监控"权限，当前未授权或无法创建事件监听。
    case inputMonitoringUnavailable

    public var description: String {
        switch self {
        case let .invalidBinding(reason): "快捷键无效：\(reason)"
        case .reservedBySystem: "这个组合已被系统快捷键占用"
        case let .registrationFailed(status): "快捷键注册失败（状态码 \(status)），可能已被其他应用占用"
        case .inputMonitoringUnavailable: "连按和长按需要“输入监控”权限"
        }
    }
}

/// 常用物理键码与显示名。只覆盖快捷键会用到的键。
public enum KeyCodes {
    public static let space: UInt16 = 0x31
    public static let escape: UInt16 = 0x35
    public static let ansiV: UInt16 = 0x09

    static let functionKeys: [UInt16: String] = [
        0x7A: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4", 0x60: "F5", 0x61: "F6",
        0x62: "F7", 0x64: "F8", 0x65: "F9", 0x6D: "F10", 0x67: "F11", 0x6F: "F12",
        0x69: "F13", 0x6B: "F14", 0x71: "F15", 0x6A: "F16", 0x40: "F17", 0x4F: "F18",
        0x50: "F19", 0x5A: "F20",
    ]

    static let named: [UInt16: String] = [
        0x31: "Space", 0x35: "Esc", 0x24: "↩", 0x30: "⇥", 0x33: "⌫", 0x75: "⌦",
        0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑", 0x32: "`",
        0x00: "A", 0x0B: "B", 0x08: "C", 0x02: "D", 0x0E: "E", 0x03: "F", 0x05: "G",
        0x04: "H", 0x22: "I", 0x26: "J", 0x28: "K", 0x25: "L", 0x2E: "M", 0x2D: "N",
        0x1F: "O", 0x23: "P", 0x0C: "Q", 0x0F: "R", 0x01: "S", 0x11: "T", 0x20: "U",
        0x09: "V", 0x0D: "W", 0x07: "X", 0x10: "Y", 0x06: "Z",
        0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x17: "5", 0x16: "6", 0x1A: "7",
        0x1C: "8", 0x19: "9", 0x1D: "0",
    ]

    public static func isFunctionKey(_ code: UInt16) -> Bool { functionKeys[code] != nil }
    public static func isModifierKey(_ code: UInt16) -> Bool { ModifierKey(keyCode: code) != nil || code == 0x39 }

    public static func displayName(for code: UInt16) -> String {
        functionKeys[code] ?? named[code] ?? String(format: "键 0x%02X", code)
    }
}
