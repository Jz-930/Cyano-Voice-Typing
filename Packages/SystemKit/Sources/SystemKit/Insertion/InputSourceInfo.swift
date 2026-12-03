import AppKit
import Carbon.HIToolbox
import Foundation

/// 当前键盘输入源的信息。TIS 接口要求主线程。
@MainActor
public enum InputSourceInfo {
    /// 例如 `com.apple.inputmethod.SCIM.ITABC`（简体拼音）、`com.apple.keylayout.ABC`。
    public static func currentID() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID)
        else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    /// 输入源可组字或无法识别时，跨进程无法判断该控件是否已有组字。
    public static func isInputMethodActive() -> Bool {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceType)
        else { return true }
        let type = Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue()
        return !CFEqual(type, kTISTypeKeyboardLayout)
    }
}

/// 本应用的输入控件可以报告 marked text；其他应用的控件交给系统原生粘贴路径。
enum InputComposition: Sendable, Equatable {
    case unmarked
    case marked
    case unknown

    init(sourceCanCompose: Bool, localMarkedText: Bool?) {
        switch localMarkedText {
        case true?: self = .marked
        case false?: self = .unmarked
        case nil: self = sourceCanCompose ? .unknown : .unmarked
        }
    }

    @MainActor
    static func current(in pid: pid_t) -> Self {
        let client = if pid == ProcessInfo.processInfo.processIdentifier {
            NSApp?.keyWindow?.firstResponder as? any NSTextInputClient
        } else { nil as (any NSTextInputClient)? }
        return Self(sourceCanCompose: InputSourceInfo.isInputMethodActive(), localMarkedText: client?.hasMarkedText())
    }

    /// 直写选区可能改变组字。无法确认时允许原生粘贴，由目标应用处理其输入法状态。
    var allowsSelectionWrite: Bool { self == .unmarked }

    var requiresManualPaste: Bool { self == .marked }
}
