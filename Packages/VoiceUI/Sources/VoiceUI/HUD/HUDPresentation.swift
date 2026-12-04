import AppKit
import Foundation

/// 圆点里画什么。状态靠形态和很小的图形区分，不用彩色状态圆点。
public enum HUDGlyph: Equatable, Sendable {
    /// 灰色虚线环慢转：在录，但模型还在加载。
    case loadingRing
    /// 墨绿细环：安静时呼吸，说话时随音量放大。
    case listeningRing
    /// 墨绿旋转弧：处理中。
    case spinner
    /// 墨绿对勾：已输入。
    case check
    /// 剪贴板：已复制。
    case clipboard
    /// 感叹号：出错。
    case alert
    /// 划掉的麦克风：麦克风中断或不可用。
    case micOff
    /// 麦克风：省电模式下正在听（模型已就绪）。
    case microphone
}

/// 卡片里放什么。没有卡片时只剩圆点。
public enum HUDCardContent: Equatable, Sendable {
    /// "加载中 62%"；拿不到进度时 percent 为 nil。
    case loading(percent: Int?)
    /// 预览文字（非空）。
    case preview(String)
    /// 处理中：灰掉的预览文字加光带；没有预览时为空串，显示"正在识别…"。
    case processing(String)
    /// "已复制，按 ⌘V 粘贴"。
    case copied
    /// 没有得到可送达的文字。
    case emptyResult
    /// 失败说明加按钮。
    case failure(HUDFailure)
    /// 省电模式的收音反馈："正在听"加一组音量条。音量不在这里（由 `HUDState.inputLevel` 直接驱动），
    /// 所以音量变化不算换画面。
    case capture

    /// 粗分类：同一类之间只换文字，不同类之间内容交叉淡入。
    public enum Kind: Equatable, Sendable { case loading, text, copied, emptyResult, failure, capture }

    public var kind: Kind {
        switch self {
        case .loading: .loading
        case .preview, .processing: .text
        case .copied: .copied
        case .emptyResult: .emptyResult
        case .failure: .failure
        case .capture: .capture
        }
    }
}

/// 由 `HUDState` 推出来的"现在该画什么"。纯逻辑，可单测。
public struct HUDPresentation: Equatable, Sendable {
    public var isVisible: Bool
    public var copyReason: HUDCopyReason = .standard
    public var glyph: HUDGlyph
    public var card: HUDCardContent?
    public var placement: HUDPlacement

    public init(isVisible: Bool, glyph: HUDGlyph, card: HUDCardContent?, placement: HUDPlacement) {
        self.isVisible = isVisible
        self.glyph = glyph
        self.card = card
        self.placement = placement
    }

    public init(_ state: HUDState) {
        let text = HUDText.display(state.previewText)
        placement = state.placement
        isVisible = true
        switch state.phase {
        case .hidden:
            isVisible = false
            glyph = .listeningRing
            card = nil
        case .listening where state.powerSaving:
            // 省电模式：不出预览，只显示收音情况。模型还在加载时圆点照旧是虚线环，卡片照样报收音。
            if case .loading = state.model { glyph = .loadingRing } else { glyph = .microphone }
            card = .capture
        case .listening:
            switch state.model {
            case let .loading(progress):
                glyph = .loadingRing
                card = .loading(percent: HUDText.percent(progress))
            case .ready:
                glyph = .listeningRing
                card = text.isEmpty ? nil : .preview(text)
            }
        case .processing:
            glyph = .spinner
            if case let .loading(progress) = state.model {
                // 说完了模型还没好：继续报加载进度，就绪后会自动补送。
                card = .loading(percent: HUDText.percent(progress))
            } else {
                // 省电模式没有预览：直接"正在识别…"。
                card = .processing(state.powerSaving ? "" : text)
            }
        case .emptyResult:
            glyph = .alert
            card = .emptyResult
        case .delivered(.typed):
            glyph = .check
            card = nil
        case .delivered(.copiedToClipboard):
            copyReason = state.copyReason
            glyph = .clipboard
            card = .copied
        case let .failed(failure):
            switch failure.reason {
            case .microphoneInterrupted, .microphoneUnavailable: glyph = .micOff
            case .recognitionFailed, .modelUnavailable, .other: glyph = .alert
            }
            card = .failure(failure)
        }
    }

    /// 需不需要接收鼠标。只有带按钮的失败卡片要；其余时候宿主应让窗口对鼠标透明，不挡下面的应用。
    public var acceptsMouse: Bool {
        if isVisible, case .failure = card { return true }
        return false
    }

    /// 这个画面里有哪些逐帧刷新的循环动画。没有列出的画面完全静止，只在状态或音量档位变了时才重绘。
    /// 聆听（普通模式的细环、省电模式的麦克风和音量条）不在其中：它们只跟着音量档位动，安静时停住。
    /// "减弱动态效果"打开时加载环和光带也停（见 `HUDDot`、`Shimmer`），处理中的旋转弧照转。
    public var frameLoops: Set<HUDFrameLoop> {
        guard isVisible else { return [] }
        var loops: Set<HUDFrameLoop> = []
        if glyph == .loadingRing { loops.insert(.loadingSpin) }
        if glyph == .spinner { loops.insert(.processingSpin) }
        if case .processing = card { loops.insert(.shimmer) }
        return loops
    }

