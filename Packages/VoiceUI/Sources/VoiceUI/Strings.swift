import Foundation

/// 界面文案。全部集中在这里，经字符串目录 `Resources/Localizable.xcstrings` 管理；源语言是简体中文，键就是中文原文。
///
/// 约定：
/// - 新增文案只在这个文件里写 `String(localized: "…", bundle: .module)`，然后运行
///   `python3 Packages/VoiceUI/Scripts/sync-strings.py` 把键同步进字符串目录；
/// - 插值一律传 `String`（数字先格式化好），键里对应 `%@`。
enum Strings {
    // MARK: 浮窗

    enum HUD {
        static var loading: String { String(localized: "加载中…", bundle: .module) }
        static func loading(percent: String) -> String { String(localized: "加载中 \(percent)%", bundle: .module) }
        static var emptyResult: String { String(localized: "没有识别到文字", bundle: .module) }
        static var recognizing: String { String(localized: "正在识别…", bundle: .module) }
        /// 省电模式聆听时卡片上的字。
        static var listening: String { String(localized: "正在听", bundle: .module) }
        static var copied: String { String(localized: "已复制", bundle: .module) }
        static var copiedHint: String { String(localized: "，请在 30 秒内按 ⌘V 粘贴", bundle: .module) }
        static var copiedComposingHint: String { String(localized: "，请先结束组字，并在 30 秒内按 ⌘V 粘贴", bundle: .module) }
        static var copiedTargetHint: String { String(localized: "，请先确认输入位置，并在 30 秒内按 ⌘V 粘贴", bundle: .module) }
        static var retry: String { String(localized: "重试", bundle: .module) }
        static var discard: String { String(localized: "丢弃这次录音", bundle: .module) }

        static var recognitionFailed: String { String(localized: "识别失败", bundle: .module) }
        static var microphoneInterrupted: String { String(localized: "麦克风断开", bundle: .module) }
        static var microphoneUnavailable: String { String(localized: "麦克风不可用", bundle: .module) }
        static var modelUnavailable: String { String(localized: "模型未就绪", bundle: .module) }
        static var recordingKept: String { String(localized: "录音已保留", bundle: .module) }
        static func recordingKept(duration: String) -> String { String(localized: "已保留 \(duration)", bundle: .module) }

        // 旁白
        static var a11yLoading: String { String(localized: "模型加载中，已在录音", bundle: .module) }
        static var a11yListening: String { String(localized: "正在聆听", bundle: .module) }
        static var a11yListeningPowerSaving: String { String(localized: "正在听，说完后一次出字", bundle: .module) }
        static var a11yProcessing: String { String(localized: "正在处理", bundle: .module) }
        static var a11yTyped: String { String(localized: "已输入", bundle: .module) }
    }

    // MARK: 模型档位

    enum Engine {
        static var full: String { String(localized: "完整", bundle: .module) }
        static var fullNote: String { String(localized: "更准，占内存多一些", bundle: .module) }
        static var light: String { String(localized: "轻型", bundle: .module) }
        static var lightNote: String { String(localized: "更快，占内存少", bundle: .module) }
        static var notInstalled: String { String(localized: "未安装", bundle: .module) }
        static var notLoaded: String { String(localized: "未加载", bundle: .module) }
        static var notLoadedNote: String { String(localized: "用时自动加载", bundle: .module) }
        static func loadFailed(_ why: String) -> String { String(localized: "加载失败：\(why)", bundle: .module) }
    }

    // MARK: 菜单栏

    enum Menu {
        static var statusReady: String { String(localized: "就绪 · 在本机识别", bundle: .module) }
        static var statusLoading: String { String(localized: "模型加载中…", bundle: .module) }
        static func statusLoading(percent: String) -> String { String(localized: "模型加载中 \(percent)%", bundle: .module) }
        static var statusListening: String { String(localized: "正在聆听 · Esc 取消", bundle: .module) }
        static var statusProcessing: String { String(localized: "正在处理…", bundle: .module) }
        static var statusNoModel: String { String(localized: "还没有可用的识别模型", bundle: .module) }
        static func statusNeedsAttention(_ what: String) -> String { String(localized: "需要处理：\(what)", bundle: .module) }

