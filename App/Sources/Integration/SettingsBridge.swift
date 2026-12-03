import Foundation
import SystemKit
import VoiceCore
import VoiceUI

// 设置界面的值（VoiceUI 的 `SettingsValues`）和各处存储之间的互相翻译。都是纯函数，不碰界面和系统。
//
// | `SettingsValues` 里的项 | 存在哪 | 现在是否生效 |
// | --- | --- | --- |
// | 识别引擎、闲置后释放内存、文本处理（填充词、重复词、结尾句号、替换词表） | VoiceCore 的 `VoiceSettings`（`UserDefaultsSettingsStore`） | 生效 |
// | 快捷键 | `hotkey.settings`（VoiceUI 的 `HotkeySettings`，保留停用项的键和时长） | 生效 |
// | 浮窗位置 | `panel.positionPreference` | 生效 |
// | 粘贴后恢复剪贴板 | `AppPreferences` | 生效（`TextInserter.Options.restoreClipboard`） |
// | 开机启动、预加载模型、输入设备、标点处理方式 | `AppPreferences` | 只存取，行为待实现方 |

/// VoiceCore 和 SystemKit 都不管的几项设置，存成一段 JSON。
struct AppPreferences: Codable, Equatable {
    var restoreClipboard = true
    // TODO(实现方): 开机启动用 SMAppService.mainApp，现在只存不生效。
    var launchAtLogin = false
    // TODO(实现方): 预加载模型（启动后或快捷键按下前调用 controller.prepareEngine()），和闲置释放一起定，现在只存不生效。
    var preloadModel = true
    // TODO(实现方): 输入设备选择随真实麦克风采集一起做，现在只存不生效。
    var microphoneID: String?
    // TODO(实现方): 标点处理方式在 VoiceCore 的后处理里还没有对应的规则，现在只存不生效。
    var punctuation = PunctuationStyle.keep.rawValue
    /// 首次引导是否已经自动弹出过。
    var onboardingShown = false

    init() {}

    /// 缺字段时用默认值，便于以后加项。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppPreferences()
        restoreClipboard = try c.decodeIfPresent(Bool.self, forKey: .restoreClipboard) ?? d.restoreClipboard
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? d.launchAtLogin
        preloadModel = try c.decodeIfPresent(Bool.self, forKey: .preloadModel) ?? d.preloadModel
        microphoneID = try c.decodeIfPresent(String.self, forKey: .microphoneID)
        punctuation = try c.decodeIfPresent(String.self, forKey: .punctuation) ?? d.punctuation
        onboardingShown = try c.decodeIfPresent(Bool.self, forKey: .onboardingShown) ?? d.onboardingShown
    }

    static let key = "app.preferences"

    static func load(from defaults: UserDefaults = .standard) -> AppPreferences {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(AppPreferences.self, from: $0) } ?? AppPreferences()
    }

    func save(to defaults: UserDefaults = .standard) {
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

    static let simulatedEngineID = "simulated"

    static func engineID(for choice: EngineChoice) -> String {
        switch choice {
        case let .qwen(modelID): modelID
        case .simulated: simulatedEngineID
        }
    }

    static func engineChoice(forID id: String) -> EngineChoice? {
        if id == simulatedEngineID { return .simulated }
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

    static func textSettings(from core: VoiceCore.TextProcessingSettings, punctuation: String) -> VoiceUI.TextProcessingSettings {
        VoiceUI.TextProcessingSettings(
            removeFillers: core.removeFillers,
            removeRepeats: core.collapseRepeats,
            punctuation: PunctuationStyle(rawValue: punctuation) ?? .keep,
            dropTrailingPeriod: core.dropTrailingPeriod,
            replacements: core.replacements.map { ReplacementRule(from: $0.from, to: $0.to) }
        )
    }

    static func coreTextSettings(from ui: VoiceUI.TextProcessingSettings) -> VoiceCore.TextProcessingSettings {
        VoiceCore.TextProcessingSettings(
            removeFillers: ui.removeFillers,
            collapseRepeats: ui.removeRepeats,
            dropTrailingPeriod: ui.dropTrailingPeriod,
            // 还没填完的空行不进词表。
            replacements: ui.replacements.filter { !$0.from.isEmpty }.map { .init(from: $0.from, to: $0.to) }
        )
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
