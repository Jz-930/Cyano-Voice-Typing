import ApplicationServices
import Foundation

/// 通过辅助功能接口读写当前焦点输入框。所有调用都是跨进程通信，对方无响应时会卡住，
/// 所以只在后台调用，并把超时压到 1 秒。
enum AccessibilityText {
    static let timeout: Float = 1.0

    /// 焦点元素的摘要，用于调试和验证（不含正文内容本身，只有长度和是否包含某段文字）。
    struct FocusInfo: Sendable {
        var appPID: pid_t
        var role: String?
        var valueLength: Int?
        var selectedTextSettable: Bool
        var isSecure: Bool
    }

    static func focusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, timeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        let element = value as! AXUIElement // 类型已核对
        AXUIElementSetMessagingTimeout(element, timeout)
        return element
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    static func info(_ element: AXUIElement) -> FocusInfo {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        var settable = DarwinBoolean(false)
        AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable)
        let role = string(element, kAXRoleAttribute)
        let subrole = string(element, kAXSubroleAttribute)
        return FocusInfo(appPID: pid, role: role, valueLength: string(element, kAXValueAttribute)?.count,
                         selectedTextSettable: settable.boolValue,
                         isSecure: subrole == (kAXSecureTextFieldSubrole as String))
    }

    /// 用"替换选中文字"的方式在光标处写入。返回系统报告的结果；
    /// 注意不少应用（Electron、部分网页）会报告成功却没有真正写入，调用方需要另行核对。
    static func insertAtSelection(_ text: String, into element: AXUIElement) -> AXError {
        AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString)
    }
}
