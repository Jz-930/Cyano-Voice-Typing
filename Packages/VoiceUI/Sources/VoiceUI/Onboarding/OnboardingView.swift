import SwiftUI

/// 首次引导的全部输入：要准备的几样东西各自的现状。
public struct OnboardingState: Equatable, Sendable {
    /// 各项权限的现状，按显示顺序。
    public var permissions: [PermissionItem]
    public var model: OnboardingModelStatus
    /// 页脚那句话里的动作，如"连按两次右 ⌘"。可用 `HotkeyDisplay.instruction` 得到；没有快捷键时为 nil。
    public var hotkeyInstruction: String?

    public init(permissions: [PermissionItem], model: OnboardingModelStatus, hotkeyInstruction: String?) {
        self.permissions = permissions
        self.model = model
        self.hotkeyInstruction = hotkeyInstruction
    }

    /// 必需项（麦克风、辅助功能、模型）都好了才能继续。输入监控可选。
    public var canContinue: Bool {
        model.isReady && permissions.allSatisfy { !$0.kind.isRequired || $0.state == .granted }
    }

    /// 全部都好了（含可选项）。
    public var isComplete: Bool {
        model.isReady && permissions.allSatisfy { $0.state == .granted }
    }
}

/// 识别模型的准备情况。
public struct OnboardingModelStatus: Equatable, Sendable {
    /// 模型名，如"千问 1.7B"。
    public var name: String
    public var phase: Phase

    public enum Phase: Equatable, Sendable {
        /// 还没开始；`totalBytes` 是要准备的大小。
        case waiting(totalBytes: Int64)
        /// 正在准备（复制或下载）。
        case preparing(doneBytes: Int64, totalBytes: Int64)
        case ready
        case failed
    }

    public init(name: String, phase: Phase) {
        self.name = name
        self.phase = phase
    }

    public var isReady: Bool { phase == .ready }

    /// 模型那一行的小字。
    public var detail: String {
        switch phase {
        case let .waiting(total): return Strings.Onboarding.modelWaiting(name: name, size: ByteText.string(total))
        case let .preparing(done, total):
            let text = ByteText.progress(done: done, total: total)
            return Strings.Onboarding.modelPreparing(name: name, done: text.done, total: text.total)
        case .ready: return Strings.Onboarding.modelReady(name: name)
        case .failed: return Strings.Onboarding.modelFailed(name: name)
        }
    }

    /// 进度 0…1；不在准备中时为 nil。
    public var fraction: Double? {
        if case let .preparing(done, total) = phase, total > 0 { return min(max(Double(done) / Double(total), 0), 1) }
        return nil
    }
}

/// 首次引导的回调。
@MainActor
public struct OnboardingActions {
    /// 请求某项权限：还没问过的直接问，被拒绝过的由 App 打开对应的系统设置页。
    public var requestPermission: (PermissionKind) -> Void
    /// 开始（或重试）准备模型。
    public var prepareModel: () -> Void
    /// "稍后"：先关掉，之后可从设置里再打开。
    public var later: () -> Void
    /// "继续 / 开始使用"。
    public var finish: () -> Void

    public init(requestPermission: @escaping (PermissionKind) -> Void = { _ in },
                prepareModel: @escaping () -> Void = {},
                later: @escaping () -> Void = {},
                finish: @escaping () -> Void = {})
    {
        self.requestPermission = requestPermission
        self.prepareModel = prepareModel
        self.later = later
        self.finish = finish
    }
}

/// 首次引导：一页列出要准备的东西，每项就地给出状态和按钮；必需项完成前"继续"不可点。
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
                if !state.permissions.isEmpty { rowDivider }
                modelRow
                    .padding(.horizontal, 14)
                    .frame(minHeight: 60)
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

    private var modelRow: some View {
        HStack(spacing: 12) {
            StepIcon(symbolName: "cube")
            TitledNote(title: Strings.Onboarding.model, note: state.model.detail)
                .monospacedDigit()
            Spacer(minLength: 8)
            switch state.model.phase {
            case .ready:
                CheckTag(text: Strings.Settings.modelReady)
            case .preparing:
                ProgressView(value: state.model.fraction ?? 0)
                    .frame(width: 110)
                    .animation(.easeOut(duration: 0.3), value: state.model.fraction)
            case .waiting:
                Button(Strings.Settings.download, action: actions.prepareModel)
            case .failed:
                Button(Strings.HUD.retry, action: actions.prepareModel)
            }
        }
    }
}

// MARK: - 预览

/// 预览和演示用的假数据。
public enum OnboardingSamples {
    /// 样张里的那一刻：麦克风已允许，辅助功能待授权，模型准备到一半。
    public static let inProgress = OnboardingState(
        permissions: [
            PermissionItem(kind: .microphone, state: .granted),
            PermissionItem(kind: .accessibility, state: .denied),
            PermissionItem(kind: .inputMonitoring, state: .notDetermined),
        ],
        model: OnboardingModelStatus(name: "千问 1.7B", phase: .preparing(doneBytes: 1_100_000_000, totalBytes: 2_300_000_000)),
        hotkeyInstruction: HotkeyDisplay.instruction(.default)
    )

    public static let fresh = OnboardingState(
        permissions: PermissionKind.allCases.map { PermissionItem(kind: $0, state: .notDetermined) },
        model: OnboardingModelStatus(name: "千问 1.7B", phase: .waiting(totalBytes: 2_300_000_000)),
        hotkeyInstruction: HotkeyDisplay.instruction(.default)
    )

    public static let complete = OnboardingState(
        permissions: PermissionKind.allCases.map { PermissionItem(kind: $0, state: .granted) },
        model: OnboardingModelStatus(name: "千问 1.7B", phase: .ready),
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
