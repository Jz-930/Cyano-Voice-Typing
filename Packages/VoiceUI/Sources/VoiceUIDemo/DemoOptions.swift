import Foundation
import VoiceUI

/// 演示程序的启动参数。都可省略；主要给脚本化截图用。
///
/// ```
/// VoiceUIDemo --tab hud|menu|settings|onboarding
///             --timeline dictation|longDictation|copied|failureAndRetry|microphoneLost|noPreview|powerSaving|all
///             --state 0…12           直接显示第几个状态（9–12 是省电模式）（和时间线二选一）
///             --speed 0.25           播放速度
///             --appearance light|dark
///             --placement caretBelow|caretAbove|aboveDock
///             --wall plain|busy|bright|night   bright：白底网页；night：近黑底。都不随应用外观变
///             --reduce-motion --reduce-transparency
///             --page general|recognition|text|permissions|about|notices   设置窗口停在哪一页（notices：关于 › 第三方声明）
///             --hotkey-broken        设置窗口里显示一条"快捷键不可用"的原因
///             --power-saving         菜单和设置里的省电模式一开始就打开
///             --menu-activity 0…4    菜单栏菜单的状态（空闲、加载中、聆听中、处理中、需要处理）
///             --menu-next-time       菜单里模拟"录音途中改了省电模式"（配合 --menu-activity 2）
///             --open-menu <路径>     启动后点开菜单栏里的演示图标，把菜单窗口编号写进文件，供截菜单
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
    /// 浅色网页背景：不管应用是浅色还是深色，舞台都是白底（看"深色应用配浅色内容"）。
    var brightWall = false
    /// 深色背景：不管应用外观，舞台都是近黑（看"浅色应用配深色内容"）。
    var nightWall = false
    var reduceMotion = false
    var reduceTransparency = false
    var page: String?
    var usePanel = false
    var modelReleased = false
    var hotkeyBroken = false
    /// 菜单和设置里的省电模式一开始就是打开的。
    var powerSaving = false
    /// 菜单栏菜单显示哪种状态（`DemoModel.activities` 的下标）。
    var menuActivity = 0
    /// 菜单里模拟"录音途中改了省电模式"：这次听写开始时用的是另一个值。
    var menuNextTime = false
    /// 启动后自动点开菜单栏里的演示图标，并把菜单窗口的编号写进这个文件（供 screencapture -l 截菜单）。
    var openMenuFile: String?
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
            case "--wall":
                let w = it.next()
                busyWall = w == "busy"
                brightWall = w == "bright"
                nightWall = w == "night"
            case "--reduce-motion": reduceMotion = true
            case "--reduce-transparency": reduceTransparency = true
            case "--page": page = it.next()
            case "--panel": usePanel = true
            case "--released": modelReleased = true
            case "--hotkey-broken": hotkeyBroken = true
            case "--power-saving": powerSaving = true
            case "--menu-activity": menuActivity = it.next().flatMap(Int.init) ?? 0
            case "--menu-next-time": menuNextTime = true
            case "--open-menu": openMenuFile = it.next()
            case "--window-id-file": windowIDFile = it.next()
            default: break
            }
        }
    }
}
