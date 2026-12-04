import SwiftUI

/// 预览和演示用的假数据。
public enum HUDSamples {
    public static let short = "把明天下午三点的评审会改到四点"
    public static let medium = "把明天下午三点的评审会改到四点，顺便通知设计组和测试组的同事，会议室换成三楼的大会议室。"
    public static let long = "把明天下午三点的评审会改到四点，顺便通知设计组和测试组的同事，会议室换成三楼的大会议室，另外把上周的需求文档和这次的改动清单一起发到群里，让大家提前看一下。"

    /// 九个状态各一份，顺序和样张一致。
    public static func gallery(placement: HUDPlacement = .caretBelow) -> [(name: String, state: HUDState)] {
        func s(_ phase: HUDPhase, _ text: String = "", model: HUDModelStatus = .ready, level: Double = 0,
               powerSaving: Bool = false) -> HUDState {
            HUDState(phase: phase, previewText: text, model: model, inputLevel: level, placement: placement,
                     powerSaving: powerSaving)
        }
        return [
            ("模型加载中", s(.listening, model: .loading(progress: 0.62))),
            ("聆听中 · 还没说话", s(.listening)),
            ("聆听中 · 有预览", s(.listening, short, level: 0.5)),
            ("聆听中 · 预览很长", s(.listening, long, level: 0.7)),
            ("处理中", s(.processing, short)),
            ("输入完成", s(.delivered(.typed))),
            ("已复制到剪贴板", s(.delivered(.copiedToClipboard))),
            ("出错可重试", s(.failed(HUDFailure(reason: .recognitionFailed)))),
            ("麦克风中断", s(.failed(HUDFailure(reason: .microphoneInterrupted, retainedSeconds: 9)))),
            // 0.2 省电模式（排在后面，前九个的编号不变）
            ("省电 · 加载中", s(.listening, model: .loading(progress: 0.4), level: 0.04, powerSaving: true)),
            ("省电 · 安静", s(.listening, powerSaving: true)),
            ("省电 · 说话", s(.listening, level: 0.08, powerSaving: true)),
            ("省电 · 处理中", s(.processing, powerSaving: true)),
        ]
    }

    public static var gallery: [(name: String, state: HUDState)] { gallery() }
}

/// 演示时间线上的一步：等 `delay` 秒后换成 `state`。
public struct HUDTimelineStep: Equatable, Sendable {
    public var delay: Double
    public var state: HUDState
    /// 这一步在做什么（演示界面上显示）。
    public var note: String

    public init(delay: Double, state: HUDState, note: String) {
        self.delay = delay
        self.state = state
        self.note = note
    }
}

