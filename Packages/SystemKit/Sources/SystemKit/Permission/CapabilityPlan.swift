import Foundation

/// 根据权限状态决定各项能力怎么降级（纯逻辑）。
///
/// | 缺的权限 | 影响 | 降级 |
/// | --- | --- | --- |
/// | 麦克风 | 不能录音 | 按快捷键时只提示去授权，不进入录音 |
/// | 辅助功能 | 不能模拟 ⌘V，也不能用辅助功能接口写入 | 结果只写剪贴板，提示用户手动粘贴 |
/// | 输入监控 | 不能监听连按 / 长按修饰键 | 只保留组合键；设置里没有组合键时临时启用 ⌥Space |
public struct CapabilityPlan: Equatable, Sendable {
    public enum InsertionMode: Equatable, Sendable {
        /// 剪贴板加模拟 ⌘V（默认）。
        case paste
        /// 只写剪贴板并提示用户手动粘贴。
        case clipboardOnly
    }

    public var canRecord: Bool
    public var insertionMode: InsertionMode
    /// 实际应当启用的快捷键设置（缺输入监控时去掉连按和长按）。
    public var effectiveHotkeys: HotkeyConfiguration
    /// 是否因缺权限去掉了连按/长按。
    public var hotkeysDegraded: Bool
    /// 缺少、需要提示用户去授权的权限，按重要程度排序。
    public var missing: [PermissionKind]

    public static func evaluate(_ s: PermissionSnapshot, hotkeys: HotkeyConfiguration) -> CapabilityPlan {
        var missing: [PermissionKind] = []
        let canRecord = s.microphone == .granted
        if !canRecord { missing.append(.microphone) }
        let canPaste = s.accessibility == .granted
        if !canPaste { missing.append(.accessibility) }
        var effective = hotkeys
        var degraded = false
        if hotkeys.needsModifierMonitoring, s.inputMonitoring != .granted {
            missing.append(.inputMonitoring)
            effective.multiTap = nil
            effective.hold = nil
            if effective.combo == nil { effective.combo = .optionSpace }
            degraded = true
        }
        return CapabilityPlan(canRecord: canRecord, insertionMode: canPaste ? .paste : .clipboardOnly,
                              effectiveHotkeys: effective, hotkeysDegraded: degraded, missing: missing)
    }
}
