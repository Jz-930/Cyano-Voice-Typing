import Carbon.HIToolbox
@testable import SystemKit
import Testing

@Suite("快捷键设置")
struct HotkeyConfigurationTests {
    @Test func 默认是连按两次右Command_外加组合键兜底_长按关闭() throws {
        let d = HotkeyConfiguration.default
        #expect(d.multiTap == MultiTapTrigger(key: .rightCommand, count: 2, maxInterval: 0.35))
        #expect(d.hold == nil)
        #expect(d.combo == .optionSpace)
        #expect(d.needsModifierMonitoring)
        try d.validate()
        #expect(d.summary == "⌥Space / 连按 2 次 右 ⌘")
    }

    @Test func 组合键合法性() throws {
        #expect(throws: HotkeyError.self) { try ComboTrigger(keyCode: 0x00, modifiers: []).validate() }
        #expect(throws: HotkeyError.self) { try ComboTrigger(keyCode: 0x00, modifiers: [.shift]).validate() }
        #expect(throws: HotkeyError.self) { try ComboTrigger(keyCode: 0x3A, modifiers: [.command]).validate() }
        try ComboTrigger(keyCode: 0x69, modifiers: []).validate() // F13
    }

    @Test func 连按次数和间隔有范围() {
        #expect(throws: HotkeyError.self) { try MultiTapTrigger(key: .rightShift, count: 4).validate() }
        #expect(throws: HotkeyError.self) { try MultiTapTrigger(key: .rightShift, count: 2, maxInterval: 2).validate() }
        #expect(throws: HotkeyError.self) { try HoldTrigger(key: .function, minimumDuration: 0.05).validate() }
    }

    @Test func 至少开一种() {
        #expect(throws: HotkeyError.self) { try HotkeyConfiguration().validate() }
    }

    @Test func 修饰键区分左右() {
        #expect(ModifierKey(keyCode: 0x36) == .rightCommand)
        #expect(ModifierKey(keyCode: 0x37) == .leftCommand)
        #expect(ModifierKey(keyCode: 0x3C) == .rightShift)
        #expect(ModifierKey(keyCode: 0x38) == .leftShift)
        #expect(Set(ModifierKey.allCases.map(\.keyCode)).count == ModifierKey.allCases.count)
    }

    @Test func 能存取() throws {
        let c = HotkeyConfiguration(combo: nil, multiTap: MultiTapTrigger(key: .rightShift, count: 3), hold: HoldTrigger(key: .function))
        let data = try JSONEncoder().encode(c)
        #expect(try JSONDecoder().decode(HotkeyConfiguration.self, from: data) == c)
    }
}

@Suite("系统快捷键冲突")
struct SymbolicHotkeyTests {
    let table = [
        SymbolicHotkey(keyCode: 0x31, carbonModifiers: UInt32(cmdKey), enabled: true), // ⌘Space 聚焦搜索
        SymbolicHotkey(keyCode: 0x31, carbonModifiers: UInt32(controlKey), enabled: false), // 已关闭的 ⌃Space
        SymbolicHotkey(keyCode: 0x31, carbonModifiers: UInt32(cmdKey | optionKey) | 0x20000, enabled: true), // 带 fn 位
    ]

    @Test func 已启用的系统快捷键算冲突() {
        #expect(SymbolicHotkey.conflicts(keyCode: 0x31, modifiers: [.command], in: table))
    }

    @Test func 已关闭的不算冲突() {
        #expect(!SymbolicHotkey.conflicts(keyCode: 0x31, modifiers: [.control], in: table))
    }

    @Test func 忽略其他修饰位() {
        #expect(SymbolicHotkey.conflicts(keyCode: 0x31, modifiers: [.command, .option], in: table))
        #expect(!SymbolicHotkey.conflicts(keyCode: 0x31, modifiers: [.option], in: table))
    }
}

@Suite("连按与长按判定")
struct ModifierGestureTests {
    typealias R = ModifierGestureRecognizer
    let rCmd = ModifierKey.rightCommand

    /// 依次喂入 (输入, 时间)，收集所有动作。
    func run(_ r: inout R, _ steps: [(R.Input, Double)]) -> [HotkeyAction] {
        steps.flatMap { r.handle($0.0, at: $0.1) }
    }

