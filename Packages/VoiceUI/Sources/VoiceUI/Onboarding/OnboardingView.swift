import SwiftUI

/// 首次引导的全部输入：要授权的几项权限的现状。模型随安装包自带（D25），引导里没有模型这一步。
public struct OnboardingState: Equatable, Sendable {
    /// 各项权限的现状，按显示顺序。
    public var permissions: [PermissionItem]
    /// 页脚那句话里的动作，如"连按两次右 ⌘"。可用 `HotkeyDisplay.instruction` 得到；没有快捷键时为 nil。
    public var hotkeyInstruction: String?

    public init(permissions: [PermissionItem], hotkeyInstruction: String?) {
        self.permissions = permissions
        self.hotkeyInstruction = hotkeyInstruction
    }

    /// 旧写法：带模型准备情况。模型随安装包自带，`model` 会被忽略。
    @available(*, deprecated, message: "模型随安装包自带，引导里没有模型这一步（D25）。改用 init(permissions:hotkeyInstruction:)")
    public init(permissions: [PermissionItem], model _: OnboardingModelStatus, hotkeyInstruction: String?) {
        self.init(permissions: permissions, hotkeyInstruction: hotkeyInstruction)
    }

    /// 必需的权限（麦克风、辅助功能）都给了才能继续。输入监控可选。
    public var canContinue: Bool {
        permissions.allSatisfy { !$0.kind.isRequired || $0.state == .granted }
    }

    /// 全部都给了（含可选项）。
    public var isComplete: Bool {
        permissions.allSatisfy { $0.state == .granted }
    }
}

/// 不再使用：引导里没有模型这一步（D25）。留着只为 App 现有的代码能编译。
@available(*, deprecated, message: "模型随安装包自带，引导里没有模型这一步（D25）")
public struct OnboardingModelStatus: Equatable, Sendable {
    public var name: String
    public var phase: Phase

    public enum Phase: Equatable, Sendable {
        case waiting(totalBytes: Int64)
        case preparing(doneBytes: Int64, totalBytes: Int64)
        case ready
        case failed
    }

    public init(name: String, phase: Phase) {
        self.name = name
        self.phase = phase
    }
}

/// 首次引导的回调。
@MainActor
public struct OnboardingActions {
    /// 请求某项权限：还没问过的直接问，被拒绝过的由 App 打开对应的系统设置页。
    public var requestPermission: (PermissionKind) -> Void
    /// "稍后"：先关掉，之后可从设置里再打开。
    public var later: () -> Void
    /// "继续 / 开始使用"。
    public var finish: () -> Void

    public init(requestPermission: @escaping (PermissionKind) -> Void = { _ in },
                later: @escaping () -> Void = {},
                finish: @escaping () -> Void = {})
    {
        self.requestPermission = requestPermission
        self.later = later
        self.finish = finish
    }

    /// 旧写法：带"准备模型"回调。模型随安装包自带，`prepareModel` 会被忽略。
    @available(*, deprecated, message: "模型随安装包自带，引导里没有模型这一步（D25）。去掉 prepareModel 参数")
    public init(requestPermission: @escaping (PermissionKind) -> Void = { _ in },
                prepareModel _: @escaping () -> Void,
                later: @escaping () -> Void = {},
                finish: @escaping () -> Void = {})
    {
        self.init(requestPermission: requestPermission, later: later, finish: finish)
    }
}

/// 首次引导：一页列出要授权的权限，每项就地给出状态和按钮；必需项完成前"继续"不可点。
public struct OnboardingView: View {
    private let state: OnboardingState
    private let actions: OnboardingActions

    public init(state: OnboardingState, actions: OnboardingActions) {
        self.state = state
        self.actions = actions
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                AppIconArt(size: 64).padding(.bottom, 8)
                Text(Strings.Onboarding.title).font(.system(size: 20, weight: .semibold)).foregroundStyle(Palette.ink)
                Text(Strings.Onboarding.subtitle).font(.system(size: 13)).foregroundStyle(Palette.ink2)
            }
            .padding(.top, 8)
            .padding(.bottom, 20)

            VStack(spacing: 0) {
                ForEach(Array(state.permissions.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { rowDivider }
                    PermissionRow(item: item) { actions.requestPermission(item.kind) }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 60)
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(Palette.ink)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.separator, lineWidth: 0.5))
            .animation(.easeOut(duration: 0.2), value: state)

            HStack(spacing: 8) {
                if let instruction = state.hotkeyInstruction {
                    Text(Strings.Onboarding.footerHint(hotkey: instruction))
                        .font(.system(size: 12.5))
                        .foregroundStyle(Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button(Strings.Onboarding.later, action: actions.later)
                    .controlSize(.large)
                Button(state.isComplete ? Strings.Onboarding.done : Strings.Onboarding.next, action: actions.finish)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!state.canContinue)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 18)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 22)
        .frame(width: 560)
        .tint(Palette.accent)
    }

    private var rowDivider: some View {
        Rectangle().fill(Palette.separator).frame(height: 1).padding(.leading, 56)
    }
}

// MARK: - 预览

/// 预览和演示用的假数据。
public enum OnboardingSamples {
    /// 样张里的那一刻：麦克风已允许，辅助功能被拒绝过，输入监控还没问。
    public static let inProgress = OnboardingState(
        permissions: [
            PermissionItem(kind: .microphone, state: .granted),
            PermissionItem(kind: .accessibility, state: .denied),
            PermissionItem(kind: .inputMonitoring, state: .notDetermined),
        ],
        hotkeyInstruction: HotkeyDisplay.instruction(.default)
    )

    public static let fresh = OnboardingState(
        permissions: PermissionKind.allCases.map { PermissionItem(kind: $0, state: .notDetermined) },
        hotkeyInstruction: HotkeyDisplay.instruction(.default)
    )

    public static let complete = OnboardingState(
        permissions: PermissionKind.allCases.map { PermissionItem(kind: $0, state: .granted) },
        hotkeyInstruction: HotkeyDisplay.instruction(.default)
    )
}

#Preview("首次引导 · 进行中") {
    OnboardingView(state: OnboardingSamples.inProgress, actions: OnboardingActions())
}

#Preview("首次引导 · 刚打开") {
    OnboardingView(state: OnboardingSamples.fresh, actions: OnboardingActions())
}

#Preview("首次引导 · 全部就绪") {
    OnboardingView(state: OnboardingSamples.complete, actions: OnboardingActions())
}
