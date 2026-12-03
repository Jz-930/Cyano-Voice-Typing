import Foundation

// 菜单、设置、引导共用的朴素数据类型。都是值类型，由 App 填好传进来；本包不读写设置存储、不查权限、不碰模型文件。

/// 模型档位。界面上模型只叫"完整""轻型"（D25）：不出现模型名、参数量、位数。
/// 模型的名称、来源、许可证只出现在"关于 › 第三方声明"里（`SettingsStatus.thirdPartyNotices`）。
public enum EngineTier: String, CaseIterable, Identifiable, Sendable {
    /// 完整：更准，占内存多一些。
    case full
    /// 轻型：更快，占内存少。
    case light

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .full: Strings.Engine.full
        case .light: Strings.Engine.light
        }
    }

    public var detail: String {
        switch self {
        case .full: Strings.Engine.fullNote
        case .light: Strings.Engine.lightNote
        }
    }
}

/// 一个可选的识别引擎（模型）。
public struct EngineOption: Identifiable, Equatable, Sendable {
    public var id: String
    /// 档位。用 `init(id:tier:...)` 建的才有；名称和说明由它决定。
    public var tier: EngineTier?
    /// 显示的名称："完整"或"轻型"。
    public var title: String
    /// 一句说明："更准，占内存多一些"或"更快，占内存少"。
    public var detail: String
    /// 体积的写法，如"2.3 GB"（菜单里引擎名旁的小字）；不显示时为 nil。
    public var sizeLabel: String?
    public var state: EngineState
    /// 模型现在占用的内存（字节）。由 App 量好传进来；没加载或不知道时为 nil。
    public var memoryBytes: Int64?

    /// 按档位建：名称和说明由界面给，App 不传文字。
    public init(id: String, tier: EngineTier, state: EngineState, sizeLabel: String? = nil, memoryBytes: Int64? = nil) {
        self.id = id
        self.tier = tier
        title = tier.title
        detail = tier.detail
        self.sizeLabel = sizeLabel
        self.state = state
        self.memoryBytes = memoryBytes
    }

    /// 旧写法：App 自己传名称和说明。会把模型名带到界面上，违反 D25，改用 `init(id:tier:state:sizeLabel:memoryBytes:)`。
    @available(*, deprecated, message: "界面上模型只叫完整、轻型（D25）。改用 init(id:tier:state:sizeLabel:memoryBytes:)")
    public init(id: String, title: String, detail: String, sizeLabel: String? = nil, state: EngineState, memoryBytes: Int64? = nil) {
        self.id = id
        tier = nil
        self.title = title
        self.detail = detail
        self.sizeLabel = sizeLabel
        self.state = state
        self.memoryBytes = memoryBytes
    }

    /// "占用内存 2.1 GB"。只有已加载且知道数值时才有。
    public var memoryLabel: String? {
        guard state == .ready, let memoryBytes, memoryBytes > 0 else { return nil }
        return Strings.Settings.memoryUsage(ByteText.string(memoryBytes))
    }
}

/// 引擎（模型）的状态。模型随安装包自带，应用里没有下载（D25）；要真实反映加载、就绪、释放。
public enum EngineState: Equatable, Sendable {
    /// 安装包里找不到这个模型（正式版不该出现，开发期模型目录缺文件时会有）。显示"未安装"，不可选。
    case notDownloaded
    /// 在包里，还没加载过。显示"未加载 · 用时自动加载"。
    case downloaded
    /// 加载过，闲置后已从内存释放；下次按快捷键会自动重新加载。
    case released
    /// 加载中；拿不到进度传 nil。
    case loading(progress: Double?)
    /// 已加载，可以识别。
    case ready
    /// 加载失败，附一句原因。
    case failed(message: String)

    /// 能不能被选为当前引擎（本机已有模型文件）。
    public var isAvailable: Bool {
        switch self {
        case .downloaded, .released, .loading, .ready: true
        case .notDownloaded, .failed: false
        }
    }
}

/// 一个输入设备。
public struct MicrophoneOption: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// 要用到的系统权限。和系统线 `PermissionKind` 一一对应。
public enum PermissionKind: String, CaseIterable, Identifiable, Sendable {
    case microphone
    case accessibility
    case inputMonitoring

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .microphone: Strings.Permission.microphone
        case .accessibility: Strings.Permission.accessibility
        case .inputMonitoring: Strings.Permission.inputMonitoring
        }
    }

    /// 为什么要这项权限。
    public var reason: String {
        switch self {
        case .microphone: Strings.Permission.microphoneWhy
        case .accessibility: Strings.Permission.accessibilityWhy
        case .inputMonitoring: Strings.Permission.inputMonitoringWhy
        }
    }

    /// SF Symbols 图标名。
    public var symbolName: String {
        switch self {
        case .microphone: "microphone"
        case .accessibility: "hand.point.up.left"
        case .inputMonitoring: "keyboard"
        }
    }

    /// 是否必需。输入监控可选：没有它时只是连按、长按不可用，组合键照常。
    public var isRequired: Bool { self != .inputMonitoring }
}

public enum PermissionState: Equatable, Sendable {
    /// 已允许。
    case granted
    /// 被拒绝过：只能去系统设置里打开。
    case denied
    /// 还没问过：可以直接弹系统的询问框（麦克风），或引导去系统设置。
    case notDetermined
}

/// 一项权限的现状。
public struct PermissionItem: Identifiable, Equatable, Sendable {
    public var kind: PermissionKind
    public var state: PermissionState
    public var id: PermissionKind { kind }

    public init(kind: PermissionKind, state: PermissionState) {
        self.kind = kind
        self.state = state
    }
}

/// 字节数写成"1.1""2.3 GB"这样的短写法。
public enum ByteText {
    /// 带单位："2.3 GB""640 MB"。
    public static func string(_ bytes: Int64) -> String {
        let gb = Double(bytes) / 1_000_000_000
        if gb >= 1 { return String(format: "%.1f GB", gb) }
        return String(format: "%.0f MB", Double(bytes) / 1_000_000)
    }

    /// "1.1 / 2.3 GB"：两个数共用后一个的单位。
    public static func progress(done: Int64, total: Int64) -> (done: String, total: String) {
        let useGB = total >= 1_000_000_000
        let unit = useGB ? 1_000_000_000.0 : 1_000_000.0
        let format = useGB ? "%.1f" : "%.0f"
        return (String(format: format, Double(done) / unit), String(format: format, Double(total) / unit) + (useGB ? " GB" : " MB"))
    }
}

/// 第三方声明的一条：一个模型或一个依赖库的名称、来源、许可证。由 App 传入，只在"关于 › 第三方声明"里显示。
public struct ThirdPartyNotice: Identifiable, Equatable, Sendable {
    public var id: String { name }
    /// 名称，如模型名、库名。
    public var name: String
    /// 来源或版权行，如网址、"Copyright 2025 …"；没有时为 nil。
    public var source: String?
    /// 许可证名称，如"Apache License 2.0"。
    public var license: String
    /// 许可证全文或需要保留的声明文字；没有时为 nil。
    public var text: String?

    public init(name: String, source: String? = nil, license: String, text: String? = nil) {
        self.name = name
        self.source = source
        self.license = license
        self.text = text
    }
}
