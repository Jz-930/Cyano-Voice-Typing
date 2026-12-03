import AppKit
import os
import SwiftUI

/// 不抢焦点的面板：不成为键盘焦点窗口、不成为主窗口，点击它也不会激活本应用。
final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 浮窗位置的存取。
public protocol PanelPlacementStore: AnyObject {
    func load() -> PanelPlacement?
    func save(_ placement: PanelPlacement?)
}

public final class UserDefaultsPanelPlacementStore: PanelPlacementStore {
    private let defaults: UserDefaults
    private let key: String
    public init(defaults: UserDefaults = .standard, key: String = "panel.placement") {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> PanelPlacement? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(PanelPlacement.self, from: $0) }
    }

    public func save(_ placement: PanelPlacement?) {
        if let placement, let data = try? JSONEncoder().encode(placement) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}

/// 浮窗宿主：承载 SwiftUI 内容的不抢焦点面板。
///
/// - 在所有桌面、全屏应用之上可见；
/// - 可以拖动内容背景移动，松手后记住位置（按屏幕记相对位置）；
/// - 显示器插拔、分辨率变化后自动挪回屏幕内；
/// - 内容尺寸变化时保持中心不动。
///
/// 尺寸跟随的做法：内容用 `onGeometryChange` 上报自己的理想尺寸，宿主在下一轮主循环再改窗口大小。
/// 不让 NSHostingView 的约束直接驱动窗口尺寸——那样会在 AppKit 布局过程中改窗口框，
/// 实测在 macOS 27.2 上触发 "_postWindowNeedsUpdateConstraints" 异常导致崩溃。
// TODO(实现方): 多显示器（插拔、主屏切换、不同缩放）下的定位和记住位置只做了纯逻辑单测，未实机验证；
//   全屏应用、台前调度、多桌面下的可见性未实测；显示/隐藏动画由界面线定。
@MainActor
public final class FloatingPanelHost {
    private let panel: NonActivatingPanel
    private let hosting: NSHostingView<AnyView>
    /// 内容最近一次上报的尺寸。
    private var contentSize = CGSize(width: 240, height: 56)
    private let store: PanelPlacementStore
    private var observers: [NSObjectProtocol] = []
    /// 程序自己挪窗口时不当作用户拖动来保存。
    private var isPositioning = false

    public var isVisible: Bool { panel.isVisible }
    public var frame: CGRect { panel.frame }

    public init(store: PanelPlacementStore = UserDefaultsPanelPlacementStore()) {
        self.store = store
        hosting = NSHostingView(rootView: AnyView(EmptyView()))
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        panel = NonActivatingPanel(contentRect: CGRect(x: 0, y: 0, width: 240, height: 56),
                                   styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // 阴影交给内容自己画，避免透明圆角外出现方框阴影。
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none
        panel.contentView = hosting

        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.userMoved() }
        })
        observers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        })
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// 替换浮窗内容。
    public func setContent(_ view: some View) {
        hosting.rootView = AnyView(
            view
                .fixedSize()
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { [weak self] size in
                    // 上报发生在 SwiftUI 更新过程中，改窗口放到下一轮主循环。
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.contentSizeChanged(size) } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        )
    }

    /// 显示（不激活本应用、不夺走前台应用的键盘焦点）。
    public func show() {
        if !panel.isVisible { reposition() }
        panel.orderFrontRegardless()
        Log.panel.debug("浮窗显示于 \(NSStringFromRect(self.panel.frame), privacy: .public)")
    }

    public func hide() {
        panel.orderOut(nil)
    }

    /// 忘掉保存的位置，回到默认位置。
    public func resetPosition() {
        store.save(nil)
        reposition()
    }

    // MARK: - 位置

    static func screenInfos() -> [ScreenInfo] {
        NSScreen.screens.map { ScreenInfo(id: $0.stableID, visibleFrame: $0.visibleFrame) }
    }

    /// 没有保存位置时，放在鼠标所在的屏幕。
    static func fallbackScreen() -> ScreenInfo? {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
        return screen.map { ScreenInfo(id: $0.stableID, visibleFrame: $0.visibleFrame) }
    }

    private func reposition() {
        guard let fallback = Self.fallbackScreen() else { return }
        let size = currentContentSize()
        let target = PanelGeometry.frame(size: size, placement: store.load(), screens: Self.screenInfos(), fallback: fallback)
        setFrame(target)
    }

    /// 内容尺寸变了以后，按保存的位置重新摆放（保存的是中心点，所以中心不动），并保证在屏幕内。
    private func contentSizeChanged(_ size: CGSize) {
        let size = CGSize(width: max(ceil(size.width), 1), height: max(ceil(size.height), 1))
        guard size != contentSize else { return }
        contentSize = size
        reposition()
    }

    private func currentContentSize() -> CGSize { contentSize }

    private func setFrame(_ rect: CGRect) {
        isPositioning = true
        panel.setFrame(rect, display: true)
        isPositioning = false
    }

    private func userMoved() {
        guard !isPositioning else { return }
        let screens = Self.screenInfos()
        // 拖到屏幕外的部分挪回来。
        if let p = PanelGeometry.placement(for: panel.frame, screens: screens),
           let s = screens.first(where: { $0.id == p.screenID })
        {
            let clamped = PanelGeometry.clamp(panel.frame, into: s.visibleFrame)
            if clamped != panel.frame.integral { setFrame(clamped) }
        }
        store.save(PanelGeometry.placement(for: panel.frame, screens: screens))
    }
}

extension NSScreen {
    /// 稳定的屏幕标识：显示器 UUID（重启、重插后不变）；拿不到时退回显示器编号。
    var stableID: String {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return localizedName
        }
        let displayID = CGDirectDisplayID(number.uint32Value)
        if let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() {
            return CFUUIDCreateString(nil, uuid) as String
        }
        return "display-\(displayID)"
    }
}
