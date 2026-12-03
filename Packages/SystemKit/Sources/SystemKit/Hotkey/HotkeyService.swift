import Foundation
import os

/// 全局快捷键服务。三种触发方式（组合键、连按修饰键、长按修饰键）统一报告成 `HotkeyAction`。
///
/// ```swift
/// let hotkeys = HotkeyService()
/// hotkeys.onAction = { action in ... }        // .toggle / .holdBegan / .holdEnded / .holdCancelled
/// let result = try hotkeys.apply(.default)    // 组合键注册失败时抛错并保留原设置
/// if !result.modifierMonitoringActive { ... } // 连按/长按缺"输入监控"权限，组合键照常可用
/// hotkeys.setEscapeCapture(true)              // 只在录音期间接管 Esc
/// ```
@MainActor
public final class HotkeyService {
    public struct ApplyResult: Equatable, Sendable {
        /// 连按/长按是否在工作。配置里没开或缺权限时为 false。
        public var modifierMonitoringActive: Bool
        /// 配置里开了连按/长按，但因缺"输入监控"权限没能启用。
        public var modifierMonitoringUnavailable: Bool
    }

    /// 当前生效的配置；从未成功应用过时为 nil。
    public private(set) var configuration: HotkeyConfiguration?
    public var onAction: ((HotkeyAction) -> Void)?
    /// 接管 Esc 期间按下 Esc 时调用。
    public var onEscape: (() -> Void)?
    /// 已应用配置中的修饰键监听在运行期间失效或恢复时调用。
    public var onModifierMonitoringChange: ((Bool) -> Void)?
    public private(set) var isEscapeCaptured = false

    private var comboRegistration: CarbonHotkeyCenter.Registration?
    private var modifierTap: ModifierEventTap?
    private var escapeRegistration: CarbonHotkeyCenter.Registration?
    private let symbolicHotkeys: () -> [SymbolicHotkey]

    /// - Parameter symbolicHotkeys: 读取系统快捷键表的方法，测试时可替换。
    public init(symbolicHotkeys: @escaping () -> [SymbolicHotkey] = SymbolicHotkey.current) {
        self.symbolicHotkeys = symbolicHotkeys
    }

    /// 应用一套快捷键设置。新的组合键注册成功之后才撤掉旧的；组合键失败时抛错，原设置继续有效。
    /// 连按/长按缺权限不算失败：组合键照常生效，结果里标出来，由调用方提示用户去授权。
    @discardableResult
    public func apply(_ config: HotkeyConfiguration) throws(HotkeyError) -> ApplyResult {
        try config.validate()

        var newCombo: CarbonHotkeyCenter.Registration?
        if let combo = config.combo {
            if combo == configuration?.combo, let existing = comboRegistration {
                newCombo = existing
            } else {
                if SymbolicHotkey.conflicts(keyCode: combo.keyCode, modifiers: combo.modifiers, in: symbolicHotkeys()) {
                    throw .reservedBySystem
                }
                newCombo = try CarbonHotkeyCenter.shared.register(keyCode: combo.keyCode, modifiers: combo.modifiers) { [weak self] event in
                    if event == .pressed { self?.onAction?(.toggle) }
                }
            }
        }

        var newTap: ModifierEventTap?
        var unavailable = false
        if config.needsModifierMonitoring {
            let tap = ModifierEventTap(multiTap: config.multiTap, hold: config.hold, monitoringChanged: { [weak self] active in
                self?.onModifierMonitoringChange?(active)
            }) { [weak self] in self?.onAction?($0) }
            do {
                try tap.start()
            } catch {
                unavailable = true
                if config.combo == nil {
                    newCombo?.cancel()
                    throw error // 没有组合键兜底，整套设置不可用
                }
            }
            tap.watch()
            newTap = tap
        }

        if comboRegistration !== newCombo { comboRegistration?.cancel() }
        modifierTap?.stop()
        comboRegistration = newCombo
        modifierTap = newTap
        configuration = config
        Log.hotkey.notice("快捷键已应用：\(config.summary, privacy: .public)\(unavailable ? "（连按/长按缺输入监控权限，未启用）" : "", privacy: .public)")
        return ApplyResult(modifierMonitoringActive: newTap?.isActive == true, modifierMonitoringUnavailable: unavailable)
    }

    /// 撤掉全部快捷键（例如在设置界面录制新快捷键期间）。
    public func suspend() {
        setEscapeCapture(false)
        comboRegistration?.cancel()
        comboRegistration = nil
        modifierTap?.stop()
        modifierTap = nil
        configuration = nil
    }

    /// 接管或归还 Esc。接管期间 Esc 不会传给前台应用。
    /// 用不带修饰键的 Carbon 注册实现，不需要任何权限。
    /// 会话可取消时 Esc 优先取消听写。跨进程无法可靠判断输入法候选窗是否展开。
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
}
