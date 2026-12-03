import Observation
import SwiftUI

/// 浮窗的状态持有者。App 持有一个，往里 `update`；`HUDView` 观察它。
///
/// 它替 App 管两件和动效时长绑在一起的事：
/// - "已输入"停 600ms、"已复制"停 2.4 秒后自动收起（出错不自动收起）；
/// - 收起动画放完才报告"窗口可以撤了"，免得窗口先于动画消失。
@MainActor
@Observable
public final class HUDModel {
    public private(set) var state: HUDState
    public var actions: HUDActions
    /// 动效速度倍数。演示里放慢看衔接用；正式使用保持 1。
    public var motionScale: Double = 1
    /// 是否由本类负责"完成后自动收起"。App 想自己掌握时机可以关掉。
    public var autoDismiss = true
    /// 浮窗窗口现在是否需要留在屏幕上（从出现到收起动画放完）。
    public private(set) var isOnScreen: Bool
    /// `isOnScreen` 变化时调用：true 时显示窗口，false 时撤掉窗口。
    @ObservationIgnored public var onScreenChange: ((Bool) -> Void)?

    @ObservationIgnored private var generation = 0

    public init(state: HUDState = .hidden, actions: HUDActions = HUDActions()) {
        self.state = state
        self.actions = actions
        isOnScreen = HUDPresentation(state).isVisible
    }

    /// 换成新状态。只有音量变化时不打断已排好的自动收起。
    ///
    /// 省电：只有音量变了、而且变化在界面上看不出来（`HUDLevel` 的档位没变）时直接返回，
    /// 不改 `state`、不触发任何重绘。所以 `state.inputLevel` 是最近一次"显示出来的"音量，App 可以每块音频都传。
    public func update(_ new: HUDState) {
        if new.matchesIgnoringLevel(state), !HUDLevel.needsRedraw(from: state.inputLevel, to: new.inputLevel) { return }
        let before = HUDPresentation(state)
        let after = HUDPresentation(new)
        state = new
        guard before != after else { return }
        generation &+= 1
        let token = generation

        if after.isVisible {
            setOnScreen(true)
            if autoDismiss, let delay = after.autoDismissDelay {
                schedule(after: delay, token: token) { [weak self] in
                    self?.update { $0.phase = .hidden }
                }
            }
        } else if isOnScreen {
            schedule(after: HUDMotion.leave.duration + 0.05, token: token) { [weak self] in
                guard let self else { return }
                setOnScreen(false)
                actions.closed()
            }
        }
    }

    /// 就地改当前状态。
    public func update(_ mutate: (inout HUDState) -> Void) {
        var next = state
        mutate(&next)
        update(next)
    }

    private func setOnScreen(_ value: Bool) {
        guard isOnScreen != value else { return }
        isOnScreen = value
        onScreenChange?(value)
    }

    /// 等一段时间后执行；期间状态又变了（代次不同）就作废。
    private func schedule(after seconds: Double, token: Int, _ body: @escaping @MainActor () -> Void) {
        let scaled = seconds / max(motionScale, 0.01)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(scaled))
            guard let self, generation == token else { return }
            body()
        }
    }
}
