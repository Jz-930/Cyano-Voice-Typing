import Foundation

// 设置窗口的输入输出。三样东西分开：
// - `SettingsValues`：用户能改的选项。界面通过 `Binding` 改它，App 负责存和生效；
// - `SettingsStatus`：只读的运行时情况（模型状态、设备列表、权限、电平）；
// - `SettingsActions`：不是"改一个值"的动作（去授权、打开引导、打开链接）。
// 本包不直接读写设置存储。

/// 浮窗位置的用户偏好（D17）。只有两种：跟随光标，或固定在屏幕底部。
public enum HUDPositionPreference: String, CaseIterable, Identifiable, Codable, Sendable {
    /// 跟随文字光标；拿不到光标位置时退到屏幕底部。默认。
    case followCaret
    /// 固定在屏幕底部正中、程序坞上方。
    case aboveDock

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .followCaret: Strings.Settings.positionCaret
        case .aboveDock: Strings.Settings.positionDock
        }
    }

    public var note: String {
        switch self {
        case .followCaret: Strings.Settings.positionCaretNote
        case .aboveDock: Strings.Settings.positionDockNote
        }
    }

    /// 这个偏好下，浮窗实际怎么摆。`caretAvailable` 表示这一次有没有拿到光标位置；
    /// `caretFitsBelow` 表示光标下方放不放得下（见 `HUDLayout.placement`）。
    public func placement(caretAvailable: Bool, caretFitsBelow: Bool = true) -> HUDPlacement {
        switch self {
        case .followCaret:
            guard caretAvailable else { return .aboveDock }
            return caretFitsBelow ? .caretBelow : .caretAbove
        case .aboveDock: return .aboveDock
        }
    }
}

/// 模型闲置多久后从内存释放。用的时候加载、不用的时候释放；释放后下次按快捷键自动重新加载。
public enum ModelIdleRelease: String, CaseIterable, Identifiable, Codable, Sendable {
    case seconds30, minute1, minutes5, minutes15, hour1, never

    public var id: String { rawValue }

    /// 默认 30 秒：重新加载只要约半秒，没必要长时间占着内存。
    public static let `default` = ModelIdleRelease.seconds30

    /// 闲置多少秒后释放；"从不"为 nil。
    public var seconds: Double? {
        switch self {
        case .seconds30: 30
        case .minute1: 60
        case .minutes5: 300
        case .minutes15: 900
        case .hour1: 3600
        case .never: nil
        }
    }

    public var title: String {
        switch self {
        case .seconds30: Strings.Settings.idle30Seconds
        case .minute1: Strings.Settings.idle1Minute
        case .minutes5: Strings.Settings.idle5Minutes
        case .minutes15: Strings.Settings.idle15Minutes
        case .hour1: Strings.Settings.idle1Hour
        case .never: Strings.Settings.idleNever
        }
    }
}

/// 标点处理方式。
public enum PunctuationStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case keep, fullWidth, halfWidth
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .keep: Strings.Settings.punctuationKeep
        case .fullWidth: Strings.Settings.punctuationFullWidth
        case .halfWidth: Strings.Settings.punctuationHalfWidth
        }
    }
}

/// 替换词表里的一条。
public struct ReplacementRule: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var from: String
    public var to: String

    public init(id: UUID = UUID(), from: String = "", to: String = "") {
        self.id = id
        self.from = from
        self.to = to
    }
}

/// 文本后处理的选项。预览和最终结果走同一套规则，对所有引擎一致（规则本身在核心线）。
public struct TextProcessingSettings: Equatable, Codable, Sendable {
    public var removeFillers: Bool
    public var removeRepeats: Bool
    public var punctuation: PunctuationStyle
    public var dropTrailingPeriod: Bool
    public var replacements: [ReplacementRule]

    public init(removeFillers: Bool = true, removeRepeats: Bool = true, punctuation: PunctuationStyle = .keep,
                dropTrailingPeriod: Bool = false, replacements: [ReplacementRule] = [])
    {
        self.removeFillers = removeFillers
        self.removeRepeats = removeRepeats
        self.punctuation = punctuation
        self.dropTrailingPeriod = dropTrailingPeriod
        self.replacements = replacements
    }
}

