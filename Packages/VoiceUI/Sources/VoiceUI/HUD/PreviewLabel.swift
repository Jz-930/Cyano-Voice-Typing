import SwiftUI

/// 预览文字：17 pt 大字，最多两行。新字在底部，旧行从上沿淡出。
///
/// 出字不等动画：新文字立刻排好上屏，只有刚出来的那几个字做 140ms 的透明度过渡；
/// 卡片外形的过渡由外层这次衔接的动画带着走。
struct PreviewLabel: View {
    /// 完整的预览文字（已整理）。
    let text: String
    /// 从第几个字起是刚出来的。
    let freshStart: Int
    /// 处理中：文字转灰，光带扫过。
    let processing: Bool

    @ReducedMotion private var reduceMotion
    @Environment(\.voiceUIMotionScale) private var motionScale

    var body: some View {
        let dropped = HUDText.tailDropCount(text.count)
        let shown = dropped > 0 ? String(text.dropFirst(dropped)) : text
        let fresh = max(0, freshStart - dropped)
        let twoLines = HUDText.needsTwoLines(shown)
        let overflowing = twoLines && HUDText.wrappedLineCount(shown) > HUDMetrics.previewMaxLines
        let lineHeight = HUDMetrics.previewLineHeight
        let height = twoLines ? lineHeight * CGFloat(HUDMetrics.previewMaxLines) : lineHeight

        label(shown, fresh: fresh, twoLines: twoLines)
            .frame(width: twoLines ? HUDMetrics.previewMaxTextWidth : nil, alignment: .leading)
            .fixedSize(horizontal: !twoLines, vertical: true)
            // 文字比两行高时贴底：新字留在底部，旧行往上顶出去。
            .frame(height: height, alignment: .bottom)
            .mask(alignment: .bottom) { fadeMask(fading: overflowing, height: height) }
            .accessibilityLabel(text)
    }

    @ViewBuilder
    private func label(_ shown: String, fresh: Int, twoLines: Bool) -> some View {
        Text(shown)
            .font(Typography.preview)
            .lineSpacing(HUDMetrics.previewLineHeight - Self.naturalLineHeight)
            .foregroundStyle(processing ? Palette.HUDInk.secondary : Palette.HUDInk.primary)
            .keyframeAnimator(initialValue: 1.0, trigger: shown) { content, opacity in
                // 原文字隐藏起来只管占位和折行；真正显示的是盖在上面的带属性文字，
                // 其中刚出来的那几个字单独带透明度，随关键帧从 0.25 淡到 1。
                content.hidden().overlay(alignment: .topLeading) {
                    Text(Self.attributed(shown, freshStart: fresh, freshOpacity: processing ? 1 : opacity))
                        .font(Typography.preview)
                        .lineSpacing(HUDMetrics.previewLineHeight - Self.naturalLineHeight)
                        .foregroundStyle(processing ? Palette.HUDInk.secondary : Palette.HUDInk.primary)
                        // 一行时按文字自己的宽度画：卡片外形还在跟的那几十毫秒里，字不会被截成半个。
                        .fixedSize(horizontal: !twoLines, vertical: false)
                }
            } keyframes: { _ in
                MoveKeyframe(HUDMotion.freshTextStartOpacity)
                LinearKeyframe(1.0, duration: HUDMotion.freshText.duration / max(motionScale, 0.01), timingCurve: .easeOut)
            }
            .overlay {
                if processing, !reduceMotion {
                    Shimmer {
                        Text(shown)
                            .font(Typography.preview)
                            .lineSpacing(HUDMetrics.previewLineHeight - Self.naturalLineHeight)
                            .foregroundStyle(Palette.accent)
                    }
                    .transition(.opacity)
                }
            }
    }

    /// 遮罩：把超出两行的部分裁掉；文字超过两行时，上沿 14 点渐隐，旧行像是从上面淡出去。
    private func fadeMask(fading: Bool, height: CGFloat) -> some View {
        LinearGradient(stops: [
            .init(color: .black.opacity(fading ? 0 : 1), location: 0),
            .init(color: .black, location: HUDMetrics.previewFadeHeight / height),
            .init(color: .black, location: 1),
        ], startPoint: .top, endPoint: .bottom)
            .frame(height: height)
    }

    /// 17 pt 系统字体自己的行高，用来把行距补到 23。
    nonisolated static let naturalLineHeight: CGFloat = {
        let font = NSFont.systemFont(ofSize: HUDMetrics.previewFontSize)
        return ceil(font.ascender - font.descender + font.leading)
    }()

    /// 给刚出来的字单独设透明度。
    nonisolated static func attributed(_ text: String, freshStart: Int, freshOpacity: Double) -> AttributedString {
        var out = AttributedString(text)
        guard freshOpacity < 1, freshStart < text.count else { return out }
        let start = out.index(out.startIndex, offsetByCharacters: max(0, freshStart))
        out[start...].foregroundColor = Palette.HUDInk.primary.opacity(freshOpacity)
        return out
    }
}

/// 光带：一条柔和的亮带从左到右扫过内容，1.4 秒一遍，每秒最多刷新 30 次。内容传"亮色版"的同一段文字。
struct Shimmer<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        TimelineView(.animation(minimumInterval: HUDFrameLoop.shimmer.minimumInterval)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let phase = t.truncatingRemainder(dividingBy: HUDMotion.shimmerPeriod) / HUDMotion.shimmerPeriod
            content.mask {
                GeometryReader { geo in
                    // 样张：亮带宽为文字宽的 62%，中心从 -78% 走到 178%。
                    let w = geo.size.width
                    let band = max(w * 0.62, 60)
                    let center = -0.78 * w + 2.56 * w * phase
                    LinearGradient(colors: [.clear, .black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: band)
                        .offset(x: center - band / 2)
                }
            }
        }
        .allowsHitTesting(false)
    }
}
