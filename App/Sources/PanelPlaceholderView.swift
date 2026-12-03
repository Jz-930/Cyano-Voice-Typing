import SwiftUI

/// 占位浮窗：一个胶囊，图标、电平条、一行字。最终视觉由界面线（VoiceUI）提供，这里只用来验证主流程。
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
                .symbolEffect(.variableColor.iterative, isActive: model.stage == .recording)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 18)
            if model.stage == .recording {
                // 电平条：0...1 映射到高度。
                Capsule()
                    .fill(.tint)
                    .frame(width: 4, height: 4 + 14 * CGFloat(min(1, model.audioLevel * 4)))
                    .animation(.easeOut(duration: 0.1), value: model.audioLevel)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
        .padding(12) // 给阴影留地方
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
    }

    /// 浮窗尺寸跟内容走（D203），占位里只显示预览的最后一段，避免窗口过宽。
    private var preview: String {
        let text = model.previewText
        return text.count > 32 ? "…" + text.suffix(32) : text
    }

    private var title: String {
        switch model.stage {
        case .recording: preview.isEmpty ? "正在听…" : preview
        case .processing: "正在处理…"
        case .delivered(.inserted): "已输入"
        case .delivered(.copiedToClipboard): "已复制，按 ⌘V 粘贴"
        case .cancelled: "已取消"
        case let .failed(message, _): message
        case .idle: ""
        }
    }

    private var detail: String? {
        switch model.stage {
        case .recording:
            switch model.engineStatus {
            case .unloaded, .loading: "\(model.modelName) 加载中，录音已暂存"
            case let .failed(reason): "模型不可用：\(reason)"
            case .ready: nil
            }
        case let .delivered(.copiedToClipboard(reason)): reason.isEmpty ? nil : reason
        case let .failed(_, canRetry): canRetry ? "录音已保留，可从菜单重试 · Esc 放弃" : "Esc 关闭"
        default: nil
        }
    }

    private var symbol: String {
        switch model.stage {
        case .recording: "waveform"
        case .processing: "ellipsis"
        case .delivered(.inserted): "checkmark"
        case .delivered(.copiedToClipboard): "doc.on.clipboard"
        case .cancelled: "xmark"
        case .failed: "exclamationmark.triangle"
        case .idle: "checkmark"
        }
    }
}
