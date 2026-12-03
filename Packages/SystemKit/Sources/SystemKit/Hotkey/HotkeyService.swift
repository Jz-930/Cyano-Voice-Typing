import Foundation
import os

/// 全局快捷键服务。
///
/// 用法：
/// ```swift
/// let hotkeys = HotkeyService()
/// hotkeys.onEvent = { event in ... }      // .pressed / .released / .interrupted
/// try hotkeys.activate(.default)          // 失败时抛错并保留原设置
/// hotkeys.setEscapeCapture(true)          // 只在录音期间接管 Esc
/// ```
@MainActor
public final class HotkeyService {
    /// 当前生效的快捷键；从未成功注册过时为 nil。
    public private(set) var binding: HotkeyBinding?
    public var onEvent: ((HotkeyEvent) -> Void)?
    /// 接管 Esc 期间按下 Esc 时调用。
    public var onEscape: (() -> Void)?
    public private(set) var isEscapeCaptured = false

    private var active: ActiveBinding?
    private var escapeRegistration: CarbonHotkeyCenter.Registration?
    private let symbolicHotkeys: () -> [SymbolicHotkey]

    private enum ActiveBinding {
        case carbon(CarbonHotkeyCenter.Registration)
        case tap(SoloModifierTap)

        @MainActor func tearDown() {
            switch self {
            case let .carbon(r): r.cancel()
            case let .tap(t): t.stop()
            }
        }
    }

    /// - Parameter symbolicHotkeys: 读取系统快捷键表的方法，测试时可替换。
    public init(symbolicHotkeys: @escaping () -> [SymbolicHotkey] = SymbolicHotkey.current) {
        self.symbolicHotkeys = symbolicHotkeys
    }

    /// 启用一个快捷键。新的注册成功之后才撤掉旧的；失败时抛错，原设置继续有效。
    public func activate(_ newBinding: HotkeyBinding) throws(HotkeyError) {
        try newBinding.validate()
        if newBinding == binding, active != nil { return }
        let created: ActiveBinding
        switch newBinding {
        case let .combo(keyCode, modifiers):
            if SymbolicHotkey.conflicts(keyCode: keyCode, modifiers: modifiers, in: symbolicHotkeys()) {
                throw .reservedBySystem
            }
            let reg = try CarbonHotkeyCenter.shared.register(keyCode: keyCode, modifiers: modifiers) { [weak self] in
                self?.deliver($0)
            }
            created = .carbon(reg)
        case let .soloModifier(key):
            let tap = SoloModifierTap(key: key) { [weak self] in self?.deliver($0) }
            try tap.start()
            created = .tap(tap)
        }
        active?.tearDown()
        active = created
        binding = newBinding
        Log.hotkey.notice("快捷键已启用：\(newBinding.displayString, privacy: .public)")
    }

    /// 撤掉当前快捷键（例如在设置界面录制新快捷键期间）。
    public func deactivate() {
        active?.tearDown()
        active = nil
    }

    /// 接管或归还 Esc。接管期间 Esc 不会传给前台应用。
    /// 用不带修饰键的 Carbon 注册实现，不需要任何权限。
    @discardableResult
    public func setEscapeCapture(_ enabled: Bool) -> Bool {
        guard enabled != isEscapeCaptured else { return true }
        if enabled {
            do {
                escapeRegistration = try CarbonHotkeyCenter.shared.register(keyCode: KeyCodes.escape, modifiers: []) { [weak self] event in
                    if event == .pressed { self?.onEscape?() }
                }
                isEscapeCaptured = true
            } catch {
                Log.hotkey.error("接管 Esc 失败：\(error.description, privacy: .public)")
                return false
            }
        } else {
            escapeRegistration?.cancel()
            escapeRegistration = nil
            isEscapeCaptured = false
        }
        return true
    }

    private func deliver(_ event: HotkeyEvent) {
        onEvent?(event)
    }
}
