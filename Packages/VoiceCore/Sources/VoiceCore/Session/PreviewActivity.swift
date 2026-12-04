/// 只决定是否安排预览。原始录音始终完整交给识别引擎。
struct PreviewActivity {
    enum Request: Equatable {
        case speech
        case closing
        case resumed
        case resumedAfterLongPause

        var resuming: Bool { self == .resumed || self == .resumedAfterLongPause }
    }

    private static let frameSamples = SpeechAudio.sampleRate / 100
    private static let pauseSamples = 3 * SpeechAudio.sampleRate / 10
    // 普通间隔加一次停顿确认。长停顿后首个活动块优先安排预览。
    private static let longPauseSamples = 8 * SpeechAudio.sampleRate / 10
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
            if isQuiet && lastActiveSample > 0 {
                let quietSamples = analyzedSamples - Self.frameSamples - lastActiveSample
                pending = quietSamples >= Self.longPauseSamples ? .resumedAfterLongPause : .resumed
            } else if pending?.resuming != true {
                pending = .speech
            }
            isQuiet = false
            lastActiveSample = analyzedSamples
        } else if !isQuiet, analyzedSamples - lastActiveSample >= Self.pauseSamples {
            isQuiet = true
            // 已送出的请求若包含至少 100 毫秒停顿，就够做这次收尾了。
            if pending?.resuming != true, lastRequestedSample - lastActiveSample < Self.includedTailSamples {
                pending = .closing
            }
        }
    }
}