    /// 这个状态停多久之后自动收起；nil 表示不自动收起。
    public var autoDismissDelay: Double? {
        guard isVisible else { return nil }
        switch (glyph, card) {
        case (.check, nil): return HUDMotion.doneHold
        case (_, .copied), (_, .emptyResult): return HUDMotion.copiedHold
        default: return nil
        }
    }
}

/// 浮窗里会逐帧刷新的循环动画。每一种都有刷新率上限（`frameRate`）。
public enum HUDFrameLoop: Hashable, Sendable, CaseIterable {
    /// 加载中的虚线环慢转（2.4 秒一圈）。
    case loadingSpin
    /// 处理中的旋转弧（0.8 秒一圈）。
    case processingSpin
    /// 处理中文字上的光带（1.4 秒一遍）。
    case shimmer

    /// 每秒最多刷新几次。慢转和光带 30 次就看不出卡顿；旋转弧转得快，给 60。
    public var frameRate: Double {
        switch self {
        case .loadingSpin, .shimmer: HUDMotion.slowLoopFrameRate
        case .processingSpin: HUDMotion.fastLoopFrameRate
        }
    }

    /// 给 `TimelineView(.animation(minimumInterval:))` 用的最小间隔。
    public var minimumInterval: Double { 1 / frameRate }
}

/// 两个画面之间走哪一条衔接。和规格《状态衔接动效》一行对一条。
public enum HUDTransition: Equatable, Sendable {
    case none
    /// 出现。
    case appear
    /// 消失。
    case leave
    /// 加载 → 聆听。
    case modelReady
    /// 卡片长出：无字 → 有字、出错、麦克风中断。
    case cardGrow
    /// 同一张文字卡片里出新字，行数不变。
    case textStream
    /// 文字卡片从一行变两行（或变回一行）。
    case lineChange
    /// 聆听 → 处理。
    case toProcessing
    /// 处理 → 完成。
    case toDone
    /// 卡片缩回圆点（其他情形）。
    case cardRetract
    /// 卡片还在，内容换了一类：外形过渡，内容交叉淡入。
    case contentSwap

    public static func between(_ old: HUDPresentation, _ new: HUDPresentation) -> HUDTransition {
        switch (old.isVisible, new.isVisible) {
        case (false, false): return .none
        case (false, true): return .appear
        case (true, false): return .leave
        case (true, true): break
        }
        if old == new { return .none }
        switch (old.card, new.card) {
        case (nil, nil):
            if new.glyph == .check { return .toDone }
            if old.glyph == .loadingRing, new.glyph == .microphone { return .modelReady }
            if old.glyph == .loadingRing, new.glyph == .listeningRing { return .modelReady }
            if new.glyph == .spinner { return .toProcessing }
            return old.glyph == new.glyph ? .none : .contentSwap
        case (nil, .some):
            return .cardGrow
        case (.some(let was), nil):
            if new.glyph == .check { return .toDone }
            if case .loading = was, new.glyph == .listeningRing { return .modelReady }
            return .cardRetract
        case let (.some(was), .some(now)):
            switch (was, now) {
            case let (.preview(a), .preview(b)), let (.processing(a), .processing(b)):
                return HUDText.needsTwoLines(a) == HUDText.needsTwoLines(b) ? .textStream : .lineChange
            case (.loading, .loading): return old.glyph == new.glyph ? .none : .toProcessing
            case (.preview, .processing): return .toProcessing
            // 省电模式：加载 → 就绪只换圆点里的图形，"正在听"卡片原地不动。
            case (.capture, .capture):
                if old.glyph == new.glyph { return .none }
                return old.glyph == .loadingRing ? .modelReady : .contentSwap
            // 省电模式说完：卡片原地换成"正在识别…"（或模型还没好时的"加载中"）。
            case (.capture, .processing), (.capture, .loading): return .toProcessing
            default: return was.kind == now.kind && old.glyph == new.glyph ? .none : .contentSwap
            }
        }
    }

    /// 这条衔接用的时长和曲线；`none` 没有。
    public var motion: MotionSpec? {
        switch self {
        case .none: nil
        case .appear: HUDMotion.appear
        case .leave: HUDMotion.leave
        case .modelReady: HUDMotion.modelReady
        case .cardGrow: HUDMotion.cardGrow
        case .textStream: HUDMotion.textFollow
        case .lineChange: HUDMotion.cardResize
        case .toProcessing: HUDMotion.toProcessing
        case .toDone: HUDMotion.toDone
        case .cardRetract: HUDMotion.cardRetract
        case .contentSwap: HUDMotion.cardResize
        }
    }
}

