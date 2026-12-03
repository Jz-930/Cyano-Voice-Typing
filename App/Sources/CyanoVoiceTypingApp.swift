import AppKit
import CoreFoundation
import SwiftUI
import VoiceUI

/// 应用入口：菜单栏常驻，不显示 Dock 图标（Info.plist 里 LSUIElement = YES）。
/// 界面都来自 VoiceUI：菜单栏图标和菜单、设置窗口、首次引导；浮窗在 `AppModel` 里经 `FloatingPanelHost` 显示。
@main
struct CyanoVoiceTypingApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycle.self) private var lifecycle
    @State private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarMenu(state: model.menuState, actions: model.menuActions)
            #if DEBUG
                if DebugDictation.isIsolated {
                    Divider()
                    Menu("调试") { DebugMenu(model: model) }
                }
            #endif
        } label: {
            MenuBarLabel(style: model.menuState.iconStyle)
                .modifier(WindowActionsCapture(router: model.windows))
        }
        .menuBarExtraStyle(.menu)

        // 设置窗口。启动时不自动打开，也不随上次退出时的状态恢复。
        Window(VoiceUIText.settingsWindowTitle, id: WindowRouter.WindowID.settings.rawValue) {
            SettingsView(values: Binding(get: { model.settingsValues }, set: { model.updateSettings($0) }),
                         status: model.settingsStatus, actions: model.settingsActions)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        // 首次引导。首次启动且缺权限时由 AppModel 自动打开，之后可从设置的"权限"页再打开。
        Window(VoiceUIText.appName, id: WindowRouter.WindowID.onboarding.rawValue) {
            OnboardingView(state: model.onboardingState, actions: model.onboardingActions)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

@MainActor
private final class AppLifecycle: NSObject, NSApplicationDelegate {
    private var terminating = false

    func applicationDidBecomeActive(_ notification: Notification) {
        AppModel.shared.refreshLoginItem()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !terminating else { return .terminateLater }
        terminating = true
        let model = AppModel.shared
        model.prepareToQuit()
        let inserter = model.inserter
        Task.detached {
            await inserter.finish()
            // 调用 terminate 后 AppKit 可停在模态运行循环，主队列上的 Task 此时无法继续执行。
            let mainLoop = CFRunLoopGetMain()
            let modes = [RunLoop.Mode.default.rawValue, RunLoop.Mode.modalPanel.rawValue] as CFArray
            CFRunLoopPerformBlock(mainLoop, modes) {
                MainActor.assumeIsolated { NSApplication.shared.reply(toApplicationShouldTerminate: true) }
            }
            CFRunLoopWakeUp(mainLoop)
        }
        return .terminateLater
    }
}
