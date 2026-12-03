import Observation
import SwiftUI

/// 浮窗占位内容的状态。最终视觉由界面线（VoiceUI）提供，这里只用来验证浮窗机制。
@MainActor
@Observable
final class PanelState {
    enum Kind { case listening, processing, cancelled }
    private(set) var kind: Kind = .listening

    func update(_ kind: Kind) { self.kind = kind }

    var title: String {
        switch kind {
        case .listening: "正在听…（演示，不录音）"
        case .processing: "正在处理…"
        case .cancelled: "已取消"
        }
    }

    var symbol: String {
        switch kind {
        case .listening: "waveform"
        case .processing: "ellipsis"
        case .cancelled: "xmark"
        }
    }
}

/// 占位浮窗：一个胶囊，图标加一行字。
struct PanelPlaceholderView: View {
    let state: PanelState

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: state.symbol)
                .symbolEffect(.variableColor.iterative, isActive: state.kind == .listening)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 18)
            Text(state.title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
        .padding(12) // 给阴影留地方
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .fixedSize()
    }
}
