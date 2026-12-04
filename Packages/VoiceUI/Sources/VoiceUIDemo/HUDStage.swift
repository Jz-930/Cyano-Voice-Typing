import SwiftUI
import VoiceUI

/// 浮窗演示页：一块假桌面（壁纸、文稿、光标、程序坞），浮窗按所选摆法放在上面。
struct HUDStage: View {
    @Bindable var player: HUDDemoPlayer
    @Binding var placement: HUDPlacement
    @Binding var busyWall: Bool

    @State private var timeline: HUDDemoTimeline? = .dictation
    @State private var loop = true
    /// 舞台在屏幕上的矩形（AppKit 全局坐标）。
    @State private var stageScreenRect = CGRect.zero
    @State private var screenVisibleFrame = CGRect.zero
    @Bindable private var demo = DemoModel.shared

    /// 假光标在舞台里的位置（光标框的左下角，坐标原点在舞台左上）。
    private var caret: CGPoint {
        placement == .caretAbove ? CGPoint(x: 150, y: 250) : CGPoint(x: 150, y: 96)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            stage
            controls
        }
        .onChange(of: placement) { _, new in
            player.model.update { $0.placement = new }
            syncPanel()
        }
        .onChange(of: demo.usePanel) { _, _ in syncPanel() }
        .onChange(of: stageScreenRect) { _, _ in syncPanel() }
        .onChange(of: demo.appearance) { _, _ in syncPanel(rebuild: true) }
        .onChange(of: demo.reduceMotion) { _, _ in syncPanel(rebuild: true) }
        .onChange(of: demo.reduceTransparency) { _, _ in syncPanel(rebuild: true) }
        .onChange(of: HUDPresentation(player.model.state).acceptsMouse) { _, _ in DesktopPanel.shared.syncMouse(player.model) }
        .onDisappear { DesktopPanel.shared.hide() }
    }

    /// 真浮窗该放在哪里：把舞台上的假光标换算成屏幕坐标，再用包里的 `HUDLayout.windowFrame` 算。
    /// 固定位置用的是真屏幕的程序坞上方。
    private var panelFrame: CGRect {
        let caretRect = CGRect(x: stageScreenRect.minX + caret.x, y: stageScreenRect.maxY - caret.y, width: 1.5, height: 18)
        return HUDLayout.windowFrame(placement: placement, caretRect: caretRect, visibleFrame: screenVisibleFrame)
    }

    private func syncPanel(rebuild: Bool = false) {
        guard demo.usePanel, stageScreenRect != .zero else {
            DesktopPanel.shared.hide()
            return
        }
        if rebuild { DesktopPanel.shared.hide() }
        DesktopPanel.shared.show(model: player.model, frame: panelFrame, demo: demo)
    }

    // MARK: 舞台

    private var stage: some View {
        ZStack(alignment: .topLeading) {
            Wallpaper(busy: busyWall, bright: demo.brightWall, night: demo.nightWall)
            paper
            dock
            if !demo.usePanel {
                HUDView(model: player.model)
                    .offset(hudOffset)
            }
        }
        .frame(width: DemoMetrics.stageSize.width, height: DemoMetrics.stageSize.height)
        .background(ScreenRectReader { rect, window in
            stageScreenRect = rect
            screenVisibleFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
            // 用真浮窗时把演示窗口抬到普通窗口之上，保证浮窗底下是这块舞台。
            window.level = demo.usePanel ? .floating : .normal
            DemoModel.shared.windowFrame = window.frame
        })
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// 画布左上角该放在哪里，算法和 `HUDLayout.windowFrame` 一致（这里 y 轴向下）。
    private var hudOffset: CGSize {
        let canvas = HUDMetrics.canvasSize, m = HUDMetrics.canvasMargin, stage = DemoMetrics.stageSize
        switch placement {
        case .caretBelow:
            return CGSize(width: caret.x - m, height: caret.y + HUDMetrics.caretGap - m)
        case .caretAbove:
            return CGSize(width: caret.x - m, height: caret.y - 18 - HUDMetrics.caretGap + m - canvas.height)
        case .aboveDock:
            return CGSize(width: (stage.width - canvas.width) / 2, height: stage.height - 34 - 14 + m - canvas.height)
        }
    }

    /// 假文稿：几行灰条，其中一行是正在输入的字和文字光标。光标的右下角正好在 `caret`。
    private var paper: some View {
        let rows: [CGFloat] = [60, 96, 132, 168, 204, 250, 286]
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(demo.brightWall ? Color.white : demo.nightWall ? Color(white: 0.11) : Palette.card.opacity(0.9))
                .frame(width: DemoMetrics.stageSize.width - 80, height: DemoMetrics.stageSize.height - 44)
                .offset(x: 40, y: 22)
            ForEach(Array(rows.enumerated()), id: \.offset) { index, bottom in
                if bottom == caret.y {
                    HStack(spacing: 1) {
                        Text("会议安排：").font(.system(size: 14))
                        Rectangle().frame(width: 1.5, height: 17)
                    }
                    .foregroundStyle(demo.brightWall ? Color.black : demo.nightWall ? Color.white : Palette.ink)
                    .fixedSize()
                    .frame(width: caret.x + 1.5, height: 18, alignment: .trailing)
                    .offset(y: bottom - 18)
                } else {
                    Capsule().fill(Palette.separator)
                        .frame(width: [320, 260, 300, 220, 280, 240, 180][index], height: 7)
                        .offset(x: 78, y: bottom - 12)
                }
            }
        }
    }

    private var dock: some View {
        Capsule()
            .fill(.ultraThinMaterial)
            .frame(width: 300, height: 26)
            .offset(x: (DemoMetrics.stageSize.width - 300) / 2, y: DemoMetrics.stageSize.height - 34)
            .opacity(placement == .aboveDock ? 1 : 0)
    }

    // MARK: 控制

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Picker("时间线", selection: $timeline) {
                    Text("全部连播").tag(HUDDemoTimeline?.none)
                    ForEach(HUDDemoTimeline.allCases) { Text($0.title).tag(HUDDemoTimeline?.some($0)) }
                }
                .frame(width: 250)
                Toggle("循环", isOn: $loop)
                Button(player.isPlaying ? "停止" : "播放") {
                    if player.isPlaying { player.stop() } else { play() }
                }
                .keyboardShortcut(.space, modifiers: [])
                Picker("速度", selection: $player.speed) {
                    Text("1×").tag(1.0)
                    Text("0.5×").tag(0.5)
                    Text("0.25×").tag(0.25)
                    Text("0.1×").tag(0.1)
                }
                .pickerStyle(.segmented)
                .frame(width: 230)
            }
            // 前九个是 0.1 的状态，后面是 0.2 省电模式的，分两行放，免得按钮挤得看不清。
            let samples = HUDSamples.gallery(placement: placement)
            HStack(spacing: 6) {
                Text("直接看某个状态").foregroundStyle(.secondary)
                ForEach(Array(samples.prefix(9).enumerated()), id: \.offset) { _, sample in
                    Button(sample.name) { player.show(sample.state, note: sample.name) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            HStack(spacing: 6) {
                Text("省电模式").foregroundStyle(.secondary)
                ForEach(Array(samples.dropFirst(9).enumerated()), id: \.offset) { _, sample in
                    Button(sample.name) { player.show(sample.state, note: sample.name) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                Button("收起") { player.show(HUDState(placement: placement)) }
                    .controlSize(.small)
            }
            HStack(spacing: 14) {
                Toggle("用真的浮窗显示（不抢焦点的透明面板，浮在所有窗口之上）", isOn: $demo.usePanel)
                Text(player.note.isEmpty ? " " : player.note).foregroundStyle(.secondary)
            }
            .font(.system(size: 12))
        }
    }

    func play() {
        let steps = timeline?.steps(placement: placement) ?? HUDDemoTimeline.everything(placement: placement)
        player.play(steps, loop: loop)
    }
}

enum DemoMetrics {
    static let stageSize = CGSize(width: 940, height: 330)
}

/// 假壁纸：素净的灰，或一张高饱和的花哨背景，用来看玻璃在两种极端下的可读性。
struct Wallpaper: View {
    let busy: Bool
    var bright = false
    var night = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if bright {
            Color(white: 0.97)
        } else if night {
            Color(white: 0.06)
        } else if busy {
            ZStack {
                LinearGradient(colors: [Color(red: 0.06, green: 0.55, blue: 0.55), Color(red: 0.37, green: 0.06, blue: 0.25)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                blob(Color(red: 1, green: 0.42, blue: 0.21), x: 0.12, y: 0.18, r: 260)
                blob(Color(red: 0.23, green: 0.36, blue: 1), x: 0.88, y: 0.22, r: 240)
                blob(Color(red: 1, green: 0.82, blue: 0.25), x: 0.55, y: 1.05, r: 280)
                blob(Color(red: 0.91, green: 0.24, blue: 0.55), x: 0.42, y: 0.48, r: 170)
            }
        } else {
            LinearGradient(colors: scheme == .dark
                ? [Color(red: 0.16, green: 0.19, blue: 0.2), Color(red: 0.11, green: 0.13, blue: 0.13), Color(red: 0.08, green: 0.09, blue: 0.09)]
                : [Color(red: 0.89, green: 0.91, blue: 0.91), Color(red: 0.95, green: 0.96, blue: 0.96), Color(red: 0.85, green: 0.88, blue: 0.88)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private func blob(_ color: Color, x: CGFloat, y: CGFloat, r: CGFloat) -> some View {
        GeometryReader { geo in
            Circle()
                .fill(RadialGradient(colors: [color, color.opacity(0)], center: .center, startRadius: 0, endRadius: r))
                .frame(width: r * 2, height: r * 2)
                .position(x: geo.size.width * x, y: geo.size.height * y)
        }
    }
}
