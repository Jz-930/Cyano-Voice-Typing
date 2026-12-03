import AppKit
import Carbon.HIToolbox
import CoreGraphics
import SwiftUI
import SystemKit
import WebKit

/// 权限模式无窗口、无权限请求。窗口模式只访问本应用自建控件及独立剪贴板。
@main
@MainActor
final class SystemCapabilityProbe: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private var editor: NSTextView?
    private var web: WKWebView?
    private var panel: FloatingPanelHost?
    private var hotkeyService: HotkeyService?

    static func main() {
        let app = NSApplication.shared
        let delegate = SystemCapabilityProbe()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let permissions = Permissions.snapshot()
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let locked = (session?["CGSSessionScreenIsLocked"] as? Bool).map(String.init) ?? "未知"
        print("麦克风=\(permissions.microphone.rawValue) 辅助功能=\(permissions.accessibility.rawValue) 输入监控=\(permissions.inputMonitoring.rawValue) 发键预检=\(TextInserter.canPostKeystrokes()) 监听预检=\(CGPreflightListenEventAccess())")
        print("锁屏标记=\(locked) 显示器=\(NSScreen.screens.count) 安全输入=\(TextInserter.isSecureInputActive())")
        for kind in PermissionKind.allCases { print("\(kind.rawValue) 设置入口=\(kind.settingsURL.absoluteString)") }
        fflush(nil)
        if CommandLine.arguments.contains("--window") {
            openWindow()
        } else {
            Task { await runFixtures() }
        }
    }

    private func runFixtures() async {
        let text = "Cyano 测试🎤\n第二行"
        let hotkeys = HotkeyService()
        do {
            let result = try hotkeys.apply(.init(multiTap: .init(key: .rightCommand)))
            print("修饰键监听冒烟=\(result.modifierMonitoringActive)")
            hotkeys.suspend()
        } catch {
            print("修饰键监听冒烟=\(error)")
        }

        let board = NSPasteboard(name: .init("com.cyano.voicetyping.systemprobe.\(UUID())"))
        PasteboardMarkers.writeTransientText(text, to: board, sourceBundleID: Bundle.main.bundleIdentifier)
        let editor = NSTextView()
        let matched = editor.readSelection(from: board) && editor.string == text
        editor.string = ""
        let initiallyUnmarked = !editor.hasMarkedText()
        editor.setMarkedText("pinyin", selectedRange: NSRange(location: 6, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        print("独立 AppKit 控件 命名板回执=\(matched) 空闲=\(initiallyUnmarked) 合成 marked text=\(editor.hasMarkedText())")
        let inserter = TextInserter(pasteboardName: board.name)
        let secureAtAttempt = TextInserter.isSecureInputActive()
        if secureAtAttempt {
            let change = board.changeCount
            let outcome = await inserter.insert("仅供测试", method: .clipboardOnly)
            print("实际安全输入路径=\(outcome) 命名板未改=\(board.changeCount == change)")
        }
        await inserter.finish()
        board.releaseGlobally()
        let result = await CaretLocator.lookup(in: ProcessInfo.processInfo.processIdentifier)
        let anchor = CaretPlacement.anchor(preference: .followCaret, lookup: result, screens: NSScreen.screens.map(\.frame))
        print("本进程无窗光标=\(result) 锚点=\(anchor)")
        fflush(nil)
        NSApp.terminate(nil)
    }

    private func openWindow() {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 700, height: 440),
                              styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Cyano 系统验证"
        window.delegate = self
        window.isReleasedWhenClosed = false
        let editor = NSTextView()
        editor.string = ""
        editor.isRichText = false
        let scroll = NSScrollView(frame: CGRect(x: 20, y: 255, width: 660, height: 130))
        scroll.documentView = editor
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 20, y: 65, width: 660, height: 175), configuration: config)
        web.loadHTMLString("""
        <!doctype html><meta charset="utf-8"><title>合成控件</title>
        <label>单行 <input id="single" autocomplete="off"></label>
        <label>安全 <input id="secure" type="password" autocomplete="off"></label>
        <p><textarea id="multi" aria-label="多行"></textarea></p>
        <div id="editable" aria-label="可编辑区" contenteditable> </div>
        """, baseURL: nil)

        let localPaste = NSButton(title: "验证本窗粘贴", target: self, action: #selector(checkLocalPaste))
        localPaste.frame = CGRect(x: 10, y: 15, width: 120, height: 35)
        let caret = NSButton(title: "查本进程光标（3 秒）", target: self, action: #selector(checkCaret))
        caret.frame = CGRect(x: 140, y: 15, width: 170, height: 35)
        let hotkeys = NSButton(title: "验证快捷键（15 秒）", target: self, action: #selector(checkHotkeys))
        hotkeys.frame = CGRect(x: 330, y: 15, width: 175, height: 35)
        let report = NSButton(title: "查本窗回执", target: self, action: #selector(checkReceipts))
        report.frame = CGRect(x: 510, y: 15, width: 145, height: 35)
        [scroll, web, localPaste, caret, hotkeys, report].forEach { window.contentView?.addSubview($0) }
        self.window = window
        self.editor = editor
        self.web = web
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(editor)
        NSApp.activate()
    }

    /// 用命名板验证 AppKit 控件自己的粘贴读取路径，目标从未访问通用板。
    @objc private func checkLocalPaste() {
        guard let editor, window?.isKeyWindow == true else { return }
        let payload = "测试 Cyano 🎤\n第二行"
        let pb = NSPasteboard(name: .init("com.cyano.voicetyping.systemprobe.\(UUID())"))
        pb.setString("合成原板", forType: .string)
        let inserter = TextInserter(pasteboardName: pb.name)
        window?.makeFirstResponder(editor)
        let marked = editor.hasMarkedText()
        Task {
            let result = await inserter.insert(payload, method: .clipboardOnly)
            var matched = false
            if window?.isKeyWindow == true, !marked, !editor.hasMarkedText(),
               case .copiedToClipboard = result {
                editor.string = ""
                matched = editor.readSelection(from: pb) && editor.string == payload
            }
            await inserter.finish()
            let restored = pb.string(forType: .string) == "合成原板"
            print("AppKit 来源=\(InputSourceInfo.currentID() ?? "?") 组字=\(marked) 回执=\(matched) 恢复=\(restored) 结果=\(result)")
            pb.releaseGlobally()
            fflush(nil)
        }
    }

    @objc private func checkCaret() {
        Task {
            try? await Task.sleep(for: .seconds(3))
            guard window?.isKeyWindow == true else { return }
            let started = ContinuousClock.now
            let result = await CaretLocator.lookup(in: ProcessInfo.processInfo.processIdentifier)
            guard window?.isKeyWindow == true else { return }
            let screens = NSScreen.screens.map(\.frame)
            let anchor = CaretPlacement.anchor(preference: .followCaret, lookup: result, screens: screens)
            print("来源=\(InputSourceInfo.currentID() ?? "?") 光标=\(result) 锚点=\(anchor) 毫秒=\(Int((ContinuousClock.now - started) / .milliseconds(1))) 安全输入=\(TextInserter.isSecureInputActive())")
            let panel = FloatingPanelHost(store: ProbePlacementStore())
            panel.setContent(Text("浮窗验证").padding(10))
            panel.setAnchor(anchor)
            panel.ignoresMouseEvents = true
            self.panel = panel
            panel.show()
            fflush(nil)
            try? await Task.sleep(for: .seconds(3))
            panel.hide()
            if self.panel === panel { self.panel = nil }
        }
    }

    @objc private func checkHotkeys() {
        guard window?.isKeyWindow == true, hotkeyService == nil else { return }
        let service = HotkeyService()
        service.onAction = { [weak self] action in
            guard self?.window?.isKeyWindow == true else { return }
            print("本窗快捷键动作=\(action)")
            fflush(nil)
        }
        service.onEscape = {
            print("本窗收到已接管的 Esc")
            fflush(nil)
        }
        let config = HotkeyConfiguration(multiTap: .init(key: .rightCommand),
                                         hold: .init(key: .rightCommand))
        do {
            let monitoring = try service.apply(config)
            let captured = service.setEscapeCapture(true)
            print("修饰键监听=\(monitoring.modifierMonitoringActive) Esc 接管=\(captured)")
            fflush(nil)
            hotkeyService = service
        } catch {
            print("修饰键监听未建立：\(error)")
            fflush(nil)
            return
        }
        Task {
            try? await Task.sleep(for: .seconds(15))
            if hotkeyService === service { stopHotkeys() }
        }
    }

    @objc private func checkReceipts() {
        // 仅查询这个测试页面自身的控件，回执只输出是否包含合成标记。
        guard window?.isKeyWindow == true else { return }
        let needle = "Cyano"
        print("AppKit 回执=\(editor?.string.contains(needle) == true)")
        web?.evaluateJavaScript("""
        ["single", "multi", "editable"].map(id => {
          const field = document.getElementById(id);
          return id + "=" + (field.value ?? field.textContent).includes("Cyano");
        }).join(" ")
        """) { result, _ in
            print("WebKit 回执=\(result as? String ?? "未知")")
            fflush(nil)
        }
    }

    func windowDidResignKey(_ notification: Notification) { stopHotkeys() }
    func windowWillClose(_ notification: Notification) {
        stopHotkeys()
        panel?.hide()
        NSApp.terminate(nil)
    }

    private func stopHotkeys() {
        hotkeyService?.suspend()
        hotkeyService = nil
    }
}

private final class ProbePlacementStore: PanelPlacementStore {
    func load() -> PanelPlacement? { nil }
    func save(_ placement: PanelPlacement?) {}
}