    func tap(_ key: ModifierKey, at t: Double, length: Double = 0.08) -> [(R.Input, Double)] {
        [(.modifierDown(key, othersHeld: false), t), (.modifierUp(key), t + length)]
    }

    @Test func 连按两次触发切换() {
        var r = R(multiTap: MultiTapTrigger(key: rCmd, count: 2), hold: nil)
        #expect(run(&r, tap(rCmd, at: 0)) == [])
        #expect(run(&r, tap(rCmd, at: 0.25)) == [.toggle])
        // 触发后重新计数
        #expect(run(&r, tap(rCmd, at: 0.6)) == [])
    }

    @Test func 连按三次() {
        var r = R(multiTap: MultiTapTrigger(key: .rightShift, count: 3), hold: nil)
        let acts = run(&r, tap(.rightShift, at: 0) + tap(.rightShift, at: 0.2) + tap(.rightShift, at: 0.4))
        #expect(acts == [.toggle])
    }

    @Test func 间隔太长不算连按() {
        var r = R(multiTap: MultiTapTrigger(key: rCmd, count: 2, maxInterval: 0.35), hold: nil)
        #expect(run(&r, tap(rCmd, at: 0) + tap(rCmd, at: 0.5)) == [])
        // 但第二下可以作为新一轮的第一下
        #expect(run(&r, tap(rCmd, at: 0.8)) == [.toggle])
    }

    @Test func 中间夹了别的键不算() {
        var r = R(multiTap: MultiTapTrigger(key: rCmd, count: 2), hold: nil)
        var steps = tap(rCmd, at: 0)
        steps.append((.otherKey, 0.12))
        steps += tap(rCmd, at: 0.2)
        #expect(run(&r, steps) == [])
    }

    @Test func 按住时打字不算轻按_例如右Command加C() {
        var r = R(multiTap: MultiTapTrigger(key: rCmd, count: 2), hold: nil)
        let acts = run(&r, [
            (.modifierDown(rCmd, othersHeld: false), 0), (.otherKey, 0.05), (.modifierUp(rCmd), 0.1),
        ] + tap(rCmd, at: 0.2))
        #expect(acts == [])
    }

    @Test func 左右不混() {
        var r = R(multiTap: MultiTapTrigger(key: rCmd, count: 2), hold: nil)
        #expect(run(&r, tap(.leftCommand, at: 0) + tap(rCmd, at: 0.2)) == [])
        #expect(run(&r, tap(.leftCommand, at: 1) + tap(.leftCommand, at: 1.2)) == [])
    }

    @Test func 按下时已按着别的修饰键不算() {
        var r = R(multiTap: MultiTapTrigger(key: rCmd, count: 2), hold: nil)
        let acts = run(&r, [(.modifierDown(rCmd, othersHeld: true), 0), (.modifierUp(rCmd), 0.05)] + tap(rCmd, at: 0.2))
        #expect(acts == [])
    }

    @Test func 慢按不算轻按() {
        var r = R(multiTap: MultiTapTrigger(key: rCmd, count: 2), hold: nil)
        #expect(run(&r, tap(rCmd, at: 0, length: 0.5) + tap(rCmd, at: 0.6)) == [])
    }

    @Test func 长按开始与松开() {
        var r = R(multiTap: nil, hold: HoldTrigger(key: .function, minimumDuration: 0.3))
        #expect(r.handle(.modifierDown(.function, othersHeld: false), at: 0) == [])
        #expect(r.nextDeadline == 0.3)
        #expect(r.handle(.tick, at: 0.2) == [])
        #expect(r.handle(.tick, at: 0.3) == [.holdBegan])
        #expect(r.isHolding)
        #expect(r.nextDeadline == nil)
        #expect(r.handle(.modifierUp(.function), at: 2) == [.holdEnded])
    }

    @Test func 短按不触发长按() {
        var r = R(multiTap: nil, hold: HoldTrigger(key: .function, minimumDuration: 0.3))
        _ = r.handle(.modifierDown(.function, othersHeld: false), at: 0)
        #expect(r.handle(.modifierUp(.function), at: 0.1) == [])
        #expect(r.handle(.tick, at: 0.3) == [])
    }

