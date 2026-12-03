import Foundation

/// 连按 / 长按修饰键的判定（纯逻辑，不碰系统 API，带时间戳输入，便于单元测试）。
///
/// 规则：
/// - **轻按**：修饰键按下后在"长按判定时长"内松开，期间没有按别的键。
/// - **连按**：同一个键连续轻按 N 次，相邻两次按下的间隔不超过 `maxInterval` → 第 N 次松开时报 `.toggle`。
///   中间夹了别的键（包括别的修饰键）就重新计数。
/// - **长按**：按住达到判定时长且期间没按别的键 → `.holdBegan`；松开 → `.holdEnded`；
///   长按开始后又按了别的键 → `.holdCancelled`（用户其实在打组合键）。
/// - 按下时已经按着别的修饰键：这次按压不参与判定。
/// - 连按和长按可以用同一个键：轻按计入连按，按住超过判定时长就是长按，二者不会同时触发。
///
/// 调用方负责：把系统事件转成 `Input`（见 `ModifierFlagsDecoder`），并在 `nextDeadline` 时刻喂一次 `.tick`。
public struct ModifierGestureRecognizer: Sendable {
    public enum Input: Equatable, Sendable {
        /// 某个修饰键按下；`othersHeld` 表示此刻还按着别的修饰键。
        case modifierDown(ModifierKey, othersHeld: Bool)
        case modifierUp(ModifierKey)
        /// 任何非修饰键按下，或无法归类的修饰键变化。
        case otherKey
        /// 定时检查（用于长按判定）。
        case tick
    }

    /// 没开长按时，按住超过这么久就不再算"轻按"。
    public static let defaultMaxTapDuration = 0.35

    public var multiTap: MultiTapTrigger?
    public var hold: HoldTrigger?

    private struct Press {
        var key: ModifierKey
        var downAt: Double
        var chorded = false
        var holdBegan = false
    }

    private var press: Press?
    private var tapKey: ModifierKey?
    private var tapCount = 0
    private var lastTapDownAt = -Double.infinity

    public init(multiTap: MultiTapTrigger?, hold: HoldTrigger?) {
        self.multiTap = multiTap
        self.hold = hold
    }

    /// 下一次需要喂 `.tick` 的时刻；nil 表示不需要。
    public var nextDeadline: Double? {
        guard let press, !press.chorded, !press.holdBegan, let hold, hold.key == press.key else { return nil }
        return press.downAt + hold.minimumDuration
    }

    /// 当前是否处于长按说话中。
    public var isHolding: Bool { press?.holdBegan == true && press?.chorded == false }

    public mutating func handle(_ input: Input, at time: Double) -> [HotkeyAction] {
        switch input {
        case let .modifierDown(key, othersHeld):
            if press != nil { return chord() } // 按着一个修饰键时又按下另一个
            guard !othersHeld, key == multiTap?.key || key == hold?.key else {
                resetTaps()
                return []
            }
            if tapKey != key || time - lastTapDownAt > (multiTap?.maxInterval ?? 0) { resetTaps() }
            press = Press(key: key, downAt: time)
            lastTapDownAt = time
            return []

        case let .modifierUp(key):
            guard let p = press, p.key == key else { return [] }
            press = nil
            if p.chorded { resetTaps(); return [] }
            if p.holdBegan { resetTaps(); return [.holdEnded] }
            let maxTap = hold?.key == key ? hold!.minimumDuration : Self.defaultMaxTapDuration
            guard time - p.downAt < maxTap, let multiTap, multiTap.key == key else { resetTaps(); return [] }
            tapKey = key
            tapCount += 1
            if tapCount >= multiTap.count {
                resetTaps()
                return [.toggle]
            }
            return []

        case .otherKey:
            resetTaps()
            return press != nil ? chord() : []

        case .tick:
            guard let deadline = nextDeadline, time >= deadline else { return [] }
            press?.holdBegan = true
            resetTaps()
            return [.holdBegan]
        }
    }

    /// 事件来源中断（监听被系统停用、睡眠）时调用，保证不会卡在"按住"。
    public mutating func reset() -> [HotkeyAction] {
        let wasHolding = isHolding
        press = nil
        resetTaps()
        return wasHolding ? [.holdCancelled] : []
    }

    private mutating func chord() -> [HotkeyAction] {
        guard var p = press, !p.chorded else { return [] }
        p.chorded = true
        press = p
        resetTaps()
        return p.holdBegan ? [.holdCancelled] : []
    }

    private mutating func resetTaps() {
        tapKey = nil
        tapCount = 0
    }
}

/// 把 flagsChanged 事件（键码 + CGEventFlags 原始值）翻译成识别器的输入（纯逻辑）。
public enum ModifierFlagsDecoder {
    // CGEventFlags 的通用修饰键位。
    static let shiftMask: UInt64 = 0x0002_0000
    static let controlMask: UInt64 = 0x0004_0000
    static let optionMask: UInt64 = 0x0008_0000
    static let commandMask: UInt64 = 0x0010_0000
    static let fnMask: UInt64 = 0x0080_0000

    /// IOKit 的区分左右的设备位（NX_DEVICE*KEYMASK）。fn 没有设备位，用通用位。
    static func deviceBit(_ key: ModifierKey) -> UInt64 {
        switch key {
        case .leftControl: 0x0000_0001
        case .leftShift: 0x0000_0002
        case .rightShift: 0x0000_0004
        case .leftCommand: 0x0000_0008
        case .rightCommand: 0x0000_0010
        case .leftOption: 0x0000_0020
        case .rightOption: 0x0000_0040
        case .rightControl: 0x0000_2000
        case .function: fnMask
        }
    }

    /// flagsChanged 事件 → 识别器输入。不是已知修饰键（如大写锁定）时返回 `.otherKey`。
    public static func decode(keyCode: UInt16, flags: UInt64) -> ModifierGestureRecognizer.Input {
        guard let key = ModifierKey(keyCode: keyCode) else { return .otherKey }
        guard flags & deviceBit(key) != 0 else { return .modifierUp(key) }
        let othersHeld = ModifierKey.allCases.contains { $0 != key && flags & deviceBit($0) != 0 }
        return .modifierDown(key, othersHeld: othersHeld)
    }
}
