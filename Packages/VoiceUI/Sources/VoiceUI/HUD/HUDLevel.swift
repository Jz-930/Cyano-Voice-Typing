import Foundation

/// 音量的分档。纯逻辑，可单测。
///
/// 浮窗只在"看得出的变化"时重绘：App 每块音频都可以把电平传进来，界面先把它换成档位，
/// 档位没变就什么都不做（`HUDModel.update` 直接返回，不触发重绘）。安静时档位落到 0 并停住。
public enum HUDLevel {
    // MARK: 普通模式的细环

    /// 细环的档数。电平按 1/40 一档；低于半档（约 -38 dB）的底噪当 0，安静的房间里细环不动。
    public static let ringSteps = 40

    /// 细环用的档位，0…`ringSteps`。
    public static func ringStep(_ level: Double) -> Int {
        Int((clamp(level) * Double(ringSteps)).rounded())
    }

    /// 档位换回 0…1 的电平，细环照这个画。
    public static func ringLevel(_ level: Double) -> Double {
        Double(ringStep(level)) / Double(ringSteps)
    }

    // MARK: 省电模式的音量条

    /// 音量条的根数。
    public static let barCount = 3
    /// 每根音量条的档数（不含 0）。
    public static let barSteps = 4
    /// 三根条各自的灵敏度：中间最灵，两边稍钝，说话时高低错落，不整齐地一起跳。
    public static let barGains: [Double] = [0.7, 1.0, 0.85]
    /// 响度换算的上下限（分贝）：-48 dB 以下当没声音，-12 dB 以上当满格。
    public static let floorDecibels = -48.0
    public static let ceilingDecibels = -12.0

    /// 均方根电平换成 0…1 的响度（按分贝线性），比直接用电平更像人耳听到的大小。
    public static func loudness(_ level: Double) -> Double {
        guard level.isFinite, level > 0 else { return 0 }
        let db = 20 * log10(level)
        return min(max((db - floorDecibels) / (ceilingDecibels - floorDecibels), 0), 1)
    }

    /// 三根音量条各自的档位，每根 0…`barSteps`。全为 0 就是"安静"：音量条落回最低并停住。
    public static func barLevels(_ level: Double) -> [Int] {
        let l = loudness(level)
        return barGains.map { gain in min(barSteps, Int((l * gain * Double(barSteps)).rounded())) }
    }

    // MARK: 何时重绘

    /// 一个电平在界面上显示成什么样。两个电平的显示一样，就不用重绘。
    public struct Display: Equatable, Sendable {
        public var ring: Int
        public var bars: [Int]
    }

    public static func display(_ level: Double) -> Display {
        Display(ring: ringStep(level), bars: barLevels(level))
    }

    /// 是否安静：细环和音量条都在 0 档。
    public static func isQuiet(_ level: Double) -> Bool {
        display(level) == Display(ring: 0, bars: Array(repeating: 0, count: barCount))
    }

    /// 从 `old` 换到 `new` 要不要重绘。
    public static func needsRedraw(from old: Double, to new: Double) -> Bool {
        display(old) != display(new)
    }

    private static func clamp(_ level: Double) -> Double {
        guard level.isFinite else { return 0 }
        return min(max(level, 0), 1)
    }
}
