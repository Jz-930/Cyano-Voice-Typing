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
    /// 模型的安装状态。
    public enum Status: Equatable, Sendable {
        case installed
        case missing
    }

    public static func status(of model: EngineModel, in root: URL) -> Status {
        QwenSpeechEngine.isInstalled(at: model.directory(in: root)) ? .installed : .missing
    }
}
