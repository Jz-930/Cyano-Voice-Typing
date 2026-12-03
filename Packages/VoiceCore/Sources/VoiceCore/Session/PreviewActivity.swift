/// 只决定是否安排预览。原始录音始终完整交给识别引擎。
struct PreviewActivity {
    enum Request: Equatable {
        case speech
        case closing
        case resumed
    }

    private static let frameSamples = SpeechAudio.sampleRate / 100
    private static let pauseSamples = 3 * SpeechAudio.sampleRate / 10
    private static let includedTailSamples = SpeechAudio.sampleRate / 10
    private static let minimumLevel: Float = 0.0012
    private static let maximumBackgroundLevel: Float = 0.003

    private var frameEnergy: Float = 0
    private var frameLength = 0
    private var analyzedSamples = 0
    private var lastActiveSample = 0
    private var lastRequestedSample = 0
    private var backgroundLevel: Float = 0
    private var isQuiet = true
    private(set) var pending: Request?

    mutating func append(_ samples: [Float]) {
        for sample in samples {
            frameEnergy += sample * sample
            frameLength += 1
            if frameLength == Self.frameSamples {
                let level = (frameEnergy / Float(frameLength)).squareRoot()
                analyzedSamples += frameLength
                frameEnergy = 0
                frameLength = 0
                update(level: level)
            }
        }
    }

    mutating func consumeRequest(through sample: Int) {
        lastRequestedSample = sample
        pending = nil
    }

    private mutating func update(level: Float) {
        // 只让低电平帧参与底噪估计。上升慢，下降快，短促的新声音仍能越过门限。
        if level <= Self.maximumBackgroundLevel {
            let weight: Float = level < backgroundLevel ? 0.18 : 0.045
            backgroundLevel += (level - backgroundLevel) * weight
        }

        if level > max(Self.minimumLevel, backgroundLevel * 1.8) {
            let resumed = isQuiet && lastActiveSample > 0
            isQuiet = false
            lastActiveSample = analyzedSamples
            if resumed || pending == .resumed {
                pending = .resumed
            } else {
                pending = .speech
            }
        } else if !isQuiet, analyzedSamples - lastActiveSample >= Self.pauseSamples {
            isQuiet = true
            // 已送出的请求若包含至少 100 毫秒停顿，就够做这次收尾了。
            if pending != .resumed, lastRequestedSample - lastActiveSample < Self.includedTailSamples {
                pending = .closing
            }
        }
    }
}