/// 演示时间线：把浮窗各状态按真实使用的顺序自动走一遍。
public enum HUDDemoTimeline: String, CaseIterable, Identifiable, Sendable {
    /// 加载 → 聆听 → 边说边出预览（一行到两行）→ 处理中 → 输入完成 → 收起。
    case dictation
    /// 说很长一段：两行写满后旧行从上沿淡出。
    case longDictation
    /// 无法直接输入：改为复制到剪贴板。
    case copied
    /// 识别失败 → 重试 → 成功。
    case failureAndRetry
    /// 录到一半麦克风断开。
    case microphoneLost
    /// 没出预览就结束：直接"正在识别…"。
    case noPreview
    /// 省电模式：不出预览，只有麦克风、"正在听"和音量条；中间停顿时音量条落回并停住；说完一次出字。
    case powerSaving

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dictation: "完整一次听写"
        case .longDictation: "说很长一段"
        case .copied: "改为复制到剪贴板"
        case .failureAndRetry: "识别失败后重试"
        case .microphoneLost: "麦克风中断"
        case .noPreview: "没出预览就结束"
        case .powerSaving: "省电模式"
        }
    }

    /// 全部时间线连起来。
    public static func everything(placement: HUDPlacement = .caretBelow) -> [HUDTimelineStep] {
        allCases.flatMap { $0.steps(placement: placement) }
    }

    public func steps(placement: HUDPlacement = .caretBelow) -> [HUDTimelineStep] {
        var out: [HUDTimelineStep] = []
        var state = HUDState(placement: placement)
        func add(_ delay: Double, _ note: String, _ change: (inout HUDState) -> Void) {
            change(&state)
            out.append(HUDTimelineStep(delay: delay, state: state, note: note))
        }
        /// 边说边出字：每 0.08 秒出一到三个字，音量跟着起伏。
        func speak(_ text: String, from start: Int = 0) {
            let chars = Array(text)
            var i = start
            var k = 0
            while i < chars.count {
                i = min(chars.count, i + [1, 2, 1, 3, 2][k % 5])
                k += 1
                let level = 0.35 + 0.5 * abs(sin(Double(k) * 1.7))
                let pause = "，。".contains(chars[i - 1]) ? 0.34 : 0.09
                add(pause, "边说边出预览", { $0.previewText = String(chars[0 ..< i]); $0.inputLevel = level })
            }
            add(0.25, "说完，停顿", { $0.inputLevel = 0.03 })
        }
        /// 省电模式说一段：不出字，只有音量起伏。取笔记本内建麦克风正常说话的均方根电平量级（约 -44～-20 dB）。
        func murmur(seconds: Double, seed: Double) {
            let step = 0.06
            var t = 0.0
            while t < seconds {
                let syllable = abs(sin((t + seed) * 9.3)) * (0.6 + 0.4 * abs(sin((t + seed) * 2.1)))
                let level = 0.006 + 0.094 * syllable * syllable
                add(step, "说话：音量条跟着升降", { $0.inputLevel = level })
                t += step
            }
            add(step, "停顿：音量条慢慢落回、停住，\"正在听\"还在", { $0.inputLevel = 0.002 })
        }
        func finishTyped() {
            add(1.7, "输入完成：卡片缩回圆点，对勾弹出", { $0.phase = .delivered(.typed) })
            add(HUDMotion.doneHold, "停 0.6 秒后圆点淡出", { $0.phase = .hidden; $0.previewText = "" })
            add(1.0, "", { _ in })
        }

        switch self {
        case .dictation:
            add(0.6, "按下快捷键：圆点弹出；模型还在加载，已在录音", { $0.phase = .listening; $0.model = .loading(progress: 0.1) })
            for p in stride(from: 0.19, through: 1.0, by: 0.09) {
                add(0.11, "模型加载中", { $0.model = .loading(progress: p) })
            }
            add(0.2, "模型就绪：虚线环变成墨绿细环，卡片缩回", { $0.model = .ready })
            add(1.3, "还没说话：只有一粒圆点，静止不重绘", { $0.inputLevel = 0.002 })
            speak(HUDSamples.medium)
            add(0.45, "再按一次：立刻进入处理，文字转灰", { $0.phase = .processing; $0.inputLevel = 0 })
            finishTyped()
        case .longDictation:
            add(0.6, "按下快捷键（模型已就绪）", { $0.phase = .listening; $0.model = .ready })
            add(0.8, "", { _ in })
            speak(HUDSamples.long)
            add(0.45, "再按一次：处理中", { $0.phase = .processing; $0.inputLevel = 0 })
            finishTyped()
        case .copied:
            add(0.6, "按下快捷键", { $0.phase = .listening; $0.model = .ready })
            add(0.7, "", { _ in })
            speak(HUDSamples.short)
            add(0.45, "处理中", { $0.phase = .processing; $0.inputLevel = 0 })
            add(1.4, "无法直接输入：改为复制，提示粘贴", { $0.phase = .delivered(.copiedToClipboard) })
            add(HUDMotion.copiedHold, "停 2.4 秒后收起", { $0.phase = .hidden; $0.previewText = "" })
            add(1.0, "", { _ in })
        case .failureAndRetry:
            add(0.6, "按下快捷键", { $0.phase = .listening; $0.model = .ready })
            add(0.7, "", { _ in })
            speak(HUDSamples.short)
            add(0.45, "处理中", { $0.phase = .processing; $0.inputLevel = 0 })
            add(1.4, "识别失败：录音保留，可以直接重试；不自动消失", {
                $0.phase = .failed(HUDFailure(reason: .recognitionFailed))
            })
            add(2.6, "点了重试：回到处理中", { $0.phase = .processing })
            finishTyped()
        case .microphoneLost:
            add(0.6, "按下快捷键", { $0.phase = .listening; $0.model = .ready })
            add(0.7, "", { _ in })
            speak(String(HUDSamples.short.prefix(9)))
            add(0.5, "麦克风断开：已录部分保留", {
                $0.phase = .failed(HUDFailure(reason: .microphoneInterrupted, retainedSeconds: 9))
                $0.inputLevel = 0
            })
            add(3.0, "按 Esc 或点 ×：收起", { $0.phase = .hidden; $0.previewText = "" })
            add(1.0, "", { _ in })
        case .powerSaving:
            add(0.6, "按下快捷键（省电模式）：麦克风还没真正开始，图形淡；模型在加载", {
                $0.powerSaving = true
                $0.phase = .listening
                $0.model = .loading(progress: nil)
                $0.captureStarted = false
            })
            add(0.15, "麦克风开始收音：图形变实；模型还在加载（虚线环），卡片照样报收音", { $0.captureStarted = true })
            murmur(seconds: 0.5, seed: 0.3)
            add(0.05, "模型就绪：虚线环换成麦克风，卡片不动", { $0.model = .ready })
            murmur(seconds: 1.6, seed: 1.1)
            add(1.6, "", { _ in })
            murmur(seconds: 1.4, seed: 2.7)
            add(0.5, "再按一次：立刻进入处理，\"正在识别…\"", { $0.phase = .processing; $0.inputLevel = 0 })
            add(1.4, "一次出字：卡片缩回圆点，对勾弹出", { $0.phase = .delivered(.typed) })
            add(HUDMotion.doneHold, "停 0.6 秒后圆点淡出", { $0.phase = .hidden })
            add(1.0, "", { $0 = HUDState(placement: placement) })
        case .noPreview:
            add(0.6, "按下快捷键", { $0.phase = .listening; $0.model = .ready })
            add(1.2, "很快又按了一次：没有预览，直接处理", { $0.phase = .processing })
            finishTyped()
        }
        return out
    }
}

