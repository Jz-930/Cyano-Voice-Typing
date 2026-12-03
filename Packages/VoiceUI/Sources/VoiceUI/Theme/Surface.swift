import SwiftUI

// MARK: - 系统辅助功能设置（可在预览和演示里强制覆盖）

extension EnvironmentValues {
    /// 强制"减弱动态效果"的开关；nil 表示跟随系统。系统的环境值是只读的，预览和演示靠这个来切。
    @Entry public var voiceUIReduceMotionOverride: Bool? = nil
    /// 强制"降低透明度"的开关；nil 表示跟随系统。
    @Entry public var voiceUIReduceTransparencyOverride: Bool? = nil
    /// 动效速度倍数。演示里放慢看衔接用；正式使用保持 1。
    @Entry public var voiceUIMotionScale: Double = 1
}

/// 是否减弱动态效果：系统设置，或被环境值覆盖。
@MainActor @propertyWrapper
struct ReducedMotion: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var system
    @Environment(\.voiceUIReduceMotionOverride) private var override
    var wrappedValue: Bool { override ?? system }
}

/// 是否降低透明度：系统设置，或被环境值覆盖。
@MainActor @propertyWrapper
struct ReducedTransparency: DynamicProperty {
    @Environment(\.accessibilityReduceTransparency) private var system
    @Environment(\.voiceUIReduceTransparencyOverride) private var override
    var wrappedValue: Bool { override ?? system }
}

// MARK: - 玻璃表面

/// 浮窗用的表面：平时是系统的液态玻璃；"降低透明度"打开时换成实底加细描边和阴影。
struct GlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    /// 同一个玻璃容器里互相变形用的标识；不需要变形时为 nil。
    var morph: (id: String, namespace: Namespace.ID)?
    @ReducedTransparency private var reduceTransparency
    @ReducedMotion private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Palette.card, in: shape)
                .overlay(shape.strokeBorder(Palette.surfaceEdge, lineWidth: contrast == .increased ? 1.5 : 0.5))
                .shadow(color: .black.opacity(0.16), radius: 9, y: 4)
        } else {
            glass(content)
                .overlay {
                    if contrast == .increased { shape.strokeBorder(Palette.ink.opacity(0.5), lineWidth: 1) }
                }
        }
    }
}

extension GlassSurface {
    /// 内容要放在玻璃"里面"（`glassEffect` 修饰内容本身）。实测（macOS 27.2）：
    /// - 把玻璃做成内容背后的一层再放进 `GlassEffectContainer`，玻璃会盖住内容；
    /// - 给玻璃视图的移除过渡单独挂动画（`AnyTransition.animation`），玻璃外形不跟着缩，只会原地淡掉；
    ///   所以卡片的长出和缩回都只用外层 `withAnimation` 的那一条动画。
    @ViewBuilder
    private func glass(_ content: Content) -> some View {
        // 薄底画在内容下面、玻璃上面（内容是放在玻璃"里面"的，见上）。
        let content = content.background(Palette.glassScrim, in: shape)
        if reduceMotion {
            // 减弱动态效果：关掉玻璃自带的变形过渡，只跟着视图的淡入淡出走。
            content
                .glassEffect(.regular, in: shape)
                .glassEffectTransition(.identity)
        } else if let morph {
            // 同一个容器里带标识的玻璃：出现和消失时从相邻的玻璃里"流"出来、再"流"回去。
            content
                .glassEffect(.regular, in: shape)
                .glassEffectID(morph.id, in: morph.namespace)
                .glassEffectTransition(.matchedGeometry)
        } else {
            content.glassEffect(.regular, in: shape)
        }
    }
}

extension View {
    /// 套上浮窗表面（液态玻璃，或降低透明度时的实底）。
    func glassSurface<S: InsettableShape>(_ shape: S, morph: (id: String, namespace: Namespace.ID)? = nil) -> some View {
        modifier(GlassSurface(shape: shape, morph: morph))
    }
}
