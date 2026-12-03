import Darwin
import Foundation

enum LegacyAppCache {
    /// 只清理旧版合成样本目录。遇到符号链接或其它文件类型时保留该路径并报告失败。
    static func removeSyntheticSpeech(in caches: URL = .cachesDirectory) throws {
        let appCache = caches.appending(path: "com.cyano.voicetyping.dev", directoryHint: .isDirectory)
        guard try isDirectory(appCache) else { return }
        let samples = appCache.appending(path: "debug-speech", directoryHint: .isDirectory)
        guard try isDirectory(samples) else { return }
        try FileManager.default.removeItem(at: samples)
    }

    private static func isDirectory(_ url: URL) throws -> Bool {
        var status = stat()
        // path 不带目录后缀，确保 lstat 检查链接本身。
        let fullPath = url.path(percentEncoded: false)
        let path = fullPath.hasSuffix("/") ? String(fullPath.dropLast()) : fullPath
        guard lstat(path, &status) == 0 else {
            if errno == ENOENT { return false }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard status.st_mode & S_IFMT == S_IFDIR else { throw POSIXError(.ENOTDIR) }
        return true
    }
}
