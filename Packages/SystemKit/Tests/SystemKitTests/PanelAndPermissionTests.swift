import AppKit
@testable import SystemKit
import Testing

@Suite("浮窗位置")
struct PanelGeometryTests {
    let main = ScreenInfo(id: "A", visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 944))
    let side = ScreenInfo(id: "B", visibleFrame: CGRect(x: 1512, y: -200, width: 2560, height: 1415))
    let size = CGSize(width: 240, height: 56)

    @Test func 没有保存位置时放在默认位置() {
        let f = PanelGeometry.frame(size: size, placement: nil, screens: [main, side], fallback: main)
        #expect(f.midX == 756)
        #expect(abs(f.midY - 944 * 0.12) <= 1)
    }

    @Test func 保存的位置能还原() {
        let f0 = CGRect(x: 2000, y: 600, width: 240, height: 56)
        let p = PanelGeometry.placement(for: f0, screens: [main, side])!
        #expect(p.screenID == "B")
        let f1 = PanelGeometry.frame(size: size, placement: p, screens: [main, side], fallback: main)
        #expect(f1 == f0)
    }

    @Test func 保存的屏幕被拔掉后回到备用屏幕() {
        let p = PanelPlacement(screenID: "B", relativeCenterX: 0.9, relativeCenterY: 0.9)
        let f = PanelGeometry.frame(size: size, placement: p, screens: [main], fallback: main)
        #expect(main.visibleFrame.contains(f))
        #expect(f.midX == 756)
    }

    @Test func 拖出屏幕外会被挪回() {
        let out = CGRect(x: -100, y: 900, width: 240, height: 56)
        let c = PanelGeometry.clamp(out, into: main.visibleFrame)
        #expect(main.visibleFrame.contains(c))
        #expect(c.minX == PanelGeometry.margin)
        #expect(c.maxY == 944 - PanelGeometry.margin)
    }

    @Test func 分辨率变小后仍在屏幕内() {
        let p = PanelPlacement(screenID: "A", relativeCenterX: 1, relativeCenterY: 1)
        let small = ScreenInfo(id: "A", visibleFrame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let f = PanelGeometry.frame(size: size, placement: p, screens: [small], fallback: small)
        #expect(small.visibleFrame.contains(f))
    }

    @Test func 跨屏时归到重叠多的那块() {
        let f = CGRect(x: 1450, y: 300, width: 240, height: 56) // 大部分在 B 上
        #expect(PanelGeometry.placement(for: f, screens: [main, side])?.screenID == "B")
    }

    @Test func 完全不在任何屏幕上时归到最近的() {
        let f = CGRect(x: 5000, y: 300, width: 240, height: 56)
        #expect(PanelGeometry.placement(for: f, screens: [main, side])?.screenID == "B")
    }
}

@Suite("缺权限时的降级")
struct CapabilityPlanTests {
    let all = PermissionSnapshot(microphone: .granted, accessibility: .granted, inputMonitoring: .granted)

    @Test func 全部授权() {
        let p = CapabilityPlan.evaluate(all, hotkeys: .default)
        #expect(p.canRecord && p.insertionMode == .paste && !p.hotkeysDegraded && p.missing.isEmpty)
        #expect(p.effectiveHotkeys == .default)
    }

    @Test func 缺辅助功能只写剪贴板() {
        var s = all
        s.accessibility = .denied
        let p = CapabilityPlan.evaluate(s, hotkeys: .default)
        #expect(p.insertionMode == .clipboardOnly)
        #expect(p.missing == [.accessibility])
    }

    @Test func 缺输入监控时去掉连按长按_保留组合键() {
        var s = all
        s.inputMonitoring = .notDetermined
        let p = CapabilityPlan.evaluate(s, hotkeys: .default)
        #expect(p.hotkeysDegraded)
        #expect(p.effectiveHotkeys == HotkeyConfiguration(combo: .optionSpace))
        #expect(p.missing == [.inputMonitoring])
    }

    @Test func 缺输入监控且没有组合键时临时启用默认组合键() {
        var s = all
        s.inputMonitoring = .denied
        let p = CapabilityPlan.evaluate(s, hotkeys: HotkeyConfiguration(hold: HoldTrigger(key: .function)))
        #expect(p.effectiveHotkeys == HotkeyConfiguration(combo: .optionSpace))
    }

    @Test func 只有组合键时不需要输入监控() {
        var s = all
        s.inputMonitoring = .denied
        let p = CapabilityPlan.evaluate(s, hotkeys: HotkeyConfiguration(combo: .optionSpace))
        #expect(!p.hotkeysDegraded && p.missing.isEmpty)
    }

    @Test func 缺麦克风不能录音() {
        var s = all
        s.microphone = .notDetermined
        let p = CapabilityPlan.evaluate(s, hotkeys: HotkeyConfiguration(combo: .optionSpace))
        #expect(!p.canRecord)
        #expect(p.missing == [.microphone])
    }
}

