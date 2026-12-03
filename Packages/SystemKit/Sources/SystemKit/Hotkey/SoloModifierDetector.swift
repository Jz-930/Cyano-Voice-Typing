import Foundation

/// 单按修饰键的识别逻辑（纯逻辑，不碰系统 API，便于单元测试）。
///
/// 规则：
/// - 目标键按下、且此时没有按住其他修饰键 → `pressed`。
/// - 目标键松开 → `released`。
/// - 按住期间按了任何别的键或别的修饰键 → `interrupted`，这次按压作废，随后的松开不再报告。
public struct SoloModifierDetector: Sendable {
    /// 事件里与本识别有关的部分。`flags` 是 CGEventFlags 的原始值。
    public enum Input: Sendable {
        case flagsChanged(keyCode: UInt16, flags: UInt64)
        case keyDown(keyCode: UInt16)
    }

    public let key: SoloModifierKey
    public private(set) var isHeld = false
    private var interrupted = false

    public init(key: SoloModifierKey) { self.key = key }

    /// 喂入一个事件，返回应当报告的快捷键事件（没有就返回 nil）。
    public mutating func handle(_ input: Input) -> HotkeyEvent? {
        switch input {
        case .keyDown:
            return interruptIfHeld()
        case let .flagsChanged(keyCode, flags):
            if keyCode == key.keyCode {
                let down = Self.isDown(key, flags: flags)
                if down, !isHeld {
                    guard !Self.othersHeld(besides: key, flags: flags) else { return nil }
                    isHeld = true
                    interrupted = false
                    return .pressed
                }
                if !down, isHeld {
                    isHeld = false
                    let wasInterrupted = interrupted
                    interrupted = false
                    return wasInterrupted ? nil : .released
                }
                return nil
            }
            // 别的修饰键有变化：按住期间按下别的修饰键视为组合键。
            return interruptIfHeld()
        }
    }

    /// 失去事件来源（例如监听被系统停用）时调用，保证状态不会卡在"按住"。
    public mutating func reset() -> HotkeyEvent? {
        defer { isHeld = false; interrupted = false }
        return isHeld && !interrupted ? .interrupted : nil
    }

    private mutating func interruptIfHeld() -> HotkeyEvent? {
        guard isHeld, !interrupted else { return nil }
        interrupted = true
        return .interrupted
    }

    // MARK: - 标志位

    // CGEventFlags 的通用修饰键位。
    static let shiftMask: UInt64 = 0x0002_0000
    static let controlMask: UInt64 = 0x0004_0000
    static let optionMask: UInt64 = 0x0008_0000
    static let commandMask: UInt64 = 0x0010_0000
    static let fnMask: UInt64 = 0x0080_0000

    // IOKit 的区分左右的设备位（NX_DEVICE*KEYMASK）。
    static let leftControlBit: UInt64 = 0x0000_0001
    static let leftShiftBit: UInt64 = 0x0000_0002
    static let rightShiftBit: UInt64 = 0x0000_0004
    static let leftCommandBit: UInt64 = 0x0000_0008
    static let rightCommandBit: UInt64 = 0x0000_0010
    static let leftOptionBit: UInt64 = 0x0000_0020
    static let rightOptionBit: UInt64 = 0x0000_0040
    static let rightControlBit: UInt64 = 0x0000_2000

    /// (本键的通用位, 本键的设备位, 同类另一侧的设备位)
    static func bits(for key: SoloModifierKey) -> (generic: UInt64, own: UInt64, otherSide: UInt64) {
        switch key {
        case .rightOption: (optionMask, rightOptionBit, leftOptionBit)
        case .leftOption: (optionMask, leftOptionBit, rightOptionBit)
        case .rightCommand: (commandMask, rightCommandBit, leftCommandBit)
        case .rightControl: (controlMask, rightControlBit, leftControlBit)
        case .leftControl: (controlMask, leftControlBit, rightControlBit)
        case .rightShift: (shiftMask, rightShiftBit, leftShiftBit)
        case .function: (fnMask, 0, 0)
        }
    }

    static func isDown(_ key: SoloModifierKey, flags: UInt64) -> Bool {
        let b = bits(for: key)
        if b.own == 0 { return flags & b.generic != 0 }
        return flags & b.own != 0
    }

    static func othersHeld(besides key: SoloModifierKey, flags: UInt64) -> Bool {
        let b = bits(for: key)
        let allGeneric = shiftMask | controlMask | optionMask | commandMask | fnMask
        if flags & (allGeneric & ~b.generic) != 0 { return true }
        return b.otherSide != 0 && flags & b.otherSide != 0
    }
}
