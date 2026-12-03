import Synchronization

/// 一次录音的稳定预览前缀，由控制器持有。识别引擎可跨预览调用复用它。
public final class PreviewTranscriptionContext: Sendable {
    public struct Prefix: Sendable {
        public var endSample: Int
        public var text: String
        public var overlapsNextChunk: Bool

        public init(endSample: Int = 0, text: String = "", overlapsNextChunk: Bool = false) {
            self.endSample = endSample
            self.text = text
            self.overlapsNextChunk = overlapsNextChunk
        }
    }

    private let prefix = Mutex<Prefix?>(Prefix())

    public init() {}

    public func snapshot() -> Prefix? { prefix.withLock { $0 } }

    public func advance(_ value: Prefix, after previousEnd: Int) {
        prefix.withLock {
            guard $0?.endSample == previousEnd else { return }
            $0 = value
        }
    }

    /// 作废后晚到的识别也无法恢复前缀。
    public func discard() { prefix.withLock { $0 = nil } }
}
