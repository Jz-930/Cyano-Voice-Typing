import AppKit
import SwiftUI
import VoiceUI

/// 演示用的"真浮窗"：把 `HUDView` 放进一个无边框、透明、不抢焦点的面板，浮在其他窗口之上。
/// 用来在真机上看玻璃在别的窗口内容上的样子。正式的窗口机制在系统线的 `FloatingPanelHost`，这里只是最小的替身，
/// 做法和它一致：窗口大小固定为 `HUDMetrics.canvasSize`，位置用 `HUDLayout.windowFrame` 算，
/// 没有按钮时窗口对鼠标透明（`HUDPresentation.acceptsMouse`）。
@MainActor
final class DesktopPanel {
    static let shared = DesktopPanel()
    private var panel: NSPanel?

    func show(model: HUDModel, frame: CGRect, demo: DemoModel) {
        let panel = panel ?? makePanel()
        self.panel = panel
        let root = HUDView(model: model)
            .environment(\.voiceUIReduceMotionOverride, demo.reduceMotion ? true : nil)
            .environment(\.voiceUIReduceTransparencyOverride, demo.reduceTransparency ? true : nil)
            .preferredColorScheme(demo.colorScheme)
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.appearance = demo.colorScheme.map { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua) } ?? nil
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        syncMouse(model)
    }

    func move(to frame: CGRect) { panel?.setFrame(frame, display: true) }

    /// 只有带按钮的失败卡片要接鼠标；其余时候不挡下面的窗口。
    func syncMouse(_ model: HUDModel) {
        panel?.ignoresMouseEvents = !HUDPresentation(model.state).acceptsMouse
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: HUDMetrics.canvasSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        return panel
    }
}

/// 报告所在视图在屏幕上的矩形（AppKit 全局坐标），窗口移动时也会报。
struct ScreenRectReader: NSViewRepresentable {
    let onChange: (CGRect, NSWindow) -> Void

    func makeNSView(context _: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ReaderView, context _: Context) {
        view.onChange = onChange
        view.report()
    }

    final class ReaderView: NSView {
        var onChange: ((CGRect, NSWindow) -> Void)?
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            guard let window else { return }
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.report() }
            }
            report()
        }

        override func layout() {
            super.layout()
            report()
        }

        func report() {
            guard let window else { return }
            let rect = window.convertToScreen(convert(bounds, to: nil))
            DispatchQueue.main.async { [onChange] in onChange?(rect, window) }
        }
    }
}
