import Foundation

/// 菜单栏图标和下拉菜单的全部输入。
public struct MenuBarState: Equatable, Sendable {
    public var activity: MenuBarActivity
    /// "开始听写"旁边显示的快捷键写法，如"右 ⌘ ×2"；没有快捷键时为 nil。可用 `HotkeyDisplay.primaryLabel` 得到。
    public var hotkeyLabel: String?
    public var engines: [EngineOption]
    public var selectedEngineID: String?
    public var microphones: [MicrophoneOption]
    /// 选中的输入设备；nil 表示跟随系统默认。
    public var selectedMicrophoneID: String?
    /// 系统默认输入设备的名字，显示在"系统默认"后面。
    public var systemDefaultMicrophoneName: String?
    /// 省电模式开关的值（和设置里的 `SettingsValues.powerSaving` 是同一个设置）。
    public var powerSaving: Bool
    /// 正在进行的这次听写用的是不是省电模式；没有在听写（或正在处理）时为 nil。
    /// 和 `powerSaving` 不一样，说明录音途中改过开关：菜单里提示"下次听写生效"。
    public var sessionPowerSaving: Bool?

    public init(activity: MenuBarActivity = .idle,
                hotkeyLabel: String? = nil,
                engines: [EngineOption] = [],
                selectedEngineID: String? = nil,
                microphones: [MicrophoneOption] = [],
                selectedMicrophoneID: String? = nil,
                systemDefaultMicrophoneName: String? = nil,
                powerSaving: Bool = false,
                sessionPowerSaving: Bool? = nil)
    {
        self.powerSaving = powerSaving
        self.sessionPowerSaving = sessionPowerSaving
        self.activity = activity
        self.hotkeyLabel = hotkeyLabel
        self.engines = engines
        self.selectedEngineID = selectedEngineID
        self.microphones = microphones
        self.selectedMicrophoneID = selectedMicrophoneID
        self.systemDefaultMicrophoneName = systemDefaultMicrophoneName
    }

    /// 菜单第一行的状态说明。
    public var statusLine: String {
        switch activity {
        case .idle:
            let hasModel = engines.contains { $0.id == selectedEngineID && $0.state.isAvailable }
            return hasModel || engines.isEmpty ? Strings.Menu.statusReady : Strings.Menu.statusNoModel
        case let .loadingModel(progress):
            return HUDText.percent(progress).map { Strings.Menu.statusLoading(percent: String($0)) } ?? Strings.Menu.statusLoading
        case .listening: return Strings.Menu.statusListening
        case .processing: return Strings.Menu.statusProcessing
        case let .needsAttention(what): return Strings.Menu.statusNeedsAttention(what)
        }
    }

    /// 改了省电模式、但要等下次听写才生效（这次听写开始时用的是另一个值）。
    public var powerSavingTakesEffectNextTime: Bool {
        guard let session = sessionPowerSaving else { return false }
        return session != powerSaving
    }

    /// "省电模式"下面那行小字：平时是"说完后一次出字"，录音途中改过开关时是"下次听写生效"。
    public var powerSavingNote: String {
        powerSavingTakesEffectNextTime ? Strings.Menu.powerSavingNextTime : Strings.Menu.powerSavingNote
    }

    /// 第一个按钮是"开始听写"还是"结束听写"。
    public var isDictating: Bool { activity == .listening }

    /// 现在能不能点开始 / 结束。处理中不能再开一次。
    public var canToggleDictation: Bool { activity != .processing }

    public var iconStyle: MenuBarIconStyle {
        switch activity {
        case .idle: .idle
        case .loadingModel: .loading
        case .listening, .processing: .recording
        case .needsAttention: .attention
        }
    }
}

public enum MenuBarActivity: Equatable, Sendable {
    case idle
    /// 模型加载中；拿不到进度传 nil。
    case loadingModel(progress: Double?)
    case listening
    case processing
    /// 有事要用户处理（缺权限、没有模型、麦克风不可用）；附一句短说明。
    case needsAttention(String)
}

/// 菜单栏图标的四种样子。图形不变（规范要求），只变呈现方式；不用彩色。
public enum MenuBarIconStyle: Equatable, Sendable, CaseIterable {
    /// 标志的模板图标，随菜单栏明暗着色。
    case idle
    /// 变淡（40%）：模型加载中。
    case loading
    /// 反白成实心胶囊：录音或处理中。
    case recording
    /// 旁边加感叹号：需要处理。
    case attention
}

/// 菜单的回调。
@MainActor
public struct MenuBarActions {
    public var toggleDictation: () -> Void
    /// 勾选或取消"省电模式"。App 存进设置；正在录音时从下一次听写起生效。
    public var setPowerSaving: (Bool) -> Void
    public var selectEngine: (String) -> Void
    /// nil 表示改回跟随系统默认。
    public var selectMicrophone: (String?) -> Void
    public var openSettings: () -> Void
    public var quit: () -> Void

    public init(toggleDictation: @escaping () -> Void = {},
                setPowerSaving: @escaping (Bool) -> Void = { _ in },
                selectEngine: @escaping (String) -> Void = { _ in },
                selectMicrophone: @escaping (String?) -> Void = { _ in },
                openSettings: @escaping () -> Void = {},
                quit: @escaping () -> Void = {})
    {
        self.toggleDictation = toggleDictation
        self.setPowerSaving = setPowerSaving
        self.selectEngine = selectEngine
        self.selectMicrophone = selectMicrophone
        self.openSettings = openSettings
        self.quit = quit
    }
}
