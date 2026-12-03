import Carbon.HIToolbox
import Foundation

/// 用 Carbon 的 `RegisterEventHotKey` 注册普通组合键。不需要任何权限，按键会被本应用独占（不再传给前台应用）。
/// 全进程只装一个事件处理器，按注册号分发。事件在主线程送达。
/// Carbon 快捷键的按下与松开。
enum CarbonKeyEvent: Equatable, Sendable {
    case pressed
    case released
}

@MainActor
final class CarbonHotkeyCenter {
    static let shared = CarbonHotkeyCenter()

    /// 一次注册的凭据；`cancel()` 或释放时注销。
    @MainActor
    final class Registration {
        fileprivate let id: UInt32
        fileprivate var ref: EventHotKeyRef?
        init(id: UInt32, ref: EventHotKeyRef) { self.id = id; self.ref = ref }

        func cancel() {
            guard let ref else { return }
            UnregisterEventHotKey(ref)
            self.ref = nil
            CarbonHotkeyCenter.shared.handlers[id] = nil
        }

        isolated deinit { cancel() }
    }

    private static let signature: OSType = 0x4359_5654 // 'CYVT'
    private var handlers: [UInt32: (CarbonKeyEvent) -> Void] = [:]
    private var nextID: UInt32 = 1
    private var handlerRef: EventHandlerRef?

    private init() {}

    func register(keyCode: UInt16, modifiers: HotkeyModifiers,
                  handler: @escaping (CarbonKeyEvent) -> Void) throws(HotkeyError) -> Registration {
        try installHandlerIfNeeded()
        let id = nextID
        nextID &+= 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(keyCode), Self.carbonModifiers(modifiers),
            EventHotKeyID(signature: Self.signature, id: id),
            GetApplicationEventTarget(), 0, &ref
        )
        guard status == noErr, let ref else { throw .registrationFailed(status: status) }
        handlers[id] = handler
        return Registration(id: id, ref: ref)
    }

    nonisolated static func carbonModifiers(_ m: HotkeyModifiers) -> UInt32 {
        var r: UInt32 = 0
        if m.contains(.command) { r |= UInt32(cmdKey) }
        if m.contains(.option) { r |= UInt32(optionKey) }
        if m.contains(.control) { r |= UInt32(controlKey) }
        if m.contains(.shift) { r |= UInt32(shiftKey) }
        return r
    }

    private func installHandlerIfNeeded() throws(HotkeyError) {
        guard handlerRef == nil else { return }
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hk = EventHotKeyID()
            let err = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                        EventParamType(typeEventHotKeyID), nil,
                                        MemoryLayout<EventHotKeyID>.size, nil, &hk)
            guard err == noErr, hk.signature == CarbonHotkeyCenter.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let kind = GetEventKind(event)
            let id = hk.id
            MainActor.assumeIsolated {
                CarbonHotkeyCenter.shared.dispatch(id: id, pressed: kind == UInt32(kEventHotKeyPressed))
            }
            return noErr
        }, types.count, &types, nil, &handlerRef)
        guard status == noErr else { throw .registrationFailed(status: status) }
    }

    private func dispatch(id: UInt32, pressed: Bool) {
        handlers[id]?(pressed ? .pressed : .released)
    }
}

/// 系统快捷键（"键盘 → 键盘快捷键"里的那些）中的一项。
public struct SymbolicHotkey: Equatable, Sendable {
    public let keyCode: UInt16
    /// Carbon 修饰键位（cmdKey 等）。
    public let carbonModifiers: UInt32
    public let enabled: Bool

    public init(keyCode: UInt16, carbonModifiers: UInt32, enabled: Bool) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.enabled = enabled
    }

    /// 读取当前系统快捷键表。
    public static func current() -> [SymbolicHotkey] {
        var unmanaged: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&unmanaged) == noErr, let array = unmanaged?.takeRetainedValue() as? [[String: Any]] else {
            return []
        }
        return array.compactMap { dict in
            guard let code = dict[kHISymbolicHotKeyCode as String] as? Int,
                  let mods = dict[kHISymbolicHotKeyModifiers as String] as? Int
            else { return nil }
            let enabled = dict[kHISymbolicHotKeyEnabled as String] as? Bool ?? false
            return SymbolicHotkey(keyCode: UInt16(truncatingIfNeeded: code),
                                  carbonModifiers: UInt32(truncatingIfNeeded: mods), enabled: enabled)
        }
    }

    /// 某个组合是否与已启用的系统快捷键冲突。只比较 ⌘⌥⌃⇧ 四个修饰键位。
    public static func conflicts(keyCode: UInt16, modifiers: HotkeyModifiers, in table: [SymbolicHotkey]) -> Bool {
        let relevant = UInt32(cmdKey | optionKey | controlKey | shiftKey)
        let wanted = CarbonHotkeyCenter.carbonModifiers(modifiers)
        return table.contains { $0.enabled && $0.keyCode == keyCode && ($0.carbonModifiers & relevant) == wanted }
    }
}