@Suite("剪贴板快照")
struct PasteboardTests {
    /// 用独立命名的剪贴板，不碰用户的通用剪贴板。
    func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("com.cyano.voicetyping.tests.\(UUID().uuidString)"))
    }

    @Test func 多条目多类型能原样恢复() {
        let pb = makePasteboard()
        defer { pb.releaseGlobally() }
        let a = NSPasteboardItem()
        a.setString("第一条", forType: .string)
        a.setString("<b>第一条</b>", forType: .html)
        let b = NSPasteboardItem()
        b.setData(Data([1, 2, 3]), forType: NSPasteboard.PasteboardType("com.example.binary"))
        pb.clearContents()
        pb.writeObjects([a, b])

        let snap = PasteboardSnapshot.capture(from: pb)
        PasteboardMarkers.writeTransientText("临时", to: pb, sourceBundleID: "x")
        #expect(pb.string(forType: .string) == "临时")
        snap.restore(to: pb)
        #expect(PasteboardSnapshot.capture(from: pb) == snap)
        #expect(pb.pasteboardItems?.count == 2)
        #expect(pb.string(forType: .string) == "第一条")
    }

    @Test func 临时文字带标记() {
        let pb = makePasteboard()
        defer { pb.releaseGlobally() }
        let before = pb.changeCount
        let after = PasteboardMarkers.writeTransientText("Hello 你好 👋\n第二行", to: pb, sourceBundleID: "com.cyano.voicetyping.dev")
        #expect(after != before)
        let types = pb.pasteboardItems?.first?.types ?? []
        #expect(types.contains(PasteboardMarkers.transient))
        #expect(types.contains(PasteboardMarkers.autoGenerated))
        #expect(pb.string(forType: PasteboardMarkers.source) == "com.cyano.voicetyping.dev")
        #expect(pb.string(forType: .string) == "Hello 你好 👋\n第二行")
    }

    @Test func 空剪贴板恢复后仍为空() {
        let pb = makePasteboard()
        defer { pb.releaseGlobally() }
        pb.clearContents()
        let snap = PasteboardSnapshot.capture(from: pb)
        PasteboardMarkers.writeTransientText("x", to: pb, sourceBundleID: nil)
        snap.restore(to: pb)
        #expect(pb.pasteboardItems?.isEmpty ?? true)
    }

    @Test func 只写剪贴板模式不碰按键() async {
        let pb = makePasteboard()
        defer { pb.releaseGlobally() }
        let inserter = TextInserter(pasteboardName: pb.name, bundleID: "test")
        let r = await inserter.insert("长文本\n" + String(repeating: "测试 test 🎤 ", count: 500), method: .clipboardOnly)
        #expect(r == .copiedToClipboard(reason: .requested))
        #expect(pb.string(forType: .string)?.hasPrefix("长文本\n") == true)
        #expect(await inserter.insert("", method: .paste) == .empty)
    }
}

@Suite("摄像头开孔")
struct NotchGeometryTests {
    // 本机实测：屏幕 1512×993，顶部安全区 40，两侧辅助区域各宽 726.5。
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 993)

    @Test func 算出开孔矩形() {
        let r = NotchGeometry.notchRect(screenFrame: screen, safeAreaTop: 40, leftAreaWidth: 726.5, rightAreaWidth: 726.5)
        #expect(r == CGRect(x: 726.5, y: 953, width: 59, height: 40))
    }

    @Test func 没有开孔() {
        #expect(NotchGeometry.notchRect(screenFrame: screen, safeAreaTop: 0, leftAreaWidth: nil, rightAreaWidth: nil) == nil)
        #expect(NotchGeometry.notchRect(screenFrame: screen, safeAreaTop: 40, leftAreaWidth: nil, rightAreaWidth: 700) == nil)
    }

    @Test func 外接屏在左侧时坐标随屏幕偏移() {
        let s = CGRect(x: 2560, y: 0, width: 1512, height: 993)
        let r = NotchGeometry.notchRect(screenFrame: s, safeAreaTop: 40, leftAreaWidth: 726.5, rightAreaWidth: 726.5)
        #expect(r?.minX == 2560 + 726.5)
    }

    @Test func 岛贴顶居中且不窄于开孔() {
        let notch = NotchInfo(screenID: "A", rect: CGRect(x: 726.5, y: 953, width: 59, height: 40), screenFrame: screen)
        let small = NotchGeometry.islandFrame(contentSize: CGSize(width: 20, height: 10), notch: notch)
        #expect(small.maxY == 993)
        #expect(small.width >= 59 && small.height >= 40)
        let wide = NotchGeometry.islandFrame(contentSize: CGSize(width: 360, height: 80), notch: notch)
        #expect(wide == CGRect(x: 576, y: 913, width: 360, height: 80))
        #expect(wide.midX == notch.rect.midX)
    }

    @Test func 岛过宽时挪回屏幕内() {
        let notch = NotchInfo(screenID: "A", rect: CGRect(x: 726.5, y: 953, width: 59, height: 40), screenFrame: screen)
        let f = NotchGeometry.islandFrame(contentSize: CGSize(width: 2000, height: 80), notch: notch)
        #expect(f.minX == 0)
    }
}
