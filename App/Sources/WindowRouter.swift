import AppKit
import SwiftUI

/// 设置窗口和首次引导窗口的打开、关闭。
///
/// 两个窗口是 SwiftUI 的 `Window` 场景，只能用环境里的 `openWindow` / `dismissWindow` 开关；
/// 这两个动作由菜单栏图标视图在启动时交过来（`WindowActionsCapture`），之后应用里任何地方都可以经这里开关窗口。
/// 动作还没交过来时先记下，交来后补开。
@MainActor
final class WindowRouter {
    enum WindowID: String, CaseIterable {
        case settings
        case onboarding
    }

    private var open: ((String) -> Void)?
    private var dismiss: ((String) -> Void)?
    private var pending: [WindowID] = []

    func install(open: @escaping (String) -> Void, dismiss: @escaping (String) -> Void) {
        self.open = open
        self.dismiss = dismiss
        let queued = pending
        pending = []
        queued.forEach(show)
    }

    /// 打开（已开着就拿到最前）。本应用没有 Dock 图标，要先激活自己窗口才会到前台。
    func show(_ id: WindowID) {
        guard let open else {
            if !pending.contains(id) { pending.append(id) }
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        open(id.rawValue)
        // 应用不在前台时新窗口可能排在别的应用后面，再往前拿一次。
        DispatchQueue.main.async {
            MainActor.assumeIsolated { Self.window(id)?.orderFrontRegardless() }
        }
    }

    func close(_ id: WindowID) {
        dismiss?(id.rawValue)
    }

    /// 找到某个场景的窗口（SwiftUI 把场景的 id 放在窗口标识里）。
    static func window(_ id: WindowID) -> NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(id.rawValue) == true }
    }
}

/// 把环境里的开窗、关窗动作交给 `WindowRouter`。放在菜单栏图标视图上（它在启动时就建好）。
struct WindowActionsCapture: ViewModifier {
    let router: WindowRouter
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    func body(content: Content) -> some View {
        content.onAppear {
            router.install(open: { openWindow(id: $0) }, dismiss: { dismissWindow(id: $0) })
        }
    }
}
