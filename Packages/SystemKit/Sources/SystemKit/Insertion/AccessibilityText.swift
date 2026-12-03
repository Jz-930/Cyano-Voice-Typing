import ApplicationServices
import Foundation

/// 读取焦点元素的类型与进程标识，按需写入选中文字。所有调用都是跨进程通信，对方无响应时会卡住，
/// 所以只在后台调用，单次调用超时 150 毫秒。
enum AccessibilityText {
    static let timeout: Float = 0.15

    /// 焦点元素的摘要，仅包含定位和写入需要的元数据。
    struct FocusInfo: Sendable {
        var appPID: pid_t
        var role: String?
        var selectedTextSettable: Bool
        var isSecure: Bool
    }

    static func focusedElement(in pid: pid_t? = nil) -> AXUIElement? {
        let system = pid.map(AXUIElementCreateApplication) ?? AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, timeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        let element = value as! AXUIElement // 类型已核对
        AXUIElementSetMessagingTimeout(element, timeout)
        return element
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    static func info(_ element: AXUIElement) -> FocusInfo {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        let role = string(element, kAXRoleAttribute)
        return FocusInfo(appPID: pid, role: role, selectedTextSettable: isSelectedTextSettable(element),
                         isSecure: isSecure(element))
    }

    static func supportsSelectionWrite(_ element: AXUIElement) -> Bool {
        let role = string(element, kAXRoleAttribute)
        return (role == kAXTextFieldRole || role == kAXTextAreaRole) && isSelectedTextSettable(element)
    }

    private static func isSelectedTextSettable(_ element: AXUIElement) -> Bool {
        var settable = DarwinBoolean(false)
        let result = AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable)
        return result == .success && settable.boolValue
    }

    static func isSecure(_ element: AXUIElement) -> Bool {
        string(element, kAXSubroleAttribute) == (kAXSecureTextFieldSubrole as String)
    }

    /// 用"替换选中文字"的方式在光标处写入。返回系统报告的结果；
    /// 系统回执只代表写入请求成功。不得读取其他应用的正文确认。
    static func insertAtSelection(_ text: String, into element: AXUIElement) -> AXError {
        AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString)
    }
}
