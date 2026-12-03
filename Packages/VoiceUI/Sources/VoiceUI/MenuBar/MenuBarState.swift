import Foundation

/// 菜单栏图标和下拉菜单的全部输入。
public struct MenuBarState: Equatable, Sendable {
    public var activity: MenuBarActivity
    /// "开始听写"旁边显示的快捷键写法，如"右 ⌘ ×2"；没有快捷键时为 nil。可用 `HotkeyDisplay.primaryLabel` 得到。
    public var hotkeyLabel: String?
    /// 有没有上一次的结果可复制。
    public var hasLastResult: Bool
    public var engines: [EngineOption]
    public var selectedEngineID: String?
    public var microphones: [MicrophoneOption]
    /// 选中的输入设备；nil 表示跟随系统默认。
    public var selectedMicrophoneID: String?
    /// 系统默认输入设备的名字，显示在"系统默认"后面。
    public var systemDefaultMicrophoneName: String?

    public init(activity: MenuBarActivity = .idle,
                hotkeyLabel: String? = nil,
                hasLastResult: Bool = false,
                engines: [EngineOption] = [],
                selectedEngineID: String? = nil,
                microphones: [MicrophoneOption] = [],
                selectedMicrophoneID: String? = nil,
                systemDefaultMicrophoneName: String? = nil)
    {
        self.activity = activity
        self.hotkeyLabel = hotkeyLabel
        self.hasLastResult = hasLastResult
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
    public var copyLastResult: () -> Void
    public var selectEngine: (String) -> Void
    /// nil 表示改回跟随系统默认。
    public var selectMicrophone: (String?) -> Void
    public var openSettings: () -> Void
    public var quit: () -> Void

    public init(toggleDictation: @escaping () -> Void = {},
                copyLastResult: @escaping () -> Void = {},
                selectEngine: @escaping (String) -> Void = { _ in },
                selectMicrophone: @escaping (String?) -> Void = { _ in },
                openSettings: @escaping () -> Void = {},
                quit: @escaping () -> Void = {})
    {
        self.toggleDictation = toggleDictation
        self.copyLastResult = copyLastResult
        self.selectEngine = selectEngine
        self.selectMicrophone = selectMicrophone
        self.openSettings = openSettings
        self.quit = quit
    }
}
