import Foundation

// 菜单、设置、引导共用的朴素数据类型。都是值类型，由 App 填好传进来；本包不读写设置存储、不查权限、不碰模型文件。

/// 一个可选的识别引擎（模型）。
public struct EngineOption: Identifiable, Equatable, Sendable {
    public var id: String
    /// 名称，如"标准 · 千问 1.7B（8-bit）"。
    public var title: String
    /// 一句说明，如"准确度最高，约 2.3 GB"。
    public var detail: String
    /// 体积的写法，如"2.3 GB"；不知道时为 nil（轻量模型的体积等核心线实测）。
    public var sizeLabel: String?
    public var state: EngineState
    /// 模型现在占用的内存（字节）。由 App 量好传进来；没加载或不知道时为 nil。
    public var memoryBytes: Int64?

    public init(id: String, title: String, detail: String, sizeLabel: String? = nil, state: EngineState, memoryBytes: Int64? = nil) {
        self.id = id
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

/// 引擎（模型）的状态。要真实反映：下载、加载、就绪分得清。
public enum EngineState: Equatable, Sendable {
    case notDownloaded
    /// 下载中，0…1。
    case downloading(fraction: Double)
    /// 已下载，还没加载过。
    case downloaded
    /// 加载过，闲置后已从内存释放；下次按快捷键会自动重新加载。
    case released
    /// 加载中；拿不到进度传 nil。
    case loading(progress: Double?)
    /// 已加载，可以识别。
    case ready
    /// 下载或加载失败，附一句原因。
    case failed(message: String)

    /// 能不能被选为当前引擎（本机已有模型文件）。
    public var isAvailable: Bool {
        switch self {
        case .downloaded, .released, .loading, .ready: true
        case .notDownloaded, .downloading, .failed: false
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