/// 文字相关的小工具。
public enum HUDText {
    /// 预览文字显示前的整理：换行和制表符当空格，去掉首尾空白。
    public static func display(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count)
        for ch in raw { out.append(ch.isNewline || ch == "\t" ? " " : ch) }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// 预览很长时只排最后一段，免得每出一个字都重排整段：返回前面要丢掉多少个字。
    /// 按 `step` 个字一档往前切，切点不会每个字都动，折行位置在两档之间保持稳定。
    public static func tailDropCount(_ count: Int, limit: Int = 200, step: Int = 60) -> Int {
        guard count > limit, step > 0 else { return 0 }
        return Int((Double(count - limit) / Double(step)).rounded(.up)) * step
    }

    /// 新文字里从第几个字起是"刚出来的"（与旧文字的公共前缀长度）。
    public static func freshStart(old: String, new: String) -> Int {
        var n = 0
        var a = old.makeIterator(), b = new.makeIterator()
        while let x = a.next(), let y = b.next(), x == y { n += 1 }
        return n
    }

    /// 0…1 的进度转成 0…100 的整数；nil 或非数字返回 nil。
    public static func percent(_ progress: Double?) -> Int? {
        guard let progress, progress.isFinite else { return nil }
        return Int((min(max(progress, 0), 1) * 100).rounded())
    }

    /// 录音时长写成"0:09""1:05"。
    public static func duration(seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return "\(total / 60):" + String(format: "%02d", total % 60)
    }

    /// 预览文字排成一行的宽度（17 pt 系统字体）。
    public static func singleLineWidth(_ text: String) -> CGFloat {
        let font = NSFont.systemFont(ofSize: HUDMetrics.previewFontSize)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// 预览文字要不要排成两行：一行放不下 380 宽就转两行。
    public static func needsTwoLines(_ text: String) -> Bool {
        singleLineWidth(text) > HUDMetrics.previewMaxTextWidth
    }

    /// 预览文字按 380 宽折行后大约有几行。用来决定要不要在上沿加渐隐（超过两行才加）。
    public static func wrappedLineCount(_ text: String) -> Int {
        let font = NSFont.systemFont(ofSize: HUDMetrics.previewFontSize)
        let box = (text as NSString).boundingRect(
            with: CGSize(width: HUDMetrics.previewMaxTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let natural = font.ascender - font.descender + font.leading
        return max(1, Int((box.height / natural).rounded()))
    }
}

/// 窗口摆放的几何计算。坐标用 AppKit 的全局坐标（原点在左下，y 向上）。
/// 取光标框、摆窗口是系统线的事；这里只把"画布怎么对准光标"算清楚，免得两边各算一套。
public enum HUDLayout {
    /// 根据光标框和屏幕可见区域决定摆法。拿不到光标框（nil）时退到屏幕底部正中、程序坞上方（D17）。
    public static func placement(caretRect: CGRect?, visibleFrame: CGRect) -> HUDPlacement {
        guard let caretRect, !caretRect.isNull, !caretRect.isInfinite else { return .aboveDock }
        let needed = HUDMetrics.caretGap + HUDMetrics.cardHeightTwoLines + 8
        return caretRect.minY - needed >= visibleFrame.minY ? .caretBelow : .caretAbove
    }

    /// 窗口框。窗口大小恒为 `HUDMetrics.canvasSize`。
    /// - 跟随光标：内容左缘对齐光标左缘，在光标框下方（或上方）`caretGap` 处；右边放不下时整体左移。
    /// - 固定位置：水平居中，离程序坞 `dockGap`。
    public static func windowFrame(placement: HUDPlacement, caretRect: CGRect?, visibleFrame: CGRect) -> CGRect {
        let size = HUDMetrics.canvasSize
        let m = HUDMetrics.canvasMargin
        var origin = CGPoint.zero
        switch placement {
        case .caretBelow, .caretAbove:
            let caret = caretRect ?? CGRect(x: visibleFrame.midX, y: visibleFrame.midY, width: 0, height: 0)
            origin.x = caret.minX - m
            if placement == .caretBelow {
                origin.y = caret.minY - HUDMetrics.caretGap + m - size.height
            } else {
                origin.y = caret.maxY + HUDMetrics.caretGap - m
            }
            // 内容（不含留白）不出可见区域。
            origin.x = min(origin.x, visibleFrame.maxX - size.width + m - 8)
            origin.x = max(origin.x, visibleFrame.minX - m + 8)
            origin.y = min(origin.y, visibleFrame.maxY - size.height + m - 8)
            origin.y = max(origin.y, visibleFrame.minY - m + 8)
        case .aboveDock:
            origin.x = visibleFrame.midX - size.width / 2
            origin.y = visibleFrame.minY + HUDMetrics.dockGap - m
        }
        return CGRect(origin: CGPoint(x: origin.x.rounded(), y: origin.y.rounded()), size: size)
    }
}
