#if DEBUG
import Foundation

enum DebugSettingsCheck {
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
