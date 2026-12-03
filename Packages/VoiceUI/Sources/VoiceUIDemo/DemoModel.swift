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
    var brightWall: Bool
    var nightWall: Bool
    var reduceMotion: Bool
    var reduceTransparency: Bool
    /// 菜单栏里那个真图标现在的样子。
    var menuActivity = 0
    /// 浮窗页：用真的面板显示，而不是画在舞台里。
    var usePanel: Bool
    /// 演示窗口的框（屏幕坐标），截图脚本按它截区域。
    @ObservationIgnored var windowFrame = CGRect.zero

    private init() {
        let o = DemoOptions.current
        tab = o.tab
        appearance = o.appearance ?? "system"
        placement = o.placement
        busyWall = o.busyWall
        brightWall = o.brightWall
        nightWall = o.nightWall
        reduceMotion = o.reduceMotion
        reduceTransparency = o.reduceTransparency
        usePanel = o.usePanel
        menuActivity = o.menuActivity
    }

    var colorScheme: ColorScheme? {
        appearance == "light" ? .light : appearance == "dark" ? .dark : nil
    }

    /// 菜单栏里那个真图标点开后的菜单状态（含省电模式开关）。
    var menuState: MenuBarState {
        var s = MenuBarSamples.state(Self.activities[menuActivity].1)
        let o = DemoOptions.current
        s.powerSaving = o.powerSaving
        if s.activity == .listening { s.sessionPowerSaving = o.menuNextTime ? !o.powerSaving : o.powerSaving }
        return s
    }

    static let tabs = [("hud", "浮窗"), ("menu", "菜单栏"), ("settings", "设置窗口"), ("onboarding", "首次引导")]
    static let activities: [(String, MenuBarActivity)] = [
        ("空闲", .idle), ("模型加载中", .loadingModel(progress: 0.62)), ("聆听中", .listening),
        ("处理中", .processing), ("需要处理", .needsAttention("缺少辅助功能权限")),
    ]
}