/// 用户能改的全部选项。
public struct SettingsValues: Equatable, Sendable {
    // 通用
    public var hudPosition: HUDPositionPreference
    public var temporaryClipboardOnly: Bool
    public var launchAtLogin: Bool
    // 识别与输入
    public var selectedEngineID: String
    /// 模型闲置多久后释放内存。
    public var modelIdleRelease: ModelIdleRelease
    /// 省电模式：录音时不出预览（只显示收音情况），说完后一次出字。新安装默认关。和菜单里的开关是同一个值。
    public var powerSaving: Bool
    public var hotkeys: HotkeySettings
    /// nil 表示跟随系统默认输入设备。
    public var microphoneID: String?
    // 文本处理
    public var text: TextProcessingSettings

    public init(hudPosition: HUDPositionPreference = .followCaret,
                temporaryClipboardOnly: Bool = false,
                launchAtLogin: Bool = false,
                selectedEngineID: String = "",
                modelIdleRelease: ModelIdleRelease = .default,
                hotkeys: HotkeySettings = .default,
                microphoneID: String? = nil,
                text: TextProcessingSettings = TextProcessingSettings(),
                powerSaving: Bool = false)
    {
        self.powerSaving = powerSaving
        self.hudPosition = hudPosition
        self.temporaryClipboardOnly = temporaryClipboardOnly
        self.launchAtLogin = launchAtLogin
        self.selectedEngineID = selectedEngineID
        self.modelIdleRelease = modelIdleRelease
        self.hotkeys = hotkeys
        self.microphoneID = microphoneID
        self.text = text
    }
}

/// 只读的运行时情况。
public struct SettingsStatus: Equatable, Sendable {
    public var engines: [EngineOption]
    public var microphones: [MicrophoneOption]
    public var systemDefaultMicrophoneName: String
    /// 当前输入电平 0…1（只在"识别与输入"页显示时需要更新）。
    public var inputLevel: Double
    public var inputMeterEnabled: Bool
    public var inputTestIssue: String?
    public var permissions: [PermissionItem]
    public var appVersion: String
    public var loginItemIssue: String?
    public var loginItemBusy: Bool
    public var resetIssue: String?
    /// 快捷键现在为什么不能用（被系统占用、组合无效、缺权限只能退回组合键等），一句话；能用时为 nil。
    /// 显示在设置"快捷键"分组里，紧挨着当前快捷键。三种方式全关时界面自己会提示，不用传。
    public var hotkeyIssue: String?
    /// "关于 › 第三方声明"的内容：模型和依赖库的名称、来源、许可证。这是界面上唯一出现模型名字的地方。
    public var thirdPartyNotices: [ThirdPartyNotice]

    public init(engines: [EngineOption] = [], microphones: [MicrophoneOption] = [], systemDefaultMicrophoneName: String = "",
                inputLevel: Double = 0, inputMeterEnabled: Bool = false, inputTestIssue: String? = nil,
                permissions: [PermissionItem] = [], appVersion: String = "",
                loginItemIssue: String? = nil, loginItemBusy: Bool = false, resetIssue: String? = nil,
                hotkeyIssue: String? = nil, thirdPartyNotices: [ThirdPartyNotice] = [])
    {
        self.engines = engines
        self.microphones = microphones
        self.systemDefaultMicrophoneName = systemDefaultMicrophoneName
        self.inputLevel = inputLevel
        self.inputMeterEnabled = inputMeterEnabled
        self.inputTestIssue = inputTestIssue
        self.permissions = permissions
        self.appVersion = appVersion
        self.loginItemIssue = loginItemIssue
        self.loginItemBusy = loginItemBusy
        self.resetIssue = resetIssue
        self.hotkeyIssue = hotkeyIssue
        self.thirdPartyNotices = thirdPartyNotices
    }

    public func state(of kind: PermissionKind) -> PermissionState? {
        permissions.first { $0.kind == kind }?.state
    }

    /// 连按 / 长按要的"输入监控"有没有给。列表里没有这一项时当作已给，不显示警告。
    public var hasInputMonitoring: Bool { (state(of: .inputMonitoring) ?? .granted) == .granted }
}

