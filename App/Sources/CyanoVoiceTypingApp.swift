import SwiftUI

/// 应用入口：菜单栏常驻，不显示 Dock 图标（Info.plist 里 LSUIElement = YES）。
@main
struct CyanoVoiceTypingApp: App {
    @State private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: model.menuBarSymbol)
                .accessibilityLabel("Cyano Voice Typing")
        }
        .menuBarExtraStyle(.menu)
    }
}