/// 按时间线驱动一个 `HUDModel`。
@MainActor
@Observable
public final class HUDDemoPlayer {
    public let model: HUDModel
    /// 播放速度。小于 1 是放慢，衔接动画跟着一起放慢。
    public var speed: Double = 1 { didSet { model.motionScale = speed } }
    public private(set) var isPlaying = false
    public private(set) var note = ""
    @ObservationIgnored private var task: Task<Void, Never>?

    public init(model: HUDModel = HUDModel()) {
        self.model = model
        // 时间线自己负责收起，免得和模型的自动收起抢。
        model.autoDismiss = false
    }

    /// 播放一组步骤；`loop` 为 true 时循环。
    public func play(_ steps: [HUDTimelineStep], loop: Bool = false) {
        stop()
        isPlaying = true
        task = Task { @MainActor [weak self] in
            repeat {
                for step in steps {
                    guard let self, !Task.isCancelled else { return }
                    try? await Task.sleep(for: .seconds(step.delay / max(speed, 0.01)))
                    guard !Task.isCancelled else { return }
                    if !step.note.isEmpty { note = step.note }
                    model.update(step.state)
                }
            } while loop && !Task.isCancelled
            self?.isPlaying = false
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
        isPlaying = false
    }

    /// 停下并直接跳到某个状态。
    public func show(_ state: HUDState, note: String = "") {
        stop()
        self.note = note
        model.update(state)
    }
}

#Preview("浮窗 · 省电模式") {
    VStack(alignment: .leading, spacing: 4) {
        ForEach(HUDSamples.gallery.suffix(4), id: \.name) { sample in
            HStack(spacing: 12) {
                Text(sample.name).font(.system(size: 12)).foregroundStyle(Palette.ink2)
                    .frame(width: 130, alignment: .trailing)
                HUDView(model: HUDModel(state: sample.state))
            }
        }
    }
    .padding(20)
    .background(Palette.page)
}

#Preview("浮窗 · 省电模式时间线") {
    @Previewable @State var player = HUDDemoPlayer()
    VStack(alignment: .leading, spacing: 12) {
        HUDView(model: player.model)
        Text(player.note).font(.system(size: 12)).foregroundStyle(Palette.ink2)
        Button("播放") { player.play(HUDDemoTimeline.powerSaving.steps(), loop: true) }
    }
    .padding(24)
    .frame(width: 560, alignment: .leading)
    .background(Palette.page)
}

#Preview("浮窗 · 时间线演示") {
    @Previewable @State var player = HUDDemoPlayer()
    VStack(alignment: .leading, spacing: 12) {
        HUDView(model: player.model)
        Text(player.note).font(.system(size: 12)).foregroundStyle(Palette.ink2)
        Button("播放") { player.play(HUDDemoTimeline.everything(), loop: true) }
    }
    .padding(24)
    .frame(width: 560, alignment: .leading)
    .background(Palette.page)
}
