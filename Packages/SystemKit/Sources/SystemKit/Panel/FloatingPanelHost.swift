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
/// - 位置由锚点决定（`PanelAnchor`：程序坞上方、菜单栏下方正中、贴着某个矩形），默认程序坞上方；
///   内容自己算好窗口框时（固定大小的画布，如 VoiceUI 的浮窗）改用 `setExplicitFrame`，宿主照摆，不再按锚点和拖动位置；
/// - 可以拖动内容背景移动，松手后记住位置（按屏幕记相对位置），拖过之后优先用记住的位置，`resetPosition()` 回到锚点；
/// - 显示器插拔、分辨率变化后自动挪回屏幕内；
/// - 内容尺寸变化时窗口平滑变化，锚定的那条边保持不动。
///
/// 尺寸跟随的做法：内容用 `onGeometryChange` 上报自己的理想尺寸，宿主在下一轮主循环再改窗口大小。
/// 不让 NSHostingView 的约束直接驱动窗口尺寸——那样会在 AppKit 布局过程中改窗口框，
/// 实测在 macOS 27.2 上触发 "_postWindowNeedsUpdateConstraints" 异常导致崩溃。
// 跟随文字光标：`CaretLocator` 取光标框，`CaretPlacement` 选锚点；App 在开始新会话时布局。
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
    public private(set) var anchor: PanelAnchor = .default
    /// 调用方直接指定的窗口框；有值时优先于锚点和拖动记住的位置。
    public private(set) var explicitFrame: CGRect?

    /// 显示参数变化后，由调用方按新屏幕重算显式窗口框和内容的对齐方式。
    public var onScreenParametersChanged: (() -> Void)?

    public var isVisible: Bool { panel.isVisible }
    public var frame: CGRect { panel.frame }
    /// 窗口编号（给截图和调试用）。
    public var windowNumber: Int { panel.windowNumber }

    /// 窗口是否对鼠标透明。内容里没有可点的东西时设为 true，免得透明的部分挡住下面的应用。
    public var ignoresMouseEvents: Bool {
        get { panel.ignoresMouseEvents }
        set { panel.ignoresMouseEvents = newValue }
    }

    /// 能不能拖动内容背景移动窗口。默认可以；按指定窗口框摆放时不可以。
    public var isDraggable: Bool {
        get { panel.isMovableByWindowBackground }
        set { panel.isMovableByWindowBackground = newValue }
    }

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
            MainActor.assumeIsolated { self?.screenParametersChanged() }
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

    /// 指定锚点。`forgetDraggedPosition` 为 true 时同时忘掉用户拖出来的位置，让新锚点立即生效。
    public func setAnchor(_ anchor: PanelAnchor, forgetDraggedPosition: Bool = true) {
        self.anchor = anchor
        if forgetDraggedPosition { store.save(nil) }
        reposition(animated: panel.isVisible)
    }

    /// 忘掉用户拖出来的位置，回到锚点。
    public func resetPosition() {
        store.save(nil)
        reposition()
    }

    /// 直接指定窗口框（全局坐标，原点在主屏左下角）。给定后宿主照这个框摆：不按锚点、不按内容尺寸、
    /// 不用拖动记住的位置，也不往屏幕里挪（内容四周的透明留白可以伸出可见区域），同时关掉拖动。
    /// 传 nil 回到锚点方式并恢复拖动。窗口可见时立即挪过去（不做动画）；不可见时只记下，到 `show()` 时再摆——
    /// 改窗口框会同步触发内容布局，调用方可能正处在 SwiftUI 的更新过程中（实测在那时改会触发 AttributeGraph 断言崩溃）。
    public func setExplicitFrame(_ frame: CGRect?) {
        explicitFrame = frame
        isDraggable = frame == nil
        if panel.isVisible { reposition() }
    }

    /// 某个矩形（如文字光标框）所在屏幕的可见区域；`rect` 为 nil 或不在任何屏幕上时用鼠标所在的屏幕。
    public static func visibleFrame(containing rect: CGRect?) -> CGRect? {
        if let rect {
            // 零宽的光标框与任何矩形都不相交，用 1 点宽的框来找屏幕。
            if let screen = screen(containing: rect) { return screen.visibleFrame }
        }
        return fallbackScreen()?.visibleFrame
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

    private static func screen(containing rect: CGRect) -> NSScreen? {
        let probe = CGRect(x: rect.minX, y: rect.minY, width: max(rect.width, 1), height: max(rect.height, 1))
        return NSScreen.screens.first { $0.frame.intersects(probe) }
    }

    private func screenParametersChanged() {
        if let onScreenParametersChanged {
            onScreenParametersChanged()
        } else if let explicitFrame, let visible = Self.fallbackScreen()?.visibleFrame {
            setExplicitFrame(PanelGeometry.frame(size: explicitFrame.size, anchor: .aboveDock(), visible: visible))
        }
        if explicitFrame == nil { reposition() }
    }

    private func reposition(animated: Bool = false) {
        guard let target = targetFrame() else { return }
        setFrame(target, animated: animated)
    }

    private func targetFrame() -> CGRect? {
        if let explicitFrame { return explicitFrame }
        let size = currentContentSize()
        let screens = Self.screenInfos()
        // 用户拖过：用记住的位置。
        if let saved = store.load(), screens.contains(where: { $0.id == saved.screenID }), let fallback = Self.fallbackScreen() {
            return PanelGeometry.frame(size: size, placement: saved, screens: screens, fallback: fallback)
        }
        let visible: CGRect?
        if case let .near(rect, _) = anchor {
            visible = Self.screen(containing: rect)?.visibleFrame
            if let visible { return PanelGeometry.frame(size: size, anchor: anchor, visible: visible) }
            return Self.fallbackScreen().map { PanelGeometry.frame(size: size, anchor: .aboveDock(), visible: $0.visibleFrame) }
        }
        visible = Self.fallbackScreen()?.visibleFrame
        return visible.map { PanelGeometry.frame(size: size, anchor: anchor, visible: $0) }
    }

    /// 内容尺寸变了以后重新摆放：按锚点时锚定的那条边不动；按拖出来的位置时中心不动。可见时平滑过渡。
    private func contentSizeChanged(_ size: CGSize) {
        let size = CGSize(width: max(ceil(size.width), 1), height: max(ceil(size.height), 1))
        guard size != contentSize else { return }
        contentSize = size
        reposition(animated: panel.isVisible)
    }

    private func currentContentSize() -> CGSize { contentSize }

    private func setFrame(_ rect: CGRect, animated: Bool = false) {
        guard rect != panel.frame else { return }
        isPositioning = true
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(rect, display: true)
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated { self?.isPositioning = false }
            }
        } else {
            panel.setFrame(rect, display: true)
            isPositioning = false
        }
    }

    private func userMoved() {
        guard !isPositioning, explicitFrame == nil else { return }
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
