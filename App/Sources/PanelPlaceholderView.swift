import SwiftUI
import SystemKit

/// 占位浮窗：一个胶囊，图标加一行字。最终视觉由界面线（VoiceUI）提供，这里只用来验证浮窗机制。
struct PlaceholderPanelFactory: PanelContentFactory {
    func makeContent(model: PanelModel) -> AnyView {
        AnyView(PanelPlaceholderView(model: model))
    }
}

struct PanelPlaceholderView: View {
    let model: PanelModel
    @Environment(PanelHostContext.self) private var host

    var body: some View {
        if host.mode == .island, let notch = host.notchSize {
            island(notch: notch)
        } else {
            capsule
        }
    }

    /// 岛：黑色，顶部一段藏在开孔后面，文字放在开孔下方，底部圆角，和开孔融成一体。
    private func island(notch: CGSize) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: notch.height)
            row.padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 12)
        }
        .frame(minWidth: notch.width + 180)
        .foregroundStyle(.white)
        .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 20, bottomTrailingRadius: 20))
    }

    private var capsule: some View {
        row
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
            .padding(12) // 给阴影留地方
            .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
    }

    private var row: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .symbolEffect(.variableColor.iterative, isActive: isListening)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 18)
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
        }
    }

    private var isListening: Bool {
        if case .listening = model.state { return true }
        return false
    }

    private var title: String {
        switch model.state {
        case let .listening(preview): preview.isEmpty ? "正在听…" : preview
        case .processing: "正在处理…"
        case .cancelled: "已取消"
        case let .failed(message): message
        case .finished, .idle: "完成"
        }
    }

    private var symbol: String {
        switch model.state {
        case .listening: "waveform"
        case .processing: "ellipsis"
        case .cancelled: "xmark"
        case .failed: "exclamationmark.triangle"
        case .finished, .idle: "checkmark"
        }
    }
}
