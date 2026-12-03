import Foundation
import SystemKit
import VoiceCore
import VoiceUI

/// App 自己的偏好。录音、转写及剪贴板内容不会进入这个存储。
struct AppPreferences: Codable, Equatable {
    var temporaryClipboardOnly = false
    var microphoneID: String?
    var onboardingShown = false

    static let key = "app.preferences"

    static func load(from defaults: UserDefaults) -> AppPreferences {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(AppPreferences.self, from: $0) }
            ?? AppPreferences()
    }

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        temporaryClipboardOnly = try values.decodeIfPresent(Bool.self, forKey: .temporaryClipboardOnly) ?? false
        microphoneID = try values.decodeIfPresent(String.self, forKey: .microphoneID)
        onboardingShown = try values.decodeIfPresent(Bool.self, forKey: .onboardingShown) ?? false
    }

    func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

enum SettingsBridge {
    // MARK: 快捷键：VoiceUI 的 `HotkeySettings`（三种方式各带开关）↔ SystemKit 的 `HotkeyConfiguration`（关闭的为 nil）

    static func configuration(from settings: HotkeySettings) -> HotkeyConfiguration {
        var config = HotkeyConfiguration()
        if settings.combo.isEnabled {
            config.combo = ComboTrigger(keyCode: settings.combo.keyCode,
                                        modifiers: HotkeyModifiers(rawValue: settings.combo.modifiers.rawValue))
        }
        if settings.multiTap.isEnabled, let key = ModifierKey(rawValue: settings.multiTap.key.rawValue) {
            config.multiTap = MultiTapTrigger(key: key, count: settings.multiTap.count, maxInterval: settings.multiTap.interval)
        }
        if settings.hold.isEnabled, let key = ModifierKey(rawValue: settings.hold.key.rawValue) {
            config.hold = HoldTrigger(key: key, minimumDuration: settings.hold.minimumDuration)
        }
        return config
    }

    /// 关闭的方式没有值可填，保留 `base` 里原来的键和时长（只把开关关掉）。
    static func hotkeySettings(from config: HotkeyConfiguration, base: HotkeySettings = .default) -> HotkeySettings {
        var settings = base
        if let combo = config.combo {
            settings.combo = ComboHotkey(isEnabled: true, keyCode: combo.keyCode,
                                         keyLabel: HotkeyDisplay.keyLabel(keyCode: combo.keyCode,
                                                                          characters: KeyCodes.displayName(for: combo.keyCode)),
                                         modifiers: HotkeyModifierSet(rawValue: combo.modifiers.rawValue))
        } else {
            settings.combo.isEnabled = false
        }
        if let tap = config.multiTap, let key = ModifierKeyChoice(rawValue: tap.key.rawValue) {
            settings.multiTap = MultiTapHotkey(isEnabled: true, key: key, count: tap.count, interval: tap.maxInterval)
        } else {
            settings.multiTap.isEnabled = false
        }
        if let hold = config.hold, let key = ModifierKeyChoice(rawValue: hold.key.rawValue) {
            settings.hold = HoldHotkey(isEnabled: true, key: key, minimumDuration: hold.minimumDuration)
        } else {
            settings.hold.isEnabled = false
        }
        return settings
    }

    // MARK: 识别引擎

    #if DEBUG
        static let simulatedEngineID = "simulated"
    #endif

    static func engineID(for choice: EngineChoice) -> String {
        switch choice {
        case let .qwen(modelID): modelID
        case .simulated:
            #if DEBUG
                simulatedEngineID
            #else
                EngineModel.qwen3ASR1_7B8bit.id
            #endif
        }
    }

    static func engineChoice(forID id: String) -> EngineChoice? {
        #if DEBUG
            if DebugDictation.isIsolated, id == simulatedEngineID { return .simulated }
        #endif
        return EngineModel.supported.contains { $0.id == id } ? .qwen(modelID: id) : nil
    }

    // MARK: 闲置后释放内存