    @Test func 长按判定前打字则不触发_判定后打字则取消() {
        var r = R(multiTap: nil, hold: HoldTrigger(key: .rightOption))
        _ = r.handle(.modifierDown(.rightOption, othersHeld: false), at: 0)
        #expect(r.handle(.otherKey, at: 0.1) == [])
        #expect(r.nextDeadline == nil)
        #expect(r.handle(.tick, at: 0.5) == [])
        #expect(r.handle(.modifierUp(.rightOption), at: 0.6) == [])

        _ = r.handle(.modifierDown(.rightOption, othersHeld: false), at: 1)
        #expect(r.handle(.tick, at: 1.3) == [.holdBegan])
        #expect(r.handle(.otherKey, at: 1.5) == [.holdCancelled])
        #expect(r.handle(.modifierUp(.rightOption), at: 1.6) == [])
    }

    @Test func 长按期间按别的修饰键也取消() {
        var r = R(multiTap: nil, hold: HoldTrigger(key: .rightOption))
        _ = r.handle(.modifierDown(.rightOption, othersHeld: false), at: 0)
        _ = r.handle(.tick, at: 0.3)
        #expect(r.handle(.modifierDown(.leftShift, othersHeld: true), at: 0.5) == [.holdCancelled])
    }

    @Test func 同一个键既能连按又能长按() {
        let cfgTap = MultiTapTrigger(key: rCmd, count: 2)
        let cfgHold = HoldTrigger(key: rCmd, minimumDuration: 0.3)
        var r = R(multiTap: cfgTap, hold: cfgHold)
        // 两下轻按 → 切换，不触发长按
        #expect(run(&r, tap(rCmd, at: 0) + tap(rCmd, at: 0.2)) == [.toggle])
        // 一下轻按后接长按 → 只算长按
        var acts = run(&r, tap(rCmd, at: 1))
        acts += run(&r, [(.modifierDown(rCmd, othersHeld: false), 1.2), (.tick, 1.5), (.modifierUp(rCmd), 2.5)])
        #expect(acts == [.holdBegan, .holdEnded])
        // 长按结束后马上轻按一下，不会和长按凑成连按
        #expect(run(&r, tap(rCmd, at: 2.6)) == [])
    }

    @Test func 事件来源中断时复位() {
        var r = R(multiTap: nil, hold: HoldTrigger(key: .function))
        _ = r.handle(.modifierDown(.function, othersHeld: false), at: 0)
        _ = r.handle(.tick, at: 0.4)
        #expect(r.reset() == [.holdCancelled])
        #expect(!r.isHolding)
        #expect(r.reset() == [])
    }
}

@Suite("修饰键标志位解码")
struct ModifierFlagsDecoderTests {
    @Test func 右Command按下与松开() {
        #expect(ModifierFlagsDecoder.decode(keyCode: 0x36, flags: 0x0010_0000 | 0x10) == .modifierDown(.rightCommand, othersHeld: false))
        #expect(ModifierFlagsDecoder.decode(keyCode: 0x36, flags: 0x100) == .modifierUp(.rightCommand))
    }

    @Test func 同时按着左Command() {
        #expect(ModifierFlagsDecoder.decode(keyCode: 0x36, flags: 0x0010_0000 | 0x10 | 0x08) == .modifierDown(.rightCommand, othersHeld: true))
    }

    @Test func 松开右Command但左Command仍按着() {
        #expect(ModifierFlagsDecoder.decode(keyCode: 0x36, flags: 0x0010_0000 | 0x08) == .modifierUp(.rightCommand))
    }

    @Test func fn用通用位() {
        #expect(ModifierFlagsDecoder.decode(keyCode: 0x3F, flags: 0x0080_0000) == .modifierDown(.function, othersHeld: false))
        #expect(ModifierFlagsDecoder.decode(keyCode: 0x3F, flags: 0) == .modifierUp(.function))
    }

    @Test func 大写锁定算别的键() {
        #expect(ModifierFlagsDecoder.decode(keyCode: 0x39, flags: 0x0001_0000) == .otherKey)
    }
}
