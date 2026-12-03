import SwiftUI
import VoiceUI

/// 演示程序各处共用的开关。窗口里的工具条和"演示"菜单改的是同一份。
@MainActor
@Observable
final class DemoModel {
    static let shared = DemoModel()

    var tab: String
    var appearance: String
    var placement: HUDPlacement
    var busyWall: Bool
    var reduceMotion: Bool
    var reduceTransparency: Bool
    /// 菜单栏里那个真图标现在的样子。
    var menuActivity = 0

    private init() {
        let o = DemoOptions.current
        tab = o.tab
        appearance = o.appearance ?? "system"
        placement = o.placement
        busyWall = o.busyWall
        reduceMotion = o.reduceMotion
        reduceTransparency = o.reduceTransparency
    }

    var colorScheme: ColorScheme? {
        appearance == "light" ? .light : appearance == "dark" ? .dark : nil
    }

    static let tabs = [("hud", "浮窗"), ("menu", "菜单栏"), ("settings", "设置窗口"), ("onboarding", "首次引导")]
    static let activities: [(String, MenuBarActivity)] = [
        ("空闲", .idle), ("模型加载中", .loadingModel(progress: 0.62)), ("聆听中", .listening),
        ("处理中", .processing), ("需要处理", .needsAttention("缺少辅助功能权限")),
    ]
}
