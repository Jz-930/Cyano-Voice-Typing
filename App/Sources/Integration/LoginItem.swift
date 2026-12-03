import ServiceManagement

enum LoginItem {
    struct State: Sendable {
        var enabled = false
        var issue: String?
    }

    static func state() -> State { state(of: SMAppService.mainApp) }

    static func update(enabled: Bool) -> State {
        let service = SMAppService.mainApp
        if state(of: service).enabled != enabled {
            do {
                if enabled { try service.register() } else { try service.unregister() }
            } catch {
                var current = state(of: service)
                current.issue = enabled ? String(localized: "无法注册登录项。") : String(localized: "无法移除登录项。")
                return current
            }
        }
        return state(of: service)
    }

    private static func state(of service: SMAppService) -> State {
        switch service.status {
        case .enabled: State(enabled: true)
        case .requiresApproval:
            State(enabled: true, issue: String(localized: "请在系统设置的「登录项与扩展」中允许本应用。"))
        case .notRegistered, .notFound: State()
        @unknown default: State(issue: String(localized: "暂时无法获取登录项状态。"))
        }
    }
}
