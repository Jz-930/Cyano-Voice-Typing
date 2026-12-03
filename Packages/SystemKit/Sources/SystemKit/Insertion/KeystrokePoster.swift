import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// 模拟 ⌘V。
enum KeystrokePoster {
    /// 在当前键盘布局里找出"按住 ⌘ 时打出 v"的物理键。
    /// QWERTY 下就是 kVK_ANSI_V；Dvorak 等布局下位置不同，应用按字符匹配菜单快捷键，所以要按布局找。
    /// 输入法相关的 TIS 接口要求在主线程调用。
    @MainActor
    static func pasteKeyCode() -> CGKeyCode {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return CGKeyCode(KeyCodes.ansiV) }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        let found: CGKeyCode? = data.withUnsafeBytes { buf in
            guard let base = buf.baseAddress else { return nil }
            let layout = base.assumingMemoryBound(to: UCKeyboardLayout.self)
            let cmdState = UInt32((cmdKey >> 8) & 0xFF)
            for code in UInt16(0) ..< 128 {
                var dead: UInt32 = 0
                var len = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDisplay), cmdState,
                                            UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                            &dead, chars.count, &len, &chars)
                if status == noErr, len == 1, chars[0] == UniChar(UInt8(ascii: "v")) { return CGKeyCode(code) }
            }
            return nil
        }
        return found ?? CGKeyCode(KeyCodes.ansiV)
    }

    /// 发送一次 ⌘V（按下、松开）。可在任意线程调用。
    /// 返回 false 表示事件无法创建。注意：没有辅助功能权限时系统会静默丢弃事件，这里无法察觉，调用方要先查权限。
    static func postPaste(keyCode: CGKeyCode) -> Bool {
        let source = CGEventSource(stateID: .combinedSessionState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else { return false }
        // 显式只带 ⌘，避免用户此刻还按着的其他修饰键（如按住说话的右 ⌥）混进来变成别的快捷键。
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }
}
