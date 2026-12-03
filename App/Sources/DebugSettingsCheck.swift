#if DEBUG
import Foundation
import VoiceCore

enum DebugSettingsCheck {
    static func previewIntervalMigration() -> (legacyDefault: Bool, custom: Bool, versioned: Bool) {
        let domain = "com.cyano.voicetyping.test.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: domain) else { return (false, false, false) }
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = UserDefaultsSettingsStore(defaults: defaults)
        do {
            var settings = VoiceSettings.default
            settings.session.previewInterval = 0.7
            try store.save(settings)
            SettingsBridge.migratePreviewInterval(&settings, store: store, defaults: defaults)
            let legacyDefault = settings.session.previewInterval == 0.5 && store.load().session.previewInterval == 0.5

            settings.session.previewInterval = 0.7
            try store.save(settings)
            SettingsBridge.migratePreviewInterval(&settings, store: store, defaults: defaults)
            let versioned = settings.session.previewInterval == 0.7 && store.load().session.previewInterval == 0.7

            defaults.removePersistentDomain(forName: domain)
            settings.session.previewInterval = 0.85
            try store.save(settings)
            SettingsBridge.migratePreviewInterval(&settings, store: store, defaults: defaults)
            let custom = settings.session.previewInterval == 0.85 && store.load().session.previewInterval == 0.85
            return (legacyDefault, custom, versioned)
        } catch {
            return (false, false, false)
        }
    }

    static func legacyCacheRemoval() -> (removed: Bool, blockedLink: Bool) {
        let fm = FileManager.default
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let legacy = root.appending(path: "com.cyano.voicetyping.dev/debug-speech", directoryHint: .isDirectory)
        let unrelated = root.appending(path: "unrelated", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: root) }
        do {
            try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
            try fm.createDirectory(at: unrelated, withIntermediateDirectories: false)
            let marker = unrelated.appending(path: "keep")
            try Data([1]).write(to: marker)
            try LegacyAppCache.removeSyntheticSpeech(in: root)
            let removed = !fm.fileExists(atPath: legacy.path) && fm.fileExists(atPath: marker.path)
            let link = legacy.deletingLastPathComponent().appending(path: "debug-speech")
            try fm.createSymbolicLink(at: link, withDestinationURL: unrelated)
            let blocked = (try? LegacyAppCache.removeSyntheticSpeech(in: root)) == nil
                && fm.fileExists(atPath: marker.path)
            return (removed, blocked)
        } catch {
            return (false, false)
        }
    }
}
#endif
