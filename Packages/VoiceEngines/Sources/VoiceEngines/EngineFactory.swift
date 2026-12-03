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
    /// 开发工具和测试调用方可用的本地回退。正式 App 由 EngineSetup 显式传入签名包的 Models 目录。
    public static var applicationSupportRoot: URL {
        URL.applicationSupportDirectory.appending(path: "Cyano Voice Typing/Models", directoryHint: .isDirectory)
    }

    /// 本地工具可用 `CYANO_MODELS_ROOT` 指定目录，缺省时用应用支持目录。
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
    }

    public static func status(of model: EngineModel, in root: URL = defaultRoot) -> Status {
        QwenSpeechEngine.isInstalled(at: model.directory(in: root)) ? .installed : .missing
    }
}
