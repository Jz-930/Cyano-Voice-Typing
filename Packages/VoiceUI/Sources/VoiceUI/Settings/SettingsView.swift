import SwiftUI

/// 设置窗口：系统设置式的侧栏加分组表单。五页：通用、识别与输入、文本处理、权限、关于。
///
/// 用法：`SettingsView(values: $values, status: status, actions: actions)`。
/// `values` 改了由 App 负责保存和生效；`status` 由 App 随运行情况更新。
public struct SettingsView: View {
    @Binding private var values: SettingsValues
    private let status: SettingsStatus
    private let actions: SettingsActions
    @State private var page: SettingsPage?
    private let opensThirdPartyNotices: Bool

    /// - Parameter opensThirdPartyNotices: 打开时直接进"关于 › 第三方声明"（比如 App 菜单里有一项"第三方声明"）。
    public init(values: Binding<SettingsValues>, status: SettingsStatus, actions: SettingsActions,
                initialPage: SettingsPage = .recognition, opensThirdPartyNotices: Bool = false)
    {
        _values = values
        self.status = status
        self.actions = actions
        self.opensThirdPartyNotices = opensThirdPartyNotices
        _page = State(initialValue: opensThirdPartyNotices ? .about : initialPage)
    }

    public var body: some View {
        // 侧栏固定显示，不可收起：不给系统的侧栏开关按钮。
        NavigationSplitView(columnVisibility: .constant(.all)) {
            // 不用系统的列表选中态（它跟系统强调色走，会是一整条彩色）：
            // 选中行是灰底，只有图标小方块用墨绿点一下。
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(SettingsPage.allCases) { item in
                        SidebarRow(page: item, isSelected: (page ?? .recognition) == item) { page = item }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 6)
            }
            .navigationSplitViewColumnWidth(196)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch page ?? .recognition {
                case .general: GeneralPage(values: $values, status: status, actions: actions)
                case .recognition: RecognitionPage(values: $values, status: status, actions: actions)
                case .text: TextPage(text: $values.text)
                case .permissions: PermissionsPage(status: status, actions: actions)
                case .about: AboutPage(status: status, actions: actions, showingNotices: opensThirdPartyNotices)
                }
            }
            .formStyle(.grouped)
            .navigationTitle((page ?? .recognition).title)
        }
        .tint(Palette.accent)
        .frame(width: 740, height: 560)
    }
}

