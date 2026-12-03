import Foundation
import VoiceCore

/// 会话控制器用的音频来源：平时是真实麦克风；调试时可以让下一次录音改用一段准备好的样本。
///
/// 控制器保证开关串行（上一次 `stop()` 完成后才 `start()`），这里只需记住当前用的是哪一个。
actor SwitchableAudioSource: AudioSource {
    private let live: any AudioSource
    private var queuedScript: [Float]?
    private var active: (any AudioSource)?

    init(live: any AudioSource) {
        self.live = live
    }

    /// 下一次 `start()` 改为送出这段 16 kHz 单声道样本（实时节奏），之后补静音直到 `stop()`。只生效一次。
    func useScriptForNextStart(_ samples: [Float]) {
        queuedScript = samples
    }

    func start() async throws -> AsyncThrowingStream<AudioChunk, Error> {
        let source: any AudioSource = if let script = queuedScript {
            ScriptedAudioSource(script: script)
        } else {
            live
        }
        queuedScript = nil
        active = source
        return try await source.start()
    }

    func stop() async {
        await active?.stop()
        active = nil
    }
}
