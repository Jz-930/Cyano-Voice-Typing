import Foundation

/// 演示会话：不录音、不识别，只按真实会话的节奏走一遍状态，用来验证快捷键、浮窗、Esc 这条链路。
/// 结束时给出空文字，所以不会向任何应用输入东西。
@MainActor
final class DemoDictationSession: DictationSession {
    var onStateChange: ((DictationState) -> Void)?
    /// 会话代次：取消或重新开始后，上一轮的定时回调对不上代次就丢弃。
    private var generation = 0
    private(set) var state: DictationState = .idle {
        didSet { onStateChange?(state) }
    }

    func start() {
        generation += 1
        state = .listening(preview: "")
        let gen = generation
        Task {
            // 演示预览文字逐步出现。
            for word in ["演示", "演示预览", "演示预览文字（不录音）"] {
                try? await Task.sleep(for: .milliseconds(600))
                guard gen == generation, case .listening = state else { return }
                state = .listening(preview: word)
            }
        }
    }

    func finish() {
        guard case .listening = state else { return }
        state = .processing
        let gen = generation
        Task {
            try? await Task.sleep(for: .seconds(1)) // 对应真实会话"继续采集约 1 秒尾音"
            guard gen == generation, state == .processing else { return }
            state = .finished(text: "")
            state = .idle
        }
    }

    func cancel() {
        guard state != .idle else { return }
        generation += 1
        state = .cancelled
        let gen = generation
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard gen == generation else { return }
            state = .idle
        }
    }
}
