import Foundation

/// 根据权限状态决定各项能力怎么降级（纯逻辑）。
///
/// | 缺的权限 | 影响 | 降级 |
/// | --- | --- | --- |
/// | 麦克风 | 不能录音 | 按快捷键时只提示去授权，不进入录音 |
/// | 辅助功能 | 不能模拟 ⌘V，也不能用辅助功能接口写入 | 结果只写剪贴板，提示用户手动粘贴 |
/// | 输入监控 | 不能监听单按修饰键 | 改用默认组合键（Carbon 注册不需要权限） |
public struct CapabilityPlan: Equatable, Sendable {
    public enum InsertionMode: Equatable, Sendable {
        /// 剪贴板加模拟 ⌘V（默认）。
        case paste
        /// 只写剪贴板并提示用户手动粘贴。
        case clipboardOnly
    }

    public var canRecord: Bool
    public var insertionMode: InsertionMode
    /// 实际应当启用的快捷键（可能因缺权限从单按修饰键退回到默认组合键）。
    public var effectiveHotkey: HotkeyBinding
    /// 是否发生了快捷键退回。
    public var hotkeyFellBack: Bool
    /// 缺少、需要提示用户去授权的权限，按重要程度排序。
    public var missing: [PermissionKind]

    public static func evaluate(_ s: PermissionSnapshot, preferredHotkey: HotkeyBinding,
                                fallbackHotkey: HotkeyBinding = .default) -> CapabilityPlan
    {
        var missing: [PermissionKind] = []
        let canRecord = s.microphone == .granted
        if !canRecord { missing.append(.microphone) }
        let canPaste = s.accessibility == .granted
        if !canPaste { missing.append(.accessibility) }
        var hotkey = preferredHotkey
        var fellBack = false
        if preferredHotkey.requiresInputMonitoring, s.inputMonitoring != .granted {
            missing.append(.inputMonitoring)
            hotkey = fallbackHotkey
            fellBack = true
        }
        return CapabilityPlan(canRecord: canRecord,
                              insertionMode: canPaste ? .paste : .clipboardOnly,
                              effectiveHotkey: hotkey, hotkeyFellBack: fellBack, missing: missing)
    }
}
