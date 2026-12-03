import SwiftUI

/// 占位浮窗：一个胶囊，图标加一行字。最终视觉由界面线（VoiceUI）提供，这里只用来验证浮窗机制。
struct PlaceholderPanelFactory: PanelContentFactory {
    func makeContent(model: PanelModel) -> AnyView {
        AnyView(PanelPlaceholderView(model: model))
    }
}

struct PanelPlaceholderView: View {
    let model: PanelModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .symbolEffect(.variableColor.iterative, isActive: isListening)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 18)
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
        .padding(12) // 给阴影留地方
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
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
