import Carbon.HIToolbox
import Foundation

/// 当前键盘输入法的信息，用于诊断（例如记录"在拼音输入法下输入"）。TIS 接口要求主线程。
@MainActor
public enum InputSourceInfo {
    /// 例如 `com.apple.inputmethod.SCIM.ITABC`（简体拼音）、`com.apple.keylayout.ABC`。
    public static func currentID() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID)
        else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    /// 活动输入源可组字或类型未知时，避免对目标直接发送粘贴。
    public static func isInputMethodActive() -> Bool {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceType)
        else { return true }
        let type = Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue()
        return !CFEqual(type, kTISTypeKeyboardLayout)
    }
}
