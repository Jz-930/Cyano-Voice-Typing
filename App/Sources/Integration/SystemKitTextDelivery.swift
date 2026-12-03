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
        var errorDescription: String? { "没有可输入的文字" }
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
        // 控制器不会送空文字；万一送了，按没送到处理，录音保留可重试。
        case .empty: throw DeliveryError.emptyText
        }
    }
}

extension TextInserter.FallbackReason {
    /// 退回剪贴板时给用户看的原因。
    var userFacingText: String {
        switch self {
        case .secureInput: "当前是密码框等安全输入，不能直接输入"
        case .accessibilityNotGranted: "缺少“辅助功能”权限，不能直接输入"
        case .requested: "已按设置只复制到剪贴板"
        case .eventCreationFailed: "无法模拟按键"
        }
    }
}