/// 设置里能点开的外部链接。
public enum SettingsLink: Sendable {
    case website

}

/// 设置窗口的回调。
@MainActor
public struct SettingsActions {
    /// 请求某项权限：还没问过的直接问，被拒绝过的由 App 打开对应的系统设置页。
    public var requestPermission: (PermissionKind) -> Void
    public var setInputMeter: (Bool) -> Void
    public var setShortcutCapture: (Bool) -> Bool
    public var resetData: () -> Void
    public var showOnboarding: () -> Void
    public var open: (SettingsLink) -> Void

    public init(requestPermission: @escaping (PermissionKind) -> Void = { _ in },
                setInputMeter: @escaping (Bool) -> Void = { _ in },
                setShortcutCapture: @escaping (Bool) -> Bool = { _ in true },
                resetData: @escaping () -> Void = {},
                showOnboarding: @escaping () -> Void = {},
                open: @escaping (SettingsLink) -> Void = { _ in })
    {
        self.requestPermission = requestPermission
        self.setInputMeter = setInputMeter
        self.setShortcutCapture = setShortcutCapture
        self.resetData = resetData
        self.showOnboarding = showOnboarding
        self.open = open
    }

}

/// 设置窗口的页。
public enum SettingsPage: String, CaseIterable, Identifiable, Sendable {
    case general, recognition, text, permissions, about
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .general: Strings.Settings.general
        case .recognition: Strings.Settings.recognition
        case .text: Strings.Settings.text
        case .permissions: Strings.Settings.permissions
        case .about: Strings.Settings.about
        }
    }

    public var symbolName: String {
        switch self {
        case .general: "gearshape"
        case .recognition: "waveform"
        case .text: "character.cursor.ibeam"
        case .permissions: "hand.raised"
        case .about: "info.circle"
        }
    }
}

/// 预览和演示用的假数据。
public enum SettingsSamples {
    public static let values = SettingsValues(
        selectedEngineID: "full",
        text: TextProcessingSettings(replacements: [
            ReplacementRule(from: "赛亚诺", to: "Cyano"),
            ReplacementRule(from: "苹果", to: "Apple"),
        ])
    )

    /// 假的第三方声明。正式内容由 App 按实际打包的模型和库给出。
    public static let notices = [
        ThirdPartyNotice(name: "示例语音识别模型", source: "https://example.com/model\nCopyright 2025 示例作者",
                         license: "Apache License 2.0",
                         text: "Licensed under the Apache License, Version 2.0 (the \"License\"); you may not use this file except in compliance with the License. You may obtain a copy of the License at\n\n    http://www.apache.org/licenses/LICENSE-2.0\n\nUnless required by applicable law or agreed to in writing, software distributed under the License is distributed on an \"AS IS\" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied."),
        ThirdPartyNotice(name: "示例开源库", source: "https://example.com/library", license: "MIT License",
                         text: "Permission is hereby granted, free of charge, to any person obtaining a copy of this software …"),
    ]

    public static let status = SettingsStatus(
        engines: [
            EngineOption(id: "full", tier: .full, state: .ready, sizeLabel: "2.3 GB", memoryBytes: 2_100_000_000),
            EngineOption(id: "light", tier: .light, state: .downloaded, sizeLabel: "1.0 GB"),
        ],
        microphones: MenuBarSamples.microphones,
        systemDefaultMicrophoneName: "MacBook Pro 麦克风",
        inputLevel: 0.45,
        permissions: [
            PermissionItem(kind: .microphone, state: .granted),
            PermissionItem(kind: .accessibility, state: .granted),
            PermissionItem(kind: .inputMonitoring, state: .denied),
        ],
        appVersion: "0.1.0",
        thirdPartyNotices: notices
    )

    /// 同上，但当前模型闲置后已从内存释放。
    public static let released: SettingsStatus = {
        var s = status
        s.engines[0].state = .released
        s.engines[0].memoryBytes = nil
        return s
    }()

    /// 同上，但快捷键不可用（App 传来的原因）。
    public static let hotkeyBroken: SettingsStatus = {
        var s = status
        s.hotkeyIssue = "“⌥ Space”不可用：已被系统或其他应用占用。仍使用 右 ⌘ ×2"
        return s
    }()
}
