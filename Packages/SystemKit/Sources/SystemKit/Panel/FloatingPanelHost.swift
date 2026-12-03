import AppKit
import os
import SwiftUI

/// 不抢焦点的面板：不成为键盘焦点窗口、不成为主窗口，点击它也不会激活本应用。
final class NonActivatingPanel: NSPanel {
    /// 岛形态要盖住菜单栏区域，不能让系统把窗口挤到菜单栏下方。
    var allowsMenuBarOverlap = false

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        allowsMenuBarOverlap ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }
}

/// 浮窗位置的存取（只用于胶囊形态；岛形态位置由开孔决定）。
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

/// 宿主告诉内容当前的摆放方式和开孔尺寸，内容据此布局（例如岛形态把文字放在开孔下方）。
@MainActor
@Observable
public final class PanelHostContext {
    public internal(set) var mode: PanelPlacementMode = .capsule
    /// 岛形态下的开孔尺寸；胶囊形态为 nil。
    public internal(set) var notchSize: CGSize?
    init() {}
}

/// 浮窗宿主：承载 SwiftUI 内容的不抢焦点窗口，两种摆放方式。
///
/// - **岛**（`.island`）：贴在有摄像头开孔的屏幕顶部正中，覆盖开孔两侧和下方，层级高于菜单栏；
///   尺寸变化时以顶边中点为锚平滑展开、收回；不可拖动。
/// - **胶囊**（`.capsule`）：程序坞上方的悬浮面板；可拖动内容背景移动，松手后按屏幕记相对位置；
///   显示器变化后挪回屏幕内；尺寸变化时保持中心不动。
///
/// 尺寸跟随的做法：内容用 `onGeometryChange` 上报自己的理想尺寸，宿主在下一轮主循环再改窗口大小。
/// 不让 NSHostingView 的约束直接驱动窗口尺寸——那样会在 AppKit 布局过程中改窗口框，
/// 实测在 macOS 27.2 上触发 "_postWindowNeedsUpdateConstraints" 异常导致崩溃（D203）。
// TODO(实现方): 多显示器（插拔、主屏切换、不同缩放）和屏幕切换时的重新定位只做了纯逻辑单测，未实机验证；
//   全屏应用、菜单栏自动隐藏、台前调度、多桌面下两种形态的表现未实测；
//   岛形态与菜单栏上其他图标的避让（内容展开过宽时会盖住两侧菜单栏图标）；
//   窗口里不接收鼠标事件的区域控制（例如只让岛的实体部分可点，透明处穿透）；
//   显示/隐藏动画由界面线定。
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
    public let context = PanelHostContext()

    public var isVisible: Bool { panel.isVisible }
    public var frame: CGRect { panel.frame }
    public private(set) var mode: PanelPlacementMode = .capsule

    public init(store: PanelPlacementStore = UserDefaultsPanelPlacementStore()) {
        self.store = store
        hosting = NSHostingView(rootView: AnyView(EmptyView()))
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        panel = NonActivatingPanel(contentRect: CGRect(x: 0, y: 0, width: 240, height: 56),
                                   styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // 阴影交给内容自己画，避免透明圆角外出现方框阴影。
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none
        panel.contentView = hosting
        applyModeToWindow()

        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.userMoved() }
        })
        observers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition(animated: false) }
        })
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: - 开孔查询

    /// 有摄像头开孔的屏幕（通常是内建屏）及其开孔矩形；都没有时返回 nil。
    public static func notch() -> NotchInfo? {
        NSScreen.screens.lazy.compactMap(\.notchInfo).first
    }

    /// 某块屏幕的开孔；`screenID` 为 nil 时查鼠标所在的屏幕。
    public static func notch(onScreenWithID screenID: String?) -> NotchInfo? {
        let screen = screenID.flatMap { id in NSScreen.screens.first { $0.stableID == id } } ?? mouseScreen()
        return screen?.notchInfo
    }

    // MARK: - 内容与显示

    /// 替换浮窗内容。内容可以读 `context` 得知当前形态和开孔尺寸。
    public func setContent(_ view: some View) {
        hosting.rootView = AnyView(
            view
                .environment(context)
                .fixedSize()
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { [weak self] size in
                    // 上报发生在 SwiftUI 更新过程中，改窗口放到下一轮主循环。
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.contentSizeChanged(size) } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        )
    }

    /// 切换摆放方式。要求岛形态但找不到开孔时退回胶囊，返回实际采用的形态。
    @discardableResult
    public func setMode(_ requested: PanelPlacementMode) -> PanelPlacementMode {
        let resolved: PanelPlacementMode = requested == .island && Self.notch() == nil ? .capsule : requested
        guard resolved != mode else { return resolved }
        mode = resolved
        applyModeToWindow()
        reposition(animated: false)
        Log.panel.notice("浮窗形态：\(resolved.rawValue, privacy: .public)")
        return resolved
    }

    /// 显示（不激活本应用、不夺走前台应用的键盘焦点）。
    public func show() {
        if !panel.isVisible { reposition(animated: false) }
        panel.orderFrontRegardless()
        Log.panel.debug("浮窗显示于 \(NSStringFromRect(self.panel.frame), privacy: .public)")
    }

    public func hide() {
        panel.orderOut(nil)
    }

    /// 忘掉胶囊形态保存的位置，回到默认位置。
    public func resetPosition() {
        store.save(nil)
        reposition(animated: false)
    }

    // MARK: - 位置

    private func applyModeToWindow() {
        switch mode {
        case .island:
            // 高于菜单栏（mainMenu = 24）和状态栏图标，低于系统弹出菜单。
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
            panel.allowsMenuBarOverlap = true
            panel.isMovableByWindowBackground = false
            let n = Self.notch()
            context.notchSize = n?.rect.size
        case .capsule:
            panel.level = .statusBar
            panel.allowsMenuBarOverlap = false
            panel.isMovableByWindowBackground = true
            context.notchSize = nil
        }
        context.mode = mode
    }

    static func screenInfos() -> [ScreenInfo] {
        NSScreen.screens.map { ScreenInfo(id: $0.stableID, visibleFrame: $0.visibleFrame) }
    }

    static func mouseScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    /// 没有保存位置时，放在鼠标所在的屏幕。
    static func fallbackScreen() -> ScreenInfo? {
        mouseScreen().map { ScreenInfo(id: $0.stableID, visibleFrame: $0.visibleFrame) }
    }

    private func targetFrame() -> CGRect? {
        switch mode {
        case .island:
            guard let notch = Self.notch() else { return nil }
            context.notchSize = notch.rect.size
            return NotchGeometry.islandFrame(contentSize: contentSize, notch: notch)
        case .capsule:
            guard let fallback = Self.fallbackScreen() else { return nil }
            return PanelGeometry.frame(size: contentSize, placement: store.load(), screens: Self.screenInfos(), fallback: fallback)
        }
    }

    private func reposition(animated: Bool) {
        if mode == .island, Self.notch() == nil { // 有开孔的屏幕没了（例如合盖接外接屏）
            mode = .capsule
            applyModeToWindow()
        }
        guard let target = targetFrame() else { return }
        setFrame(target, animated: animated)
    }

    /// 内容尺寸变了：岛以顶边中点为锚平滑展开、收回；胶囊按保存的中心点重新摆放。
    private func contentSizeChanged(_ size: CGSize) {
        let size = CGSize(width: max(ceil(size.width), 1), height: max(ceil(size.height), 1))
        guard size != contentSize else { return }
        contentSize = size
        reposition(animated: mode == .island && panel.isVisible)
    }

    private func setFrame(_ rect: CGRect, animated: Bool) {
        isPositioning = true
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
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
        guard !isPositioning, mode == .capsule else { return }
        let screens = Self.screenInfos()
        // 拖到屏幕外的部分挪回来。
        if let p = PanelGeometry.placement(for: panel.frame, screens: screens),
           let s = screens.first(where: { $0.id == p.screenID })
        {
            let clamped = PanelGeometry.clamp(panel.frame, into: s.visibleFrame)
            if clamped != panel.frame.integral { setFrame(clamped, animated: false) }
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

    /// 这块屏幕的摄像头开孔；没有时为 nil。
    var notchInfo: NotchInfo? {
        NotchGeometry.notchRect(screenFrame: frame, safeAreaTop: safeAreaInsets.top,
                                leftAreaWidth: auxiliaryTopLeftArea?.width,
                                rightAreaWidth: auxiliaryTopRightArea?.width)
            .map { NotchInfo(screenID: stableID, rect: $0, screenFrame: frame) }
    }
}
