import Foundation
import SystemKit
import VoiceCore

/// 用 SystemKit 的 `TextInserter` 实现 VoiceCore 的 `TextDelivering`。
///
/// 输入方式（粘贴 / 只写剪贴板）每次送达前向主线程问一次，跟着当前权限走；
/// 实际结果（含退回剪贴板的原因）先交给 `report`，再把送达方式返回给会话控制器。
struct SystemKitTextDelivery: TextDelivering {
    enum DeliveryError: LocalizedError {
        case emptyText
        case blocked(TextInserter.BlockReason)

        var errorDescription: String? {
            switch self {
            case .emptyText: "没有可输入的文字"
            case .blocked(.secureInput): "当前是安全输入，请切换到普通输入框后重试"
            case .blocked(.clipboardUnavailable): "剪贴板已变动或暂时无法借用，请重试"
            case .blocked(.deliveryUncertain): "无法确认辅助功能写入结果，请核对后重试"
            case .blocked(.cancelled): "已取消文字送达"
            }
        }
    }

    let inserter: TextInserter
    let method: @MainActor @Sendable () -> TextInserter.Method
    let report: @MainActor @Sendable (TextInserter.Outcome) -> Void

    func deliver(_ text: String) async throws -> DeliveryMethod {
        let method = await method()
        let outcome = await inserter.insert(text, method: method)
        await report(outcome)
        switch outcome {
        case .inserted: return .inserted
        case .copiedToClipboard: return .copiedToClipboard
        case .blocked(.cancelled): throw CancellationError()
        case let .blocked(reason): throw DeliveryError.blocked(reason)
        // 控制器不会送空文字；万一送了，按没送到处理，录音保留可重试。
        case .empty: throw DeliveryError.emptyText
        }
    }
}

extension TextInserter.FallbackReason {
    /// 退回剪贴板时给用户看的原因。
    var userFacingText: String {
        switch self {
        case .accessibilityNotGranted: "缺少“辅助功能”权限，不能直接输入"
        case .eventPostingNotGranted: "系统未允许模拟粘贴按键"
        case .requested: "已临时复制，请在 30 秒内粘贴"
        case .inputMethodActive: "请先结束输入法组字，再在 30 秒内粘贴"
        case .targetChanged: "输入位置已变化，请确认位置后在 30 秒内粘贴"
        case .eventCreationFailed: "无法模拟按键"
        }
    }
}