        static var start: String { String(localized: "开始听写", bundle: .module) }
        static var stop: String { String(localized: "结束听写", bundle: .module) }
        static var engines: String { String(localized: "识别引擎", bundle: .module) }
        static var powerSaving: String { String(localized: "省电模式", bundle: .module) }
        static var powerSavingNote: String { String(localized: "说完后一次出字", bundle: .module) }
        static var powerSavingNextTime: String { String(localized: "下次听写生效", bundle: .module) }
        static var microphones: String { String(localized: "麦克风", bundle: .module) }
        static var systemDefaultMicrophone: String { String(localized: "系统默认", bundle: .module) }
        static var settings: String { String(localized: "设置…", bundle: .module) }
        static var quit: String { String(localized: "退出 Cyano", bundle: .module) }
        static var a11yIcon: String { String(localized: "Cyano 语音输入", bundle: .module) }
    }

    // MARK: 快捷键

    enum Hotkey {
        static var fnSystemAction: String { String(localized: "fn（地球仪键）可能同时触发系统设置中为它指定的动作。", bundle: .module) }
        static var left: String { String(localized: "左", bundle: .module) }
        static var right: String { String(localized: "右", bundle: .module) }
        static var globeKey: String { String(localized: "fn（地球仪键）", bundle: .module) }
        static var hold: String { String(localized: "按住", bundle: .module) }
        static var none: String { String(localized: "未设置", bundle: .module) }

        static var modeMultiTap: String { String(localized: "连按修饰键", bundle: .module) }
        static var modeCombo: String { String(localized: "组合键", bundle: .module) }
        static var modeHold: String { String(localized: "长按", bundle: .module) }

        static var twice: String { String(localized: "两次", bundle: .module) }
        static var thrice: String { String(localized: "三次", bundle: .module) }
        static func seconds(_ value: String) -> String { String(localized: "\(value) 秒", bundle: .module) }
        static func times(_ count: String) -> String { String(localized: "\(count) 次", bundle: .module) }
        static func instructionMultiTap(times: String, key: String) -> String { String(localized: "连按\(times)\(key)", bundle: .module) }
        static func instructionCombo(_ combo: String) -> String { String(localized: "按 \(combo)", bundle: .module) }
        static func instructionHold(key: String) -> String { String(localized: "按住\(key)", bundle: .module) }

        static func hintMultiTap(interval: String, times: String, key: String, symbol: String) -> String {
            String(localized: "\(interval) 秒内连按\(times)\(key) 开始说话，再连按\(times)结束；输入完成前按 Esc 取消。单按 \(symbol) 和 \(symbol) 组合键照常给其他应用。", bundle: .module)
        }

        static var hintCombo: String { String(localized: "按一下开始说话，再按一下结束；输入完成前按 Esc 取消。组合键不需要额外权限。", bundle: .module) }
        static func hintHold(key: String, duration: String) -> String {
            String(localized: "按住\(key) 超过 \(duration) 秒开始说话，松开即结束；短按不触发，原按键照常可用。", bundle: .module)
        }

        static var needsInputMonitoring: String { String(localized: "连按和长按需要“输入监控”权限；没有授权时只有组合键生效。", bundle: .module) }
        static var allOff: String { String(localized: "三种方式都关掉了：现在只能从菜单栏开始听写。", bundle: .module) }
        static var comboNeedsModifier: String { String(localized: "组合键至少要带一个修饰键（⌘ ⌥ ⌃ ⇧）。", bundle: .module) }
        static var recorderPrompt: String { String(localized: "按下新的组合键…", bundle: .module) }
        static var recorderIdle: String { String(localized: "点一下再按新组合", bundle: .module) }
        static var record: String { String(localized: "录制", bundle: .module) }
        static var cancelRecord: String { String(localized: "取消", bundle: .module) }
    }

    // MARK: 设置

    enum Settings {
        static var windowTitle: String { String(localized: "Cyano 语音输入设置", bundle: .module) }
        static var general: String { String(localized: "通用", bundle: .module) }
        static var recognition: String { String(localized: "识别与输入", bundle: .module) }
        static var text: String { String(localized: "文本处理", bundle: .module) }
        static var permissions: String { String(localized: "权限", bundle: .module) }
        static var about: String { String(localized: "关于", bundle: .module) }

