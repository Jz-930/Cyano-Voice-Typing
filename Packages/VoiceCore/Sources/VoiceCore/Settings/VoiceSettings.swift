import Foundation

/// 用哪个识别引擎。
public enum EngineChoice: Codable, Equatable, Sendable, Hashable {
    /// 千问模型，参数是 `EngineModel.id`。
    case qwen(modelID: String)
    /// 模拟引擎：不加载模型，按固定规则返回文字。用于界面开发和自动测试。
    case simulated

    public static let primary = EngineChoice.qwen(modelID: EngineModel.qwen3ASR1_7B8bit.id)
    public static let lightweight = EngineChoice.qwen(modelID: EngineModel.qwen3ASR0_6B8bit.id)
}

/// 录音会话的时间参数。
public struct SessionSettings: Codable, Equatable, Sendable {
    /// 是否在录音时显示预览。
    public var previewEnabled: Bool
    /// 两次预览开始之间的目标间隔（秒）。上一轮没完成时不排队。
    public var previewInterval: Double
    /// 录到多少秒才开始出预览。
    public var minimumPreviewAudio: Double
    /// 按下结束后继续采集的尾音（秒），计入最终识别。
    public var tailDuration: Double
    /// 引擎闲置多久后释放内存（秒）；nil 表示不释放。默认 30 秒（D22）。
    public var idleUnloadAfter: Double?

    public init(previewEnabled: Bool = true, previewInterval: Double = 0.5, minimumPreviewAudio: Double = 0.6,
                tailDuration: Double = 1.0, idleUnloadAfter: Double? = 30) {
        self.previewEnabled = previewEnabled
        self.previewInterval = previewInterval
        self.minimumPreviewAudio = minimumPreviewAudio
        self.tailDuration = tailDuration
        self.idleUnloadAfter = idleUnloadAfter
    }

    public static let `default` = SessionSettings()

    private enum CodingKeys: String, CodingKey {
        case previewEnabled, previewInterval, minimumPreviewAudio, tailDuration, idleUnloadAfter
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self.default
        previewEnabled = try container.decodeIfPresent(Bool.self, forKey: .previewEnabled) ?? defaults.previewEnabled
        previewInterval = try container.decodeIfPresent(Double.self, forKey: .previewInterval) ?? defaults.previewInterval
        minimumPreviewAudio = try container.decodeIfPresent(Double.self, forKey: .minimumPreviewAudio)
            ?? defaults.minimumPreviewAudio
        tailDuration = try container.decodeIfPresent(Double.self, forKey: .tailDuration) ?? defaults.tailDuration
        // 旧版把「不释放」编码为缺字段，沿用该字段的约定。
        idleUnloadAfter = try container.decodeIfPresent(Double.self, forKey: .idleUnloadAfter)
    }
}

/// 核心线负责的全部设置。快捷键、界面外观等由系统线和界面线各自管理。
public struct VoiceSettings: Codable, Equatable, Sendable {
    public var engine: EngineChoice
    public var language: RecognitionLanguage
    /// 偏向识别的专有名词。
    public var vocabulary: [String]
    public var session: SessionSettings
    public var textProcessing: TextProcessingSettings

    public init(engine: EngineChoice = .primary, language: RecognitionLanguage = .chinese,
                vocabulary: [String] = [], session: SessionSettings = .default,
                textProcessing: TextProcessingSettings = .default) {
        self.engine = engine
        self.language = language
        self.vocabulary = vocabulary
        self.session = session
        self.textProcessing = textProcessing
    }

    public static let `default` = VoiceSettings()

    private enum CodingKeys: String, CodingKey {
        case engine, language, vocabulary, session, textProcessing
    }

    /// 缺字段时用默认值，便于以后加设置项而不丢用户已有的设置。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = VoiceSettings.default
        engine = try container.decodeIfPresent(EngineChoice.self, forKey: .engine) ?? defaults.engine
        language = try container.decodeIfPresent(RecognitionLanguage.self, forKey: .language) ?? defaults.language
        vocabulary = try container.decodeIfPresent([String].self, forKey: .vocabulary) ?? defaults.vocabulary
        session = try container.decodeIfPresent(SessionSettings.self, forKey: .session) ?? defaults.session
        textProcessing = try container.decodeIfPresent(TextProcessingSettings.self, forKey: .textProcessing)
            ?? defaults.textProcessing
    }
}

/// 设置的读写。
public protocol SettingsStore: Sendable {
    func load() -> VoiceSettings
    func save(_ settings: VoiceSettings) throws
}

/// 存在 UserDefaults 里的一段 JSON。读不出来时返回默认设置，不抛错。
public struct UserDefaultsSettingsStore: SettingsStore, @unchecked Sendable {
    // UserDefaults 本身线程安全，只是没有标注 Sendable。
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "voiceSettings") {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> VoiceSettings {
        guard let data = defaults.data(forKey: key),
              let settings = try? JSONDecoder().decode(VoiceSettings.self, from: data) else {
            return .default
        }
        return settings
    }

    public func save(_ settings: VoiceSettings) throws {
        defaults.set(try JSONEncoder().encode(settings), forKey: key)
    }
}
