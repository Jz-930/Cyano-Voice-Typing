import CoreGraphics
import Foundation
@testable import SystemKit
import Testing

/// 取光标的三种结果（拿到 / 拿不到 / 超时）到浮窗锚点的选择。
struct CaretPlacementTests {
    /// 主屏 1512×982，右侧副屏 1920×1080。
    let screens = [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 1512, y: 0, width: 1920, height: 1080)]
    let caret = CGRect(x: 400, y: 500, width: 2, height: 18)

    @Test func 跟随光标_拿到矩形时贴着光标() {
        let anchor = CaretPlacement.anchor(preference: .followCaret, lookup: .found(caret), screens: screens)
        #expect(anchor == .near(rect: caret))
    }

    @Test func 跟随光标_拿不到时放屏幕底部() {
        let anchor = CaretPlacement.anchor(preference: .followCaret, lookup: .unavailable, screens: screens)
        #expect(anchor == .aboveDock())
    }

    @Test func 跟随光标_超时时放屏幕底部() {
        let anchor = CaretPlacement.anchor(preference: .followCaret, lookup: .timedOut, screens: screens)
        #expect(anchor == .aboveDock())
    }

    @Test func 固定底部时不管光标() {
        let anchor = CaretPlacement.anchor(preference: .bottom, lookup: .found(caret), screens: screens)
        #expect(anchor == .aboveDock())
    }

    @Test func 退路是屏幕底部不是上方() {
        #expect(CaretPlacement.fallbackAnchor == .aboveDock())
        #expect(PanelPositionPreference.default == .followCaret)
        #expect(PanelPositionPreference.allCases == [.followCaret, .bottom])
    }

    @Test(arguments: [
        CGRect.zero, // 空选区时一些应用给的全零框
        CGRect(x: 400, y: 500, width: 2, height: 0), // 没有高度
        CGRect(x: 400, y: 500, width: 600, height: 400), // 整个输入框的框
        CGRect(x: -5000, y: -5000, width: 2, height: 18), // 不在任何屏幕上
        CGRect(x: CGFloat.nan, y: 500, width: 2, height: 18),
    ])
    func 不像光标的矩形当作拿不到(rect: CGRect) {
        #expect(!CaretPlacement.isUsable(rect, screens: screens))
        #expect(CaretPlacement.anchor(preference: .followCaret, lookup: .found(rect), screens: screens) == .aboveDock())
    }

    @Test func 零宽光标框可用() {
        let thin = CGRect(x: 400, y: 500, width: 0, height: 18)
        #expect(CaretPlacement.isUsable(thin, screens: screens))
    }

    @Test func 副屏上的光标可用() {
        let onSecond = CGRect(x: 2000, y: 900, width: 2, height: 20)
        #expect(CaretPlacement.anchor(preference: .followCaret, lookup: .found(onSecond), screens: screens)
            == .near(rect: onSecond))
    }

    @Test func 辅助功能坐标换成全局坐标() {
        // 辅助功能坐标原点在主屏左上角：离顶 100 点、高 18 的光标，在全局坐标里底边离底 982-118=864。
        let ax = CGRect(x: 400, y: 100, width: 2, height: 18)
        let global = CaretPlacement.globalRect(fromAccessibility: ax, primaryScreenHeight: 982)
        #expect(global == CGRect(x: 400, y: 864, width: 2, height: 18))
    }

    @Test func 贴着光标时浮窗在光标下方() {
        let visible = CGRect(x: 0, y: 80, width: 1512, height: 870)
        let anchor = CaretPlacement.anchor(preference: .followCaret, lookup: .found(caret), screens: screens)
        let frame = PanelGeometry.frame(size: CGSize(width: 240, height: 56), anchor: anchor, visible: visible)
        #expect(frame.maxY <= caret.minY)
        #expect(abs(frame.midX - caret.midX) <= 1)
    }

    @Test func 左上方副屏用同一主屏原点换算() {
        let upperLeft = CGRect(x: -1280, y: 982, width: 1280, height: 1024)
        let ax = CGRect(x: -500, y: -800, width: 0, height: 18)
        let rect = CaretPlacement.globalRect(fromAccessibility: ax, primaryScreenHeight: 982)
        #expect(rect == CGRect(x: -500, y: 1764, width: 0, height: 18))
        #expect(CaretPlacement.anchor(preference: .followCaret, lookup: .found(rect), screens: screens + [upperLeft])
            == .near(rect: rect))
        #expect(CaretPlacement.anchor(preference: .followCaret, lookup: .found(rect), screens: screens)
            == .aboveDock())
    }

    @Test func 可见区下边放不下时翻到光标上方() {
        let visible = CGRect(x: 0, y: 75, width: 1400, height: 870)
        let low = CGRect(x: 250, y: 105, width: 0, height: 18)
        let frame = PanelGeometry.frame(size: CGSize(width: 240, height: 56), anchor: .near(rect: low), visible: visible)
        #expect(frame.minY == low.maxY + 6)
        #expect(visible.contains(frame))
    }

    @Test func 位置设置能存取() throws {
        let data = try JSONEncoder().encode(PanelPositionPreference.bottom)
        #expect(try JSONDecoder().decode(PanelPositionPreference.self, from: data) == .bottom)
    }
}
