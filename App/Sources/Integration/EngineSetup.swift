import Foundation
import VoiceCore
import VoiceEngines

/// 引擎的选择和模型目录。
enum EngineSetup {
    /// 菜单里可选的引擎。
    static let choices: [(title: String, choice: EngineChoice)] = [
        ("\(EngineModel.qwen3ASR1_7B8bit.displayName) · 主力", .primary),
        ("\(EngineModel.qwen3ASR0_6B8bit.displayName) · 轻量", .lightweight),
        ("模拟引擎（不加载模型）", .simulated),
    ]

    /// 正式构建从签名应用包加载模型。开发构建仍可使用本机模型目录。
    /// 只算路径，不碰模型文件，可以在主线程调用。
    static let modelsRoot: URL = {
        #if DEBUG
            if let override = ProcessInfo.processInfo.environment["CYANO_MODELS_ROOT"], !override.isEmpty {
                return URL(filePath: override, directoryHint: .isDirectory)
            }
            return developmentModelsRoot
        #else
            return bundledModelsRoot(in: .main)
        #endif
    }()

    static func bundledModelsRoot(in bundle: Bundle) -> URL {
        let resources = bundle.resourceURL
            ?? bundle.bundleURL.appending(path: "Contents/Resources", directoryHint: .isDirectory)
        return resources.appending(path: "Models", directoryHint: .isDirectory)
    }

    #if DEBUG
        /// 开发构建：从源码路径推出主检出目录（在 worktree 里时取 `.claude/worktrees/` 之前的部分），用它的 `models/`。
        /// 正式构建不走这里。
        private static var developmentModelsRoot: URL {
            // 本文件在 <仓库>/App/Sources/Integration/ 下。
            var repo = URL(filePath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
            if let range = repo.range(of: "/.claude/worktrees/") { repo = String(repo[..<range.lowerBound]) }
            return URL(filePath: repo, directoryHint: .isDirectory).appending(path: "models", directoryHint: .isDirectory)
        }
    #endif

    static func makeEngine(for choice: EngineChoice, modelsRoot: URL = Self.modelsRoot) -> any SpeechEngine {
        EngineFactory.makeEngine(for: choice, modelsRoot: modelsRoot)
    }

    /// 模型是否已装好；模拟引擎总是"已装好"。要读磁盘，不要在主线程调用。
    nonisolated static func isInstalled(_ choice: EngineChoice) -> Bool {
        guard case let .qwen(modelID) = choice,
              let model = EngineModel.supported.first(where: { $0.id == modelID }) else { return true }
        return ModelLocation.status(of: model, in: modelsRoot) == .installed
    }
}
