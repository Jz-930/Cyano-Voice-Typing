import Foundation

/// 修饰键集合（与 Carbon 的修饰键位无关的纯值，便于保存和比较）。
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

/// 可以单独按下作为快捷键的修饰键。区分左右，因为单按左侧修饰键太容易误触。
public enum SoloModifierKey: String, CaseIterable, Codable, Sendable {
    case rightOption
    case rightCommand
    case rightControl
    case rightShift
    case leftOption
    case leftControl
    case function

    /// 物理键码（kVK_*），用于在 flagsChanged 事件里判断是哪一侧的键。
    public var keyCode: UInt16 {
        switch self {
        case .rightOption: 0x3D
        case .rightCommand: 0x36
        case .rightControl: 0x3E
        case .rightShift: 0x3C
        case .leftOption: 0x3A
        case .leftControl: 0x3B
        case .function: 0x3F
        }
    }

    public var displayName: String {
        switch self {
        case .rightOption: "右 ⌥"
        case .rightCommand: "右 ⌘"
        case .rightControl: "右 ⌃"
        case .rightShift: "右 ⇧"
        case .leftOption: "左 ⌥"
        case .leftControl: "左 ⌃"
        case .function: "fn"
        }
    }
}

/// 一个快捷键设置。
public enum HotkeyBinding: Hashable, Codable, Sendable {
    /// 普通组合键：修饰键加一个主键，例如 ⌥Space。
    case combo(keyCode: UInt16, modifiers: HotkeyModifiers)
    /// 单按一个修饰键，例如右 ⌥。
    case soloModifier(SoloModifierKey)

    /// 默认快捷键：⌥Space。只需 Carbon 注册，不需要任何权限。
    public static let `default` = HotkeyBinding.combo(keyCode: KeyCodes.space, modifiers: [.option])

    /// 是否需要"输入监控"权限（单按修饰键要用事件监听）。
    public var requiresInputMonitoring: Bool {
        if case .soloModifier = self { return true }
        return false
    }

    public var displayString: String {
        switch self {
        case let .combo(keyCode, modifiers):
            modifiers.symbols + KeyCodes.displayName(for: keyCode)
        case let .soloModifier(key):
            key.displayName
        }
    }

    /// 组合键的合法性：必须带修饰键，除非主键是功能键（F1–F20）。
    public func validate() throws(HotkeyError) {
        guard case let .combo(keyCode, modifiers) = self else { return }
        if KeyCodes.isModifierKey(keyCode) { throw .invalidBinding("主键不能是修饰键") }
        if modifiers.isEmpty, !KeyCodes.isFunctionKey(keyCode) {
            throw .invalidBinding("不带修饰键的组合只允许功能键")
        }
        if modifiers == [.shift], !KeyCodes.isFunctionKey(keyCode) {
            throw .invalidBinding("只带 ⇧ 的组合会和正常打字冲突")
        }
    }
}

/// 快捷键事件。为按住说话同时报告按下与松开。
public enum HotkeyEvent: Equatable, Sendable {
    case pressed
    case released
    /// 单按修饰键按住期间又按了别的键（说明用户在打组合键），这次按压应当作废。
    case interrupted
}

public enum HotkeyError: Error, Equatable, Sendable, CustomStringConvertible {
    case invalidBinding(String)
    /// 组合已被系统快捷键占用（如 ⌘Space 聚焦搜索）。
    case reservedBySystem
    /// 组合已被其他应用独占注册，或注册失败。
    case registrationFailed(status: Int32)
    /// 单按修饰键需要"输入监控"权限，当前未授权或无法创建事件监听。
    case inputMonitoringUnavailable

    public var description: String {
        switch self {
        case let .invalidBinding(reason): "快捷键无效：\(reason)"
        case .reservedBySystem: "这个组合已被系统快捷键占用"
        case let .registrationFailed(status): "快捷键注册失败（状态码 \(status)），可能已被其他应用占用"
        case .inputMonitoringUnavailable: "单按修饰键需要“输入监控”权限"
        }
    }
}

/// 常用物理键码与显示名。只覆盖快捷键会用到的键。
public enum KeyCodes {
    public static let space: UInt16 = 0x31
    public static let escape: UInt16 = 0x35
    public static let returnKey: UInt16 = 0x24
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

    static let modifierKeyCodes: Set<UInt16> = [0x36, 0x37, 0x38, 0x3C, 0x3A, 0x3D, 0x3B, 0x3E, 0x39, 0x3F]

    public static func isFunctionKey(_ code: UInt16) -> Bool { functionKeys[code] != nil }
    public static func isModifierKey(_ code: UInt16) -> Bool { modifierKeyCodes.contains(code) }

    public static func displayName(for code: UInt16) -> String {
        functionKeys[code] ?? named[code] ?? String(format: "键 0x%02X", code)
    }
}
