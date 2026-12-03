import Foundation
import VoiceCore

/// 按设置造引擎。App 只依赖这里，不直接接触具体引擎类型。
public enum EngineFactory {
    public static func makeEngine(for choice: EngineChoice, modelsRoot: URL) -> any SpeechEngine {
        switch choice {
        case .simulated:
            return SimulatedSpeechEngine()
        case let .qwen(modelID):
            let model = EngineModel.supported.first { $0.id == modelID }
                ?? EngineModel(id: modelID, displayName: modelID, approximateBytes: 0)
            return QwenSpeechEngine(model: model, modelsRoot: modelsRoot)
        }
    }
}

/// 模型放在哪、装没装好。
public enum ModelLocation {
    /// 应用正式运行时的模型根目录：`~/Library/Application Support/Cyano Voice Typing/Models`。
    public static var applicationSupportRoot: URL {
        URL.applicationSupportDirectory.appending(path: "Cyano Voice Typing/Models", directoryHint: .isDirectory)
    }

    /// 开发期的模型根目录：环境变量 `CYANO_MODELS_ROOT`，没有时用应用支持目录。
    /// 开发机上把它指向主检出目录的 `models/`。
    public static var defaultRoot: URL {
        if let override = ProcessInfo.processInfo.environment["CYANO_MODELS_ROOT"], !override.isEmpty {
            return URL(filePath: override, directoryHint: .isDirectory)
        }
        return applicationSupportRoot
    }

    /// 模型的安装状态。
    public enum Status: Equatable, Sendable {
        case installed
        case missing
        // TODO(实现方): 加 .downloading(progress)、.corrupted；下载用依赖库的 HuggingFaceDownloader，
        // 先下到临时目录、逐文件校验大小与 SHA-256，通过后再原子替换。
    }

    public static func status(of model: EngineModel, in root: URL = defaultRoot) -> Status {
        QwenSpeechEngine.isInstalled(at: model.directory(in: root)) ? .installed : .missing
    }
}