/// 侧栏的一行。
private struct SidebarRow: View {
    let page: SettingsPage
    let isSelected: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 8) {
                Image(systemName: page.symbolName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? Palette.onAccent : Palette.ink2)
                    .frame(width: 22, height: 22)
                    .background(isSelected ? Palette.accent : Palette.controlStrong, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(page.title)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(isSelected ? Palette.controlStrong : hovering ? Palette.control : .clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - 通用

private struct GeneralPage: View {
    @Binding var values: SettingsValues
    let status: SettingsStatus
    let actions: SettingsActions
    @State private var confirmingReset = false

    var body: some View {
        Form {
            Section(Strings.Settings.hudPosition) {
                ForEach(HUDPositionPreference.allCases) { option in
                    Button {
                        values.hudPosition = option
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            RadioMark(isOn: values.hudPosition == option).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                            TitledNote(title: option.title, note: option.note)
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(values.hudPosition == option ? .isSelected : [])
                }
            }
            Section(Strings.Settings.delivery) {
                Toggle(isOn: $values.temporaryClipboardOnly) {
                    TitledNote(title: Strings.Settings.temporaryClipboardOnly, note: Strings.Settings.temporaryClipboardNote)
                }
            }
            Section(Strings.Settings.startup) {
                Toggle(Strings.Settings.launchAtLogin, isOn: $values.launchAtLogin)
                    .disabled(status.loginItemBusy)
                if let issue = status.loginItemIssue { HotkeyProblemRow(text: issue) }
            }
            Section {
                Button(Strings.Settings.resetData, role: .destructive) { confirmingReset = true }
                if let issue = status.resetIssue { HotkeyProblemRow(text: issue) }
            }
        }
        .confirmationDialog(Strings.Settings.resetData, isPresented: $confirmingReset) {
            Button(Strings.Settings.resetData, role: .destructive, action: actions.resetData)
            Button(Strings.Settings.cancel, role: .cancel) {}
        } message: {
            Text(Strings.Settings.resetDataNote)
        }
    }
}

// MARK: - 识别与输入

private struct RecognitionPage: View {
    @Binding var values: SettingsValues
    let status: SettingsStatus
    let actions: SettingsActions
    /// 正在编辑哪一种触发方式。
    @State private var mode: HotkeyTriggerMode = .multiTap

    var body: some View {
        Form {
            Section(Strings.Settings.engine) {
                ForEach(status.engines) { engine in
                    EngineRow(engine: engine, isSelected: values.selectedEngineID == engine.id) {
                        values.selectedEngineID = engine.id
                    }
                }
                // 用的时候加载、不用的时候释放：闲置多久后把模型从内存里放掉。
                Picker(selection: $values.modelIdleRelease) {
                    ForEach(ModelIdleRelease.allCases) { Text($0.title).tag($0) }
                } label: {
                    TitledNote(title: Strings.Settings.idleRelease, note: Strings.Settings.idleReleaseNote)
                }
                // 省电模式：和菜单里的开关是同一个值。
                Toggle(isOn: $values.powerSaving) {
                    TitledNote(title: Strings.Settings.powerSaving, note: Strings.Settings.powerSavingNote)
                }
            }
            hotkeySection
            Section {
                Picker(Strings.Settings.inputDevice, selection: $values.microphoneID) {
                    Text(Strings.Settings.systemDefault(status.systemDefaultMicrophoneName)).tag(String?.none)
                    ForEach(status.microphones) { Text($0.name).tag(String?.some($0.id)) }
                    if let selected = values.microphoneID, !status.microphones.contains(where: { $0.id == selected }) {
                        Text(Strings.Settings.unavailableMicrophone).tag(String?.some(selected))
                    }
                }
                LabeledContent(Strings.Settings.inputLevel) { LevelMeter(level: status.inputLevel) }
                Toggle(Strings.Settings.checkInputLevel,
                       isOn: Binding(get: { status.inputMeterEnabled }, set: actions.setInputMeter))
                if let issue = status.inputTestIssue { HotkeyProblemRow(text: issue) }
            } header: {
                Text(Strings.Settings.microphone)
            } footer: {
                Text(Strings.Settings.microphonePrivacyNote).font(Typography.caption).foregroundStyle(Palette.ink3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onDisappear { actions.setInputMeter(false) }
    }

    private var hotkeySection: some View {
        Section {
            LabeledContent(Strings.Settings.hotkeyToggle) {
                HStack(spacing: 6) {
                    let hotkeys = values.hotkeys
                    if hotkeys.multiTap.isEnabled { KeycapChip(parts: HotkeyDisplay.parts(hotkeys.multiTap), large: true) }
                    if hotkeys.combo.isEnabled { KeycapChip(parts: HotkeyDisplay.parts(hotkeys.combo), large: true) }
                    if hotkeys.hold.isEnabled { KeycapChip(parts: HotkeyDisplay.parts(hotkeys.hold), large: true) }
                    if HotkeyDisplay.enabledLabels(hotkeys).isEmpty {
                        Text(Strings.Hotkey.none).foregroundStyle(Palette.ink3)
                    }
                }
                .animation(.easeOut(duration: 0.18), value: values.hotkeys)
            }
            // 快捷键用不了时，原因紧挨着当前快捷键显示（不放在分组底下，免得看不到）。
            ForEach(HotkeyDisplay.problems(settings: values.hotkeys, issue: status.hotkeyIssue), id: \.self) { problem in
                HotkeyProblemRow(text: problem)
            }
            if (values.hotkeys.multiTap.isEnabled && values.hotkeys.multiTap.key == .function)
                || (values.hotkeys.hold.isEnabled && values.hotkeys.hold.key == .function) {
                Text(Strings.Hotkey.fnSystemAction).font(Typography.caption).foregroundStyle(Palette.ink2)
            }
            Picker(Strings.Settings.triggerMode, selection: $mode) {
                ForEach(HotkeyTriggerMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            switch mode {
            case .multiTap:
                Toggle(Strings.Settings.enabled, isOn: $values.hotkeys.multiTap.isEnabled)
                keyPicker($values.hotkeys.multiTap.key).disabled(!values.hotkeys.multiTap.isEnabled)
                Picker(Strings.Settings.tapCount, selection: $values.hotkeys.multiTap.count) {
                    Text(Strings.Hotkey.twice).tag(2)
                    Text(Strings.Hotkey.thrice).tag(3)
                }
                .pickerStyle(.segmented)
                .disabled(!values.hotkeys.multiTap.isEnabled)
            case .combo:
                Toggle(Strings.Settings.enabled, isOn: $values.hotkeys.combo.isEnabled)
                LabeledContent {
                    ComboRecorder(combo: $values.hotkeys.combo, setCapture: actions.setShortcutCapture)
                } label: {
                    TitledNote(title: Strings.Settings.combo, note: Strings.Hotkey.recorderIdle)
                }
                .disabled(!values.hotkeys.combo.isEnabled)
            case .hold:
                Toggle(Strings.Settings.enabled, isOn: $values.hotkeys.hold.isEnabled)
                keyPicker($values.hotkeys.hold.key).disabled(!values.hotkeys.hold.isEnabled)
                Picker(Strings.Settings.holdDuration, selection: $values.hotkeys.hold.minimumDuration) {
                    ForEach(HoldHotkey.durationChoices, id: \.self) {
                        Text(Strings.Hotkey.seconds(HotkeyDisplay.secondsText($0))).tag($0)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!values.hotkeys.hold.isEnabled)
            }
        } header: {
            Text(Strings.Settings.hotkey)
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(HotkeyDisplay.hint(for: mode, settings: values.hotkeys))
                if mode != .combo, !status.hasInputMonitoring {
                    Label(Strings.Hotkey.needsInputMonitoring, systemImage: "exclamationmark.circle")
                        .foregroundStyle(Palette.ink)
                }
            }
            .font(Typography.caption)
            .foregroundStyle(Palette.ink2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func keyPicker(_ selection: Binding<ModifierKeyChoice>) -> some View {
        Picker(selection: selection) {
            ForEach(ModifierKeyChoice.allCases) { Text($0.menuLabel).tag($0) }
        } label: {
            TitledNote(title: Strings.Settings.key, note: Strings.Settings.keyNote)
        }
    }
}

/// 快捷键不可用的原因：一行带感叹号的字。不上色，靠图标和正文色区分。
private struct HotkeyProblemRow: View {
    let text: String

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(Palette.ink)
        }
        .font(.system(size: 12))
        .foregroundStyle(Palette.ink)
        .accessibilityElement(children: .combine)
    }
}

/// 一个引擎一行：单选、名称说明、右边是真实状态（已加载 / 已释放 / 未加载 / 加载中 / 失败）。
private struct EngineRow: View {
    let engine: EngineOption
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: select) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    RadioMark(isOn: isSelected).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                    TitledNote(title: engine.title, note: note)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!engine.state.isAvailable)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            trailing
        }
    }

    private var note: String {
        if case let .failed(message) = engine.state { return Strings.Engine.loadFailed(message) }
        return engine.detail
    }

    @ViewBuilder
    private var trailing: some View {
        switch engine.state {
        case .ready:
            VStack(alignment: .trailing, spacing: 2) {
                CheckTag(text: Strings.Settings.modelLoaded)
                if let memory = engine.memoryLabel {
                    Text(memory).font(Typography.caption).monospacedDigit().foregroundStyle(Palette.ink2).fixedSize()
                }
            }
        case .released:
            stateText(Strings.Settings.modelReleased, note: Strings.Settings.modelReleasedNote)
        case .downloaded:
            stateText(Strings.Engine.notLoaded, note: Strings.Engine.notLoadedNote)
        case let .loading(progress):
            HStack(spacing: 8) {
                Text(Strings.Settings.modelLoading).font(.system(size: 12)).foregroundStyle(Palette.ink2)
                ProgressView(value: progress).frame(width: 70)
            }
        case .notDownloaded:
            Text(Strings.Engine.notInstalled).font(.system(size: 12)).foregroundStyle(Palette.ink3)
        case .failed:
            EmptyView() // 原因已在左边的小字里
        }
    }

    private func stateText(_ title: String, note: String) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(title).font(.system(size: 12)).foregroundStyle(Palette.ink2)
            Text(note).font(Typography.caption).foregroundStyle(Palette.ink3).fixedSize()
        }
    }
}

// MARK: - 文本处理

private struct TextPage: View {
    @Binding var text: TextProcessingSettings

    var body: some View {
        Form {
            Section(Strings.Settings.cleanup) {
                Toggle(isOn: $text.removeFillers) {
                    TitledNote(title: Strings.Settings.removeFillers, note: Strings.Settings.removeFillersNote)
                }
                Toggle(isOn: $text.removeRepeats) {
                    TitledNote(title: Strings.Settings.removeRepeats, note: Strings.Settings.removeRepeatsNote)
                }
            }
            Section(Strings.Settings.punctuation) {
                Picker(Strings.Settings.punctuation, selection: $text.punctuation) {
                    ForEach(PunctuationStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Toggle(Strings.Settings.trailingPeriod, isOn: $text.dropTrailingPeriod)
            }
            Section {
                if text.replacements.isEmpty {
                    Text(Strings.Settings.noReplacements).foregroundStyle(Palette.ink3)
                }
                ForEach($text.replacements) { $rule in
                    HStack(spacing: 8) {
                        TextField(Strings.Settings.replacementFrom, text: $rule.from)
                        Image(systemName: "arrow.right").font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.ink3)
                        TextField(Strings.Settings.replacementTo, text: $rule.to)
                        Button {
                            text.replacements.removeAll { $0.id == rule.id }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help(Strings.Settings.removeReplacement)
                        .accessibilityLabel(Strings.Settings.removeReplacement)
                    }
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                }
                Button {
                    text.replacements.append(ReplacementRule())
                } label: {
                    Label(Strings.Settings.addReplacement, systemImage: "plus")
                }
                .buttonStyle(.borderless)
            } header: {
                Text(Strings.Settings.replacements)
            } footer: {
                Text(Strings.Settings.replacementsNote).font(Typography.caption).foregroundStyle(Palette.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: - 权限

private struct PermissionsPage: View {
    let status: SettingsStatus
    let actions: SettingsActions

    var body: some View {
        Form {
            Section {
                ForEach(status.permissions) { item in
                    PermissionRow(item: item) { actions.requestPermission(item.kind) }
                }
            } footer: {
                Text(Strings.Settings.permissionsNote).font(Typography.caption).foregroundStyle(Palette.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                Button(Strings.Settings.showOnboarding, action: actions.showOnboarding)
            }
        }
    }
}

/// 一项权限一行：图标、名称和用途、右边是状态或按钮。设置和引导共用。
struct PermissionRow: View {
    let item: PermissionItem
    let request: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            StepIcon(symbolName: item.kind.symbolName)
            TitledNote(title: item.kind.title, note: item.kind.reason, tag: item.kind.isRequired ? nil : Strings.Permission.optional)
            Spacer(minLength: 8)
            switch item.state {
            case .granted:
                CheckTag(text: Strings.Settings.granted)
            case .notDetermined:
                Button(Strings.Settings.allow, action: request)
                    .buttonStyle(.borderedProminent)
            case .denied:
                Button(Strings.Settings.openSystemSettings, action: request)
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

/// 步骤图标：灰底圆角方块里一个线条图标。黑白灰，不上色。
struct StepIcon: View {
    let symbolName: String

    var body: some View {
        Image(systemName: symbolName)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Palette.ink)
            .frame(width: 30, height: 30)
            .background(Palette.controlStrong, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - 关于

private struct AboutPage: View {
    let status: SettingsStatus
    let actions: SettingsActions
    @State private var showingNotices: Bool

    init(status: SettingsStatus, actions: SettingsActions, showingNotices: Bool) {
        self.status = status
        self.actions = actions
        _showingNotices = State(initialValue: showingNotices)
    }

    var body: some View {
        // 第三方声明是关于页里的一个子页：点进去整页换成声明，顶上有返回。
        ZStack {
            if showingNotices {
                ThirdPartyNoticesPage(notices: status.thirdPartyNotices) { showingNotices = false }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                overview.transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.28), value: showingNotices)
    }

    private var overview: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    AppIconArt(size: 72).padding(.bottom, 6)
                    Text(Strings.Settings.appName).font(.system(size: 17, weight: .semibold))
                    Text(Strings.Settings.version(status.appVersion)).font(.system(size: 12)).foregroundStyle(Palette.ink2)
                    Text(Strings.Settings.tagline).font(.system(size: 12)).foregroundStyle(Palette.ink2)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            Section {
                Button {
                    showingNotices = true
                } label: {
                    HStack {
                        Text(Strings.Settings.thirdPartyNotices).foregroundStyle(Palette.ink)
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.ink3)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button(Strings.Settings.website) { actions.open(.website) }
            }
        }
    }
}

/// 第三方声明：可滚动的文本页，内容全部由 App 传入。文字可以选中复制。
struct ThirdPartyNoticesPage: View {
    let notices: [ThirdPartyNotice]
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Button(action: back) {
                    Label(Strings.Settings.about, systemImage: "chevron.left")
                        .font(.system(size: 13))
                }
                .buttonStyle(.borderless)
                .keyboardShortcut(.cancelAction)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(Strings.Settings.thirdPartyNotices).font(.system(size: 17, weight: .semibold))
                    Text(Strings.Settings.thirdPartyNoticesNote).font(.system(size: 12)).foregroundStyle(Palette.ink2)
                    if notices.isEmpty {
                        Text(Strings.Settings.noThirdPartyNotices).font(.system(size: 13)).foregroundStyle(Palette.ink3)
                            .padding(.top, 8)
                    }
                    ForEach(notices) { notice in
                        NoticeBlock(notice: notice)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
        }
    }
}

private struct NoticeBlock: View {
    let notice: ThirdPartyNotice

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(notice.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
            if let source = notice.source {
                Text(source).font(.system(size: 12)).foregroundStyle(Palette.ink2)
            }
            if !notice.license.isEmpty {
                Text(Strings.Settings.license(notice.license)).font(.system(size: 12)).foregroundStyle(Palette.ink2)
            }
            if let text = notice.text {
                Text(text)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Palette.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Palette.control, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(.top, 4)
    }
}

// MARK: - 预览

#Preview("设置 · 识别与输入") {
    @Previewable @State var values = SettingsSamples.values
    SettingsView(values: $values, status: SettingsSamples.status, actions: SettingsActions())
}

#Preview("设置 · 省电模式已打开") {
    @Previewable @State var values = { var v = SettingsSamples.values; v.powerSaving = true; return v }()
    SettingsView(values: $values, status: SettingsSamples.status, actions: SettingsActions())
}

#Preview("设置 · 快捷键不可用") {
    @Previewable @State var values = SettingsSamples.values
    SettingsView(values: $values, status: SettingsSamples.hotkeyBroken, actions: SettingsActions())
}

#Preview("设置 · 第三方声明") {
    ThirdPartyNoticesPage(notices: SettingsSamples.notices) {}
        .frame(width: 540, height: 520)
}

#Preview("设置 · 模型已释放") {
    @Previewable @State var values = SettingsSamples.values
    SettingsView(values: $values, status: SettingsSamples.released, actions: SettingsActions())
}

#Preview("设置 · 通用") {
    @Previewable @State var values = SettingsSamples.values
    SettingsView(values: $values, status: SettingsSamples.status, actions: SettingsActions(), initialPage: .general)
}

#Preview("设置 · 文本处理") {
    @Previewable @State var values = SettingsSamples.values
    SettingsView(values: $values, status: SettingsSamples.status, actions: SettingsActions(), initialPage: .text)
}

#Preview("设置 · 权限") {
    @Previewable @State var values = SettingsSamples.values
    SettingsView(values: $values, status: SettingsSamples.status, actions: SettingsActions(), initialPage: .permissions)
}

#Preview("设置 · 关于") {
    @Previewable @State var values = SettingsSamples.values
    SettingsView(values: $values, status: SettingsSamples.status, actions: SettingsActions(), initialPage: .about)
}