        // 通用
        static var hudPosition: String { String(localized: "浮窗位置", bundle: .module) }
        static var positionCaret: String { String(localized: "跟随文字光标", bundle: .module) }
        static var positionCaretNote: String { String(localized: "出现在正在输入的地方；拿不到光标位置时改到屏幕底部", bundle: .module) }
        static var positionDock: String { String(localized: "固定在屏幕底部", bundle: .module) }
        static var positionDockNote: String { String(localized: "程序坞上方正中，不跟随光标", bundle: .module) }
        static var delivery: String { String(localized: "文字输入", bundle: .module) }
        static var startup: String { String(localized: "启动", bundle: .module) }
        static var temporaryClipboardOnly: String { String(localized: "仅临时复制结果", bundle: .module) }
        static var temporaryClipboardNote: String { String(localized: "需要手动粘贴。临时内容最多保留 30 秒。如果剪贴板未被再次改写，届时恢复原内容。", bundle: .module) }
        static var resetData: String { String(localized: "清空本应用的全部数据", bundle: .module) }
        static var resetDataNote: String { String(localized: "会取消当前听写，清空本应用保存的设置和词表，恢复默认值。", bundle: .module) }
        static var cancel: String { String(localized: "取消", bundle: .module) }
        static var checkInputLevel: String { String(localized: "检查输入电平", bundle: .module) }
        static var microphonePrivacyNote: String { String(localized: "麦克风仅在听写或主动检查电平时开启。检查只显示音量。", bundle: .module) }
        static var unavailableMicrophone: String { String(localized: "所选设备暂不可用", bundle: .module) }
        static var launchAtLogin: String { String(localized: "登录时打开", bundle: .module) }

        // 识别与输入
        static var engine: String { String(localized: "识别引擎", bundle: .module) }
        static var hotkey: String { String(localized: "快捷键", bundle: .module) }
        static var hotkeyToggle: String { String(localized: "开始 / 结束听写", bundle: .module) }
        static var triggerMode: String { String(localized: "触发方式", bundle: .module) }
        static var enabled: String { String(localized: "启用", bundle: .module) }
        static var key: String { String(localized: "按键", bundle: .module) }
        static var keyNote: String { String(localized: "左右分开识别", bundle: .module) }
        static var tapCount: String { String(localized: "次数", bundle: .module) }
        static var holdDuration: String { String(localized: "按住超过", bundle: .module) }
        static var combo: String { String(localized: "组合键", bundle: .module) }
        static var microphone: String { String(localized: "麦克风", bundle: .module) }
        static var inputDevice: String { String(localized: "输入设备", bundle: .module) }
        static func systemDefault(_ name: String) -> String { String(localized: "系统默认（\(name)）", bundle: .module) }
        static var inputLevel: String { String(localized: "输入电平", bundle: .module) }

        // 模型状态
        static var modelReady: String { String(localized: "已就绪", bundle: .module) }
        static var modelLoaded: String { String(localized: "已加载", bundle: .module) }
        static var modelReleased: String { String(localized: "已释放", bundle: .module) }
        static func memoryUsage(_ size: String) -> String { String(localized: "占用内存 \(size)", bundle: .module) }
        static var modelReleasedNote: String { String(localized: "不占内存，用时自动加载", bundle: .module) }

        // 闲置后释放内存
        static var idleRelease: String { String(localized: "闲置后释放内存", bundle: .module) }
        static var powerSaving: String { String(localized: "省电模式", bundle: .module) }
        static var powerSavingNote: String { String(localized: "打开后录音时只显示收音情况，不显示边说边出的文字，更省电。", bundle: .module) }
        static var idleReleaseNote: String { String(localized: "释放后下次按快捷键会自动重新加载，约半秒，期间说的话不会丢。", bundle: .module) }
        static var idle30Seconds: String { String(localized: "30 秒", bundle: .module) }
        static var idle1Minute: String { String(localized: "1 分钟", bundle: .module) }
        static var idle5Minutes: String { String(localized: "5 分钟", bundle: .module) }
        static var idle15Minutes: String { String(localized: "15 分钟", bundle: .module) }
        static var idle1Hour: String { String(localized: "1 小时", bundle: .module) }
        static var idleNever: String { String(localized: "从不", bundle: .module) }
        static var modelLoading: String { String(localized: "加载中", bundle: .module) }

