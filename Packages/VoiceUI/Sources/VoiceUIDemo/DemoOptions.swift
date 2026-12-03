import Foundation
import VoiceUI

/// 演示程序的启动参数。都可省略；主要给脚本化截图用。
///
/// ```
/// VoiceUIDemo --tab hud|menu|settings|onboarding
///             --timeline dictation|longDictation|copied|failureAndRetry|microphoneLost|noPreview|all
///             --state 0…8            直接显示第几个状态（和时间线二选一）
///             --speed 0.25           播放速度
///             --appearance light|dark
///             --placement caretBelow|caretAbove|aboveDock
///             --wall plain|busy
///             --reduce-motion --reduce-transparency
///             --page general|recognition|text|permissions|about   设置窗口停在哪一页
///             --released             设置窗口里把当前模型显示成"闲置后已释放"
///             --panel                浮窗用真的不抢焦点面板显示（浮在所有窗口之上）
///             --window-id-file <路径>  把主窗口编号写进文件（第二行是窗口在屏幕上的区域），供 screencapture 用
/// ```
struct DemoOptions {
    var tab = "hud"
    var timeline: String?
    var stateIndex: Int?
    var speed = 1.0
    var appearance: String?
    var placement = HUDPlacement.caretBelow
    var busyWall = false
    var reduceMotion = false
    var reduceTransparency = false
    var page: String?
    var usePanel = false
    var modelReleased = false
    var windowIDFile: String?

    static let current = DemoOptions(arguments: Array(CommandLine.arguments.dropFirst()))

    init(arguments: [String]) {
        var it = arguments.makeIterator()
        while let arg = it.next() {
            switch arg {
            case "--tab": tab = it.next() ?? tab
            case "--timeline": timeline = it.next()
            case "--state": stateIndex = it.next().flatMap(Int.init)
            case "--speed": speed = it.next().flatMap(Double.init) ?? 1
            case "--appearance": appearance = it.next()
            case "--placement": placement = it.next().flatMap(HUDPlacement.init(rawValue:)) ?? placement
            case "--wall": busyWall = it.next() == "busy"
            case "--reduce-motion": reduceMotion = true
            case "--reduce-transparency": reduceTransparency = true
            case "--page": page = it.next()
            case "--panel": usePanel = true
            case "--released": modelReleased = true
            case "--window-id-file": windowIDFile = it.next()
            default: break
            }
        }
    }
}