    /// 秒数 → 界面上的选项。存的值不在选项里（比如旧默认的 600 秒）时按默认 30 秒处理（D22）。
    static func idleRelease(fromSeconds seconds: Double?) -> ModelIdleRelease {
        guard let seconds else { return .never }
        return ModelIdleRelease.allCases.first { $0.seconds == seconds } ?? .default
    }

    // MARK: 浮窗位置

    static func hudPosition(from preference: PanelPositionPreference) -> HUDPositionPreference {
        preference == .bottom ? .aboveDock : .followCaret
    }

    static func panelPosition(from preference: HUDPositionPreference) -> PanelPositionPreference {
        preference == .aboveDock ? .bottom : .followCaret
    }

    // MARK: 文本处理

    static func textSettings(from core: VoiceCore.TextProcessingSettings) -> VoiceUI.TextProcessingSettings {
        VoiceUI.TextProcessingSettings(
            removeFillers: core.removeFillers,
            removeRepeats: core.collapseRepeats,
            punctuation: PunctuationStyle(rawValue: core.punctuation.rawValue) ?? .keep,
            dropTrailingPeriod: core.dropTrailingPeriod,
            replacements: core.replacements.map { ReplacementRule(from: $0.from, to: $0.to) }
        )
    }

    static func coreTextSettings(from ui: VoiceUI.TextProcessingSettings) -> VoiceCore.TextProcessingSettings {
        var settings = VoiceCore.TextProcessingSettings(
            removeFillers: ui.removeFillers,
            collapseRepeats: ui.removeRepeats,
            dropTrailingPeriod: ui.dropTrailingPeriod,
            // 还没填完的空行不进词表。
            replacements: ui.replacements.filter { !$0.from.isEmpty }.map { .init(from: $0.from, to: $0.to) }
        )
        settings.punctuation = VoiceCore.TextPunctuationStyle(rawValue: ui.punctuation.rawValue) ?? .keep
        return settings
    }

    /// 老版本把标点保存在 App 偏好里，另外两项旧开关已停用。
    static func migratePreferences(_ settings: inout VoiceSettings, store: UserDefaultsSettingsStore,
                                   preferences: AppPreferences, defaults: UserDefaults) {
        guard let data = defaults.data(forKey: AppPreferences.key),
              let legacy = try? JSONDecoder().decode(LegacyPreferences.self, from: data),
              legacy.hasObsoleteFields else { return }
        if let punctuation = legacy.punctuation, let style = VoiceCore.TextPunctuationStyle(rawValue: punctuation) {
            settings.textProcessing.punctuation = style
            // 先保存迁移结果，再清理旧字段。
            guard (try? store.save(settings)) != nil else { return }
        }
        preferences.save(to: defaults)
    }

    private struct LegacyPreferences: Decodable {
        var restoreClipboard: Bool?
        var preloadModel: Bool?
        var launchAtLogin: Bool?
        var punctuation: String?

        var hasObsoleteFields: Bool {
            restoreClipboard != nil || preloadModel != nil || launchAtLogin != nil || punctuation != nil
        }
    }

    /// 首次升级时，将旧版默认的 0.7 秒改为 0.5 秒。以后保留保存的间隔值。
    static func migratePreviewInterval(_ settings: inout VoiceSettings, store: UserDefaultsSettingsStore,
                                       defaults: UserDefaults) {
        let versionKey = "voicePreviewDefaultsVersion"
        guard defaults.integer(forKey: versionKey) < 1 else { return }
        if settings.session.previewInterval == 0.7 {
            var migrated = settings
            migrated.session.previewInterval = 0.5
            guard (try? store.save(migrated)) != nil else { return }
            settings = migrated
        }
        defaults.set(1, forKey: versionKey)
    }

    // MARK: 权限

    static func permissionItems(from snapshot: PermissionSnapshot) -> [PermissionItem] {
        VoiceUI.PermissionKind.allCases.compactMap { kind in
            guard let systemKind = SystemKit.PermissionKind(rawValue: kind.rawValue) else { return nil }
            let state: PermissionState = switch snapshot[systemKind] {
            case .granted: .granted
            case .denied: .denied
            case .notDetermined: .notDetermined
            }
            return PermissionItem(kind: kind, state: state)
        }
    }
}