        // 文本处理
        static var cleanup: String { String(localized: "整理", bundle: .module) }
        static var removeFillers: String { String(localized: "去掉填充词", bundle: .module) }
        static var removeFillersNote: String { String(localized: "如“嗯”“呃”“那个”", bundle: .module) }
        static var removeRepeats: String { String(localized: "去掉重复词", bundle: .module) }
        static var removeRepeatsNote: String { String(localized: "如“我我我想”改为“我想”", bundle: .module) }
        static var punctuation: String { String(localized: "标点", bundle: .module) }
        static var punctuationKeep: String { String(localized: "保持识别结果", bundle: .module) }
        static var punctuationFullWidth: String { String(localized: "中文全角", bundle: .module) }
        static var punctuationHalfWidth: String { String(localized: "英文半角", bundle: .module) }
        static var trailingPeriod: String { String(localized: "去掉句末句号", bundle: .module) }
        static var replacements: String { String(localized: "替换词表", bundle: .module) }
        static var replacementsNote: String { String(localized: "识别结果里出现左边的写法时换成右边的。预览和最终结果用同一套规则。", bundle: .module) }
        static var replacementFrom: String { String(localized: "听到的写法", bundle: .module) }
        static var replacementTo: String { String(localized: "换成", bundle: .module) }
        static var addReplacement: String { String(localized: "添加一条", bundle: .module) }
        static var removeReplacement: String { String(localized: "删除这一条", bundle: .module) }
        static var noReplacements: String { String(localized: "还没有替换词", bundle: .module) }

        // 权限
        static var permissionsNote: String { String(localized: "授权在“系统设置 › 隐私与安全性”里管理。改动后回到这里会自动刷新。", bundle: .module) }
        static var openSystemSettings: String { String(localized: "打开系统设置", bundle: .module) }
        static var allow: String { String(localized: "允许", bundle: .module) }
        static var granted: String { String(localized: "已允许", bundle: .module) }
        static var showOnboarding: String { String(localized: "重新打开首次引导", bundle: .module) }

        // 关于
        static var appName: String { String(localized: "Cyano 语音输入", bundle: .module) }
        static func version(_ v: String) -> String { String(localized: "版本 \(v)", bundle: .module) }
        static var tagline: String { String(localized: "给 Mac 定制的本地语音输入法，识别全部在这台 Mac 上完成。", bundle: .module) }
        static var website: String { String(localized: "项目主页", bundle: .module) }
        static var thirdPartyNotices: String { String(localized: "第三方声明", bundle: .module) }
        static var thirdPartyNoticesNote: String { String(localized: "随应用一起提供的模型和开源库的名称、来源和许可证。", bundle: .module) }
        static var noThirdPartyNotices: String { String(localized: "暂无内容", bundle: .module) }
        static func license(_ name: String) -> String { String(localized: "许可证：\(name)", bundle: .module) }
    }

    // MARK: 权限名称

    enum Permission {
        static var microphone: String { String(localized: "麦克风", bundle: .module) }
        static var microphoneWhy: String { String(localized: "用来听你说话", bundle: .module) }
        static var accessibility: String { String(localized: "辅助功能", bundle: .module) }
        static var accessibilityWhy: String { String(localized: "把文字输入到当前光标处，并让浮窗跟随光标", bundle: .module) }
        static var inputMonitoring: String { String(localized: "输入监控", bundle: .module) }
        static var inputMonitoringWhy: String { String(localized: "识别连按和长按修饰键；不允许时改用组合键", bundle: .module) }
        static var optional: String { String(localized: "可选", bundle: .module) }
    }

    // MARK: 首次引导

    enum Onboarding {
        static var title: String { String(localized: "欢迎使用 Cyano 语音输入", bundle: .module) }
        static var subtitle: String { String(localized: "识别全部在这台 Mac 上完成，声音不会离开设备。", bundle: .module) }

        static func footerHint(hotkey: String) -> String { String(localized: "准备好后，\(hotkey) 开始说话", bundle: .module) }
        static var later: String { String(localized: "稍后", bundle: .module) }
        static var next: String { String(localized: "继续", bundle: .module) }
        static var done: String { String(localized: "开始使用", bundle: .module) }
    }
}

/// 给 App 用的几句文案（窗口标题等）。其余文案都在界面内部，不对外。
public enum VoiceUIText {
    /// 设置窗口的标题。
    public static var settingsWindowTitle: String { Strings.Settings.windowTitle }
    /// 应用名。
    public static var appName: String { Strings.Settings.appName }
}
