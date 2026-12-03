import AppKit
import SwiftUI

/// 标志图标的唯一入口。界面里凡是要显示标志的地方都从这里取，不直接写资源名。
///
/// 图标文件集中在 `Resources/Brand.xcassets`，是从主目录 `Design/logo/` 复制来的：
///
/// | 固定的名字 | 来源 | 用在哪里 |
/// | --- | --- | --- |
/// | `MenuBarIcon` | `03-menubar/MenuBarIcon.imageset/` | 菜单栏图标（模板图像） |
/// | `AppIconArt` | `02-app-icon/AppIcon-light.svg`、`AppIcon-dark.svg` | 首次引导、设置"关于"页里的应用图标 |
///
/// 以后换图标：把新文件按同样的名字放进对应的 `.imageset` 里替换掉即可，不用改代码。
/// 资源里没有这些文件时（整个 `Brand.xcassets` 不在也行），包照样能构建，界面改用系统符号作后备。
///
/// 应用本身的图标（程序坞、访达里看到的那个）在应用外壳的资源里，归系统线，不在这里。
public enum BrandAssets {
    public static let menuBarIconName = "MenuBarIcon"
    public static let appIconName = "AppIconArt"

    /// 后备用的系统符号。
    static let fallbackMenuBarSymbol = "microphone"
    static let fallbackAppIconSymbol = "microphone.fill"

    /// 资源里有没有菜单栏图标 / 应用图标。
    public static let hasMenuBarIcon = Bundle.module.image(forResource: menuBarIconName) != nil
    public static let hasAppIcon = Bundle.module.image(forResource: appIconName) != nil

    /// 菜单栏图标，边长 `side` 点的模板图像。资源里没有时用麦克风系统符号画一张同样大小的。
    @MainActor
    public static func menuBarIcon(side: CGFloat) -> NSImage {
        if let image = Bundle.module.image(forResource: menuBarIconName)?.copy() as? NSImage {
            image.size = NSSize(width: side, height: side)
            image.isTemplate = true
            return image
        }
        return fallbackMenuBarIcon(side: side)
    }

    /// 后备的菜单栏图标：系统的麦克风符号，等比放进 `side` 见方里。
    @MainActor
    static func fallbackMenuBarIcon(side: CGFloat) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: side * 0.78, weight: .medium)
        let symbol = NSImage(systemSymbolName: fallbackMenuBarSymbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            guard let symbol else { return true }
            let scale = min(rect.width / symbol.size.width, rect.height / symbol.size.height, 1)
            let size = NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
            symbol.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// 界面里显示的应用图标：标志的满版方形图加系统图标的圆角。资源里没有时画一块中性的底加麦克风符号。
public struct AppIconArt: View {
    private let size: CGFloat
    private let forceFallback: Bool

    /// - Parameter forceFallback: 只给预览用，强制显示后备样子。
    public init(size: CGFloat = 64, forceFallback: Bool = false) {
        self.size = size
        self.forceFallback = forceFallback
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous)
        Group {
            if BrandAssets.hasAppIcon, !forceFallback {
                Image(BrandAssets.appIconName, bundle: .module)
                    .resizable()
                    .interpolation(.high)
            } else {
                ZStack {
                    LinearGradient(colors: [Palette.card, Palette.page], startPoint: .top, endPoint: .bottom)
                    Image(systemName: BrandAssets.fallbackAppIconSymbol)
                        .font(.system(size: size * 0.44, weight: .regular))
                        .foregroundStyle(Palette.ink2)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.black.opacity(0.08), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
        .accessibilityHidden(true)
    }
}

#Preview("图标 · 有资源与后备") {
    HStack(spacing: 24) {
        AppIconArt(size: 72)
        AppIconArt(size: 72, forceFallback: true)
        Image(nsImage: BrandAssets.menuBarIcon(side: 18))
        Image(nsImage: BrandAssets.fallbackMenuBarIcon(side: 18))
    }
    .padding(24)
}
