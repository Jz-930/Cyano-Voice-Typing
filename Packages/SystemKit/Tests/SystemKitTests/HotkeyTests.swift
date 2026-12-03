import Carbon.HIToolbox
@testable import SystemKit
import Testing

@Suite("快捷键设置")
struct HotkeyBindingTests {
    @Test func 默认快捷键是选项加空格且不需要输入监控() throws {
        #expect(HotkeyBinding.default.displayString == "⌥Space")
        #expect(!HotkeyBinding.default.requiresInputMonitoring)
        try HotkeyBinding.default.validate()
    }

    @Test func 单按修饰键需要输入监控() {
        #expect(HotkeyBinding.soloModifier(.rightOption).requiresInputMonitoring)
        #expect(HotkeyBinding.soloModifier(.function).displayString == "fn")
    }

    @Test func 无修饰键的普通键不合法_功能键合法() throws {
        #expect(throws: HotkeyError.self) { try HotkeyBinding.combo(keyCode: 0x00, modifiers: []).validate() }
        #expect(throws: HotkeyError.self) { try HotkeyBinding.combo(keyCode: 0x00, modifiers: [.shift]).validate() }
        #expect(throws: HotkeyError.self) { try HotkeyBinding.combo(keyCode: 0x3A, modifiers: [.command]).validate() }
        try HotkeyBinding.combo(keyCode: 0x69, modifiers: []).validate() // F13
    }

    @Test func 修饰键按系统顺序显示() {
        #expect(HotkeyModifiers([.command, .shift, .option, .control]).symbols == "⌃⌥⇧⌘")
    }

    @Test func 能存取() throws {
        let b = HotkeyBinding.combo(keyCode: 0x31, modifiers: [.control, .option])
        let data = try JSONEncoder().encode(b)
        #expect(try JSONDecoder().decode(HotkeyBinding.self, from: data) == b)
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

@Suite("单按修饰键识别")
struct SoloModifierDetectorTests {
    // 右 ⌥ 按下时的标志：通用 option 位 + 右 option 设备位。
    let rOptDown: UInt64 = 0x0008_0000 | 0x40
    let lOptDown: UInt64 = 0x0008_0000 | 0x20
    let none: UInt64 = 0x100 // 非修饰位（NX_NONCOALSESCEDMASK）不影响判断

    @Test func 按下松开() {
        var d = SoloModifierDetector(key: .rightOption)
        #expect(d.handle(.flagsChanged(keyCode: 0x3D, flags: rOptDown)) == .pressed)
        #expect(d.isHeld)
        #expect(d.handle(.flagsChanged(keyCode: 0x3D, flags: none)) == .released)
        #expect(!d.isHeld)
    }

    @Test func 按住期间打字视为组合键_作废且不报松开() {
        var d = SoloModifierDetector(key: .rightOption)
        _ = d.handle(.flagsChanged(keyCode: 0x3D, flags: rOptDown))
        #expect(d.handle(.keyDown(keyCode: 0x00)) == .interrupted)
        #expect(d.handle(.keyDown(keyCode: 0x01)) == nil) // 只报一次
        #expect(d.handle(.flagsChanged(keyCode: 0x3D, flags: none)) == nil)
        // 下一次正常按压不受影响
        #expect(d.handle(.flagsChanged(keyCode: 0x3D, flags: rOptDown)) == .pressed)
    }

    @Test func 按住期间按别的修饰键也作废() {
        var d = SoloModifierDetector(key: .rightOption)
        _ = d.handle(.flagsChanged(keyCode: 0x3D, flags: rOptDown))
        #expect(d.handle(.flagsChanged(keyCode: 0x38, flags: rOptDown | 0x0002_0000 | 0x02)) == .interrupted)
    }

    @Test func 已按着别的修饰键时不触发() {
        var d = SoloModifierDetector(key: .rightOption)
        // 先按着 ⌘，再按右 ⌥
        #expect(d.handle(.flagsChanged(keyCode: 0x3D, flags: rOptDown | 0x0010_0000 | 0x08)) == nil)
        #expect(!d.isHeld)
    }

    @Test func 已按着左侧同类键时不触发() {
        var d = SoloModifierDetector(key: .rightOption)
        #expect(d.handle(.flagsChanged(keyCode: 0x3D, flags: rOptDown | lOptDown)) == nil)
    }

    @Test func 左侧同类键不算目标键() {
        var d = SoloModifierDetector(key: .rightOption)
        #expect(d.handle(.flagsChanged(keyCode: 0x3A, flags: lOptDown)) == nil)
        #expect(!d.isHeld)
    }

    @Test func fn键用通用位判断() {
        var d = SoloModifierDetector(key: .function)
        #expect(d.handle(.flagsChanged(keyCode: 0x3F, flags: 0x0080_0000)) == .pressed)
        #expect(d.handle(.flagsChanged(keyCode: 0x3F, flags: 0)) == .released)
    }

    @Test func 监听被停用时复位() {
        var d = SoloModifierDetector(key: .rightOption)
        _ = d.handle(.flagsChanged(keyCode: 0x3D, flags: rOptDown))
        #expect(d.reset() == .interrupted)
        #expect(!d.isHeld)
        #expect(d.reset() == nil)
    }
}
