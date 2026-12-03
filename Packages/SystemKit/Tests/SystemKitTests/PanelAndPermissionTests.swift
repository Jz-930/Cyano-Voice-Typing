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

@Suite("浮窗锚点")
struct PanelAnchorTests {
    let visible = CGRect(x: 0, y: 80, width: 1512, height: 868) // 程序坞高 80、菜单栏 45
    let size = CGSize(width: 200, height: 60)

    @Test func 默认在程序坞上方居中() {
        let f = PanelGeometry.frame(size: size, anchor: .default, visible: visible)
        #expect(f == CGRect(x: 656, y: 128, width: 200, height: 60))
    }

    @Test func 菜单栏下方正中() {
        let f = PanelGeometry.frame(size: size, anchor: .belowMenuBar(gap: 8), visible: visible)
        #expect(abs(f.maxY - 940) < 0.5)
        #expect(f.midX == 756)
    }

    @Test func 贴着光标_优先下方() {
        let caret = CGRect(x: 300, y: 500, width: 2, height: 18)
        let f = PanelGeometry.frame(size: size, anchor: .near(rect: caret, gap: 6), visible: visible)
        #expect(f.maxY == 494)
        #expect(f.midX == 301)
    }

    @Test func 光标太靠下时放上方() {
        let caret = CGRect(x: 300, y: 100, width: 2, height: 18)
        let f = PanelGeometry.frame(size: size, anchor: .near(rect: caret, gap: 6), visible: visible)
        #expect(f.minY == 124)
    }

    @Test func 光标贴屏幕左边时挪回屏幕内() {
        let caret = CGRect(x: 2, y: 500, width: 2, height: 18)
        let f = PanelGeometry.frame(size: size, anchor: .near(rect: caret), visible: visible)
        #expect(f.minX == PanelGeometry.margin)
    }

    @Test func 锚点能存取() throws {
        let a = PanelAnchor.near(rect: CGRect(x: 1, y: 2, width: 3, height: 4), gap: 5)
        #expect(try JSONDecoder().decode(PanelAnchor.self, from: JSONEncoder().encode(a)) == a)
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
        let inserter = TextInserter(options: .init(), pasteboardName: pb.name, bundleID: "test", secureInput: { false })
        let r = await inserter.insert("长文本\n" + String(repeating: "测试 test 🎤 ", count: 500), method: .clipboardOnly)
        #expect(r == .copiedToClipboard(reason: .requested))
        #expect(pb.string(forType: .string)?.hasPrefix("长文本\n") == true)
        #expect(await inserter.insert("", method: .paste) == .empty)
    }

    @Test func 重叠手动退路恢复最初板且带临时标记() async {
        let pb = makePasteboard()
        defer { pb.releaseGlobally() }
        pb.setString("原文", forType: .string)
        let inserter = TextInserter(options: .init(), pasteboardName: pb.name, bundleID: "test", secureInput: { false })
        #expect(await inserter.insert("第一次", method: .clipboardOnly) == .copiedToClipboard(reason: .requested))
        #expect(await inserter.insert("第二次", method: .clipboardOnly) == .copiedToClipboard(reason: .requested))
        #expect(pb.string(forType: .string) == "第二次")
        #expect(pb.pasteboardItems?.first?.types.contains(PasteboardMarkers.transient) == true)
        await inserter.finish()
        #expect(pb.string(forType: .string) == "原文")
        #expect(await inserter.insert("退出后", method: .clipboardOnly) == .blocked(reason: .cancelled))
    }

    @Test func 用户新复制优先且可作为下一次恢复的原板() async {
        let pb = makePasteboard()
        defer { pb.releaseGlobally() }
        let inserter = TextInserter(options: .init(), pasteboardName: pb.name, bundleID: "test", secureInput: { false })
        _ = await inserter.insert("临时", method: .clipboardOnly)
        pb.clearContents()
        pb.setString("用户新复制", forType: .string)
        await inserter.restorePendingClipboard()
        #expect(pb.string(forType: .string) == "用户新复制")

        _ = await inserter.insert("临时", method: .clipboardOnly)
        pb.clearContents()
        pb.setString("又复制一次", forType: .string)
        _ = await inserter.insert("第二次临时", method: .clipboardOnly)
        await inserter.finish()
        #expect(pb.string(forType: .string) == "又复制一次")
    }

    @Test func 手动退路到期时恢复板() async throws {
        let pb = makePasteboard()
        defer { pb.releaseGlobally() }
        pb.setString("原文", forType: .string)
        var options = TextInserter.Options()
        options.manualPasteDuration = .milliseconds(25)
        options.restoreClipboard = false
        let inserter = TextInserter(options: options, pasteboardName: pb.name, bundleID: "test", secureInput: { false })
        #expect(options.restoreClipboard)
        #expect(await inserter.insert("临时", method: .clipboardOnly) == .copiedToClipboard(reason: .requested))
        let deadline = ContinuousClock.now + .seconds(1)
        while pb.string(forType: .string) != "原文", ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(pb.string(forType: .string) == "原文")
    }

    @Test(arguments: TextInserter.Method.allCases)
    func 安全输入下各种送达方式均不写板(method: TextInserter.Method) async {
        let pb = makePasteboard()
        defer { pb.releaseGlobally() }
        pb.setString("原文", forType: .string)
        let before = pb.changeCount
        let inserter = TextInserter(options: .init(), pasteboardName: pb.name, bundleID: "test", secureInput: { true })
        #expect(await inserter.insert("测试", method: method) == .blocked(reason: .secureInput))
        #expect(pb.changeCount == before)
        #expect(pb.string(forType: .string) == "原文")
    }

    @Test func 无法复制签发方的文件承诺时完整保留原板() async {
        let pb = makePasteboard()
        defer { pb.releaseGlobally() }
        let promise = NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-content-type")
        let original = NSPasteboardItem()
        original.setString("public.text", forType: promise)
        pb.writeObjects([original])
        let before = pb.changeCount
        let inserter = TextInserter(options: .init(), pasteboardName: pb.name, bundleID: "test", secureInput: { false })
        #expect(await inserter.insert("测试", method: .clipboardOnly) == .blocked(reason: .clipboardUnavailable))
        #expect(pb.changeCount == before)
        #expect(pb.string(forType: promise) == "public.text")
    }

}

@Suite("输入法组字与送达")
struct InputCompositionTests {
    @Test func 英文布局允许原生粘贴和显式直写() {
        let composition = InputComposition(sourceCanCompose: false, localMarkedText: nil)
        #expect(composition.allowsSelectionWrite)
        #expect(!composition.requiresManualPaste)
    }

    @Test func 拼音已选但控件确认空闲时允许粘贴() {
        let composition = InputComposition(sourceCanCompose: true, localMarkedText: false)
        #expect(composition.allowsSelectionWrite)
        #expect(!composition.requiresManualPaste)
    }

    @Test func 控件确认已有组字时改为手动粘贴() {
        let composition = InputComposition(sourceCanCompose: true, localMarkedText: true)
        #expect(!composition.allowsSelectionWrite)
        #expect(composition.requiresManualPaste)
    }

    @Test func 跨进程未知组字状态时允许原生粘贴() {
        let composition = InputComposition(sourceCanCompose: true, localMarkedText: nil)
        #expect(!composition.allowsSelectionWrite)
        #expect(!composition.requiresManualPaste)
    }
}
