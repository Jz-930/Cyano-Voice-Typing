# VoiceUI

Cyano Voice Typing 的界面：浮窗（方向 C · 光标气泡）、菜单栏图标与菜单、设置窗口、首次引导。SwiftUI，最低 macOS 26。

只依赖系统框架，不依赖 `VoiceCore`、`VoiceEngines`、`SystemKit`，没有第三方依赖。界面全部由本包自己定义的朴素值类型和回调驱动：不录音、不识别、不查权限、不读写设置存储、不摆窗口。这些由 `App/` 组装时接上。

视觉规格以 `Design/samples/c/index.html?part=spec` 为准，色板以 `Design/logo/README.md` 第 2 节为准。

## 目录

| 位置 | 内容 |
| --- | --- |
| `Sources/VoiceUI/Theme/` | `Palette` 颜色、`HUDMetrics` 尺寸、`Typography` 字号、`HUDMotion` 每条衔接的时长曲线、`GlassSurface` 玻璃表面 |
| `Sources/VoiceUI/HUD/` | 浮窗：`HUDState`（输入）、`HUDPresentation` / `HUDTransition` / `HUDLayout` / `HUDLevel`（纯逻辑）、`HUDModel`（状态持有者）、`HUDView` 及圆点、卡片、预览文字 |
| `Sources/VoiceUI/MenuBar/` | `MenuBarState`、`MenuBarMenu`（菜单内容）、`MenuBarLabel` / `MenuBarIcon`（图标四态） |
| `Sources/VoiceUI/Settings/` | `SettingsValues` / `SettingsStatus` / `SettingsActions`、`SettingsView`（五页）、快捷键类型与 `HotkeyDisplay` |
| `Sources/VoiceUI/Onboarding/` | `OnboardingState`、`OnboardingView` |
| `Sources/VoiceUI/Shared/` | 菜单、设置、引导共用的类型：`EngineOption`、`MicrophoneOption`、`PermissionKind` 等 |
| `Sources/VoiceUI/Strings.swift`、`Resources/Localizable.xcstrings` | 文案和字符串目录（源语言简体中文） |
| `Sources/VoiceUI/Resources/Brand.xcassets`、`Theme/BrandAssets.swift` | 从 `Design/logo/` 复制来的菜单栏模板图标、应用图标（亮暗），和取用它们的唯一入口 |
| `Sources/VoiceUIDemo/` | 演示程序 |
| `Tests/VoiceUITests/` | 纯逻辑的单元测试 |
| `Scripts/` | `build.sh`、`test.sh`、`shot.sh`（给演示窗口截图）、`sync-strings.py` |

## 构建、测试、看演示

一律用 `xcodebuild`（脚本里已包好）。产物和日志在仓库根的 `build/` 下，不入库。

```bash
Packages/VoiceUI/Scripts/build.sh
```

```bash
Packages/VoiceUI/Scripts/test.sh
```

```bash
build/voiceui/Build/Products/Debug/VoiceUIDemo
```

演示程序有四页（窗口顶部切换，或菜单栏"演示"菜单、⌘1–⌘4）：

- **浮窗**：选一条时间线点"播放"，浮窗按真实使用的顺序自动走一遍；"全部连播"把七条时间线连起来，覆盖所有状态。"省电模式"那条是 0.2 新加的（也可用 `--timeline powerSaving` 直接放），"直接看某个状态"下面一行是省电模式的四个状态。可调速度（放慢到 0.1× 看衔接）、背景（花哨壁纸、浅色网页、深色背景，后两种不随应用外观变，用来看"深色应用配浅色内容"这类情形）、摆法（光标下方 / 光标上方 / 屏幕底部）、壁纸、外观、"减弱动态效果"、"降低透明度"。勾"用真的浮窗显示"会把浮窗放进一个不抢焦点的透明面板，浮在所有窗口之上。
- **菜单栏**：图标四态；窗口里有一个能点开的菜单（含"省电模式"开关，切到"聆听中"后再改开关能看到"下次听写生效"），屏幕右上角菜单栏里也有一个真的图标（`--power-saving`、`--menu-activity 2 --menu-next-time` 改它的状态，`--open-menu <文件>` 启动后自动点开它并把菜单窗口编号写进文件，供 `screencapture -l` 截菜单）。
- **设置窗口**、**首次引导**：按钮点了只改演示里的假状态。

启动参数见 `Sources/VoiceUIDemo/DemoOptions.swift`，可用来直接打开某个状态。在 Xcode 里打开本目录的 `Package.swift`，每个界面都有 `#Preview`。

## 给 App 的接法

### 浮窗

```swift
let hud = HUDModel(actions: HUDActions(
    retry: { session.retry() },      // 点"重试"
    cancel: { session.cancel() },    // 点"×"
    closed: { }                      // 收起动画放完
))
hud.onScreenChange = { visible in visible ? host.show() : host.hide() }
host.setContent(HUDView(model: hud))   // 内容尺寸恒为 HUDMetrics.canvasSize，窗口不用跟着改大小

// 会话状态每变一次：
hud.update(HUDState(phase: .listening, previewText: preview, model: .ready,
                    inputLevel: level, placement: placement))
```

状态映射：

| 会话里发生了什么 | `HUDState` |
| --- | --- |
| 按下快捷键，开始录音 | `phase = .listening`；模型没就绪时 `model = .loading(progress:)`，就绪后改 `.ready` |
| 出预览（已过文本后处理） | 改 `previewText` |
| 音量变化 | 改 `inputLevel`（0…1） |
| 再按一次（立刻） | `phase = .processing` |
| 文字已输入 | `phase = .delivered(.typed)`，600ms 后自动收起 |
| 改为复制到剪贴板 | `phase = .delivered(.copiedToClipboard)`，2.4 秒后自动收起 |
| 识别失败、麦克风中断 | `phase = .failed(HUDFailure(reason:canRetry:retainedSeconds:))`，不自动收起 |
| Esc 取消 | `phase = .hidden` |

窗口怎么摆（窗口机制在系统线，这里只给算好的结果）：

- 摆法：`HUDLayout.placement(caretRect:visibleFrame:)`。拿不到光标框传 nil，得到 `.aboveDock`（屏幕底部正中、程序坞上方，D17）。固定位置只有这一种，没有放在屏幕上方的摆法。用户在设置里选了固定位置时用 `HUDPositionPreference.placement(caretAvailable:caretFitsBelow:)`。把结果写进 `HUDState.placement`。
- 窗口框：`HUDLayout.windowFrame(placement:caretRect:visibleFrame:)`，AppKit 全局坐标，大小恒为画布大小。跟随光标时内容左缘对齐光标。
- 鼠标：`HUDPresentation(state).acceptsMouse` 为 false 时把窗口设成 `ignoresMouseEvents = true`，免得透明的画布挡住下面的应用；为 true（带"重试"按钮）时放开。
- `HUDModel.isOnScreen` 从出现到收起动画放完一直为 true，按它显示和撤掉窗口。

### 菜单栏

```swift
MenuBarExtra {
    MenuBarMenu(state: menuState, actions: menuActions)
} label: {
    MenuBarLabel(style: menuState.iconStyle)
}
.menuBarExtraStyle(.menu)
```

### 设置窗口、首次引导

```swift
Window(VoiceUIText.settingsWindowTitle, id: "settings") {
    SettingsView(values: $values, status: status, actions: settingsActions)
}
.windowResizability(.contentSize)

OnboardingView(state: onboardingState, actions: onboardingActions)   // 宽 560，放进自己的窗口
```

#### 应用如何接入模型、快捷键与许可声明

模型随安装包自带。界面上只使用「完整」和「轻型」，模型名称和许可由关于页展示。

| 位置 | App 接入 |
| --- | --- |
| 引擎选项 | `EngineOption(id:tier:state:sizeLabel:memoryBytes:)`；`tier` 为 `.full` 或 `.light` |
| 引擎状态 | `.notDownloaded` 表示安装包缺少模型，`.downloaded` 表示已安装、用时加载；`.failed(message:)` 显示本地化的失败说明 |
| 设置回调 | `SettingsActions` 接入权限、主动电平检查、组合键录制、清空数据、引导及项目主页 |
| 快捷键反馈 | `SettingsStatus.hotkeyIssue` 提供冲突或权限说明；`setShortcutCapture` 让 App 在录制组合键时暂停全局快捷键 |
| 第三方声明 | `SettingsStatus.thirdPartyNotices` 提供名称、来源、许可证和全文；`SettingsView(…, opensThirdPartyNotices: true)` 可直接打开声明页 |
| 首次引导 | `OnboardingState(permissions:hotkeyInstruction:)` 只显示权限；麦克风和辅助功能为必需项 |

界面上不出现"千问"、参数量、位数：有一项单元测试把所有样例和档位文案扫一遍（`noModelNamesInUI`）。App 自己拼的文字（比如菜单栏"需要处理：…"、`failed(message:)` 的原因、`hotkeyIssue`）界面原样显示，也请不要带模型名。

模型按需加载、闲置释放：`SettingsValues.modelIdleRelease`（`ModelIdleRelease`：30 秒〔默认〕、1 分钟、5 分钟、15 分钟、1 小时、从不；`seconds` 给出秒数，"从不"为 nil）是用户选的释放时间，计时和释放由 App / 核心线做。模型的现状由 App 写进 `SettingsStatus.engines`：加载着是 `.ready` 并在 `memoryBytes` 填实测占用（界面显示"已加载 · 占用内存 2.1 GB"），闲置释放后改成 `.released`、`memoryBytes` 置 nil（界面显示"已释放 · 不占内存，用时自动加载"）。

`SettingsValues` 里的 `HotkeySettings` 和系统线的 `HotkeyConfiguration` 三种触发方式一一对应（`multiTap` / `combo` / `hold`，各自有 `isEnabled`）；`PermissionKind` 和系统线同名类型一一对应。

## 0.2 的接法（C-04 能效版）

这一轮只加省电相关的东西，0.1.1 的字段、回调、映射表都不变；新字段全有默认值，不传就是 0.1.1 的样子。

### 新增了什么

| 位置 | 新增 | 默认 | 说明 |
| --- | --- | --- | --- |
| `HUDState` | `powerSaving: Bool` | `false` | 这一次听写是不是省电模式。为 true 时聆听期间显示麦克风、"正在听"和三根音量条，`previewText` 不显示；处理中直接"正在识别…" |
| `HUDState` | `captureStarted: Bool` | `true` | 麦克风是否已真正开始收音。只影响省电模式的麦克风图形（没开始时淡，开始后变实） |
| `MenuBarState` | `powerSaving: Bool` | `false` | 菜单里"省电模式"的勾 |
| `MenuBarState` | `sessionPowerSaving: Bool?` | `nil` | 正在进行的这次听写用的值；和 `powerSaving` 不同时，菜单小字从"说完后一次出字"变成"下次听写生效" |
| `MenuBarActions` | `setPowerSaving: (Bool) -> Void` | 空 | 菜单里勾选 / 取消 |
| `SettingsValues` | `powerSaving: Bool` | `false` | 设置"识别与输入 › 识别引擎"里的同一个开关，经 `Binding` 改 |
| 纯逻辑 | `HUDLevel`、`HUDPresentation.frameLoops`、`HUDFrameLoop` | — | 音量分档、何时有逐帧动画；App 不用调，单测和排查用 |

### App 怎么传

```swift
// 浮窗（VoiceUIPanel.hudState 里，录音阶段）：
state.powerSaving = 这次听写开始时的 session.previewEnabled == false   // 录音途中改设置不影响这一次
state.captureStarted = 设备已经送出第一块音频                            // 已请求录音、设备还没出声时为 false
state.inputLevel = Double(controller.audioLevel)                          // 照旧，每块音频都可以传

// 菜单：
menuState.powerSaving = settings.powerSaving
menuState.sessionPowerSaving = 正在录音 ? 这次听写开始时的值 : nil
menuActions.setPowerSaving = { settings.powerSaving = $0 }               // 存设置；从下一次听写起生效

// 设置窗口：SettingsValues.powerSaving 和菜单是同一个设置，App 存取、迁移、"清空全部数据"后回到 false。
```

三种收音情况怎么映射（E-05 要核对的）：

| 会话里发生了什么 | `HUDState` | 省电模式下看到的 |
| --- | --- | --- |
| 按下快捷键、已请求录音，设备还没出声 | `phase = .listening`，`captureStarted = false` | 麦克风淡灰，"正在听"，音量条停在最低 |
| 设备真正开始收音 | `captureStarted = true`，`inputLevel` 跟着变 | 麦克风变实；说话时音量条升起、亮成墨绿，安静时落回、停住 |
| 模型还在加载（照旧在录） | `model = .loading(progress:)` | 圆点是虚线环慢转，卡片照样"正在听"加音量条；就绪后虚线环换成麦克风，卡片不动 |
| 设备中断 | `phase = .failed(HUDFailure(reason: .microphoneInterrupted, …))` | 和 0.1.1 一样：划掉的麦克风加"麦克风断开 · 已保留 0:09" |
| 再按一次结束 | `phase = .processing` | "正在识别…"加旋转弧，之后送达、复制、失败都和 0.1.1 一样 |

### 普通模式省了什么（App 什么都不用改）

- 聆听时圆点里的墨绿细环不再逐帧"呼吸"：外形只由音量决定，安静时停在 0.1.1 呼吸的中间样子（0.9 倍、不透明度 0.85），一帧都不画；有声音时照旧跟手（同一条弹簧），声音停了 0.6 秒慢慢落定再停住。
- 音量先分档（`HUDLevel`）：细环按 1/40 一档，音量条按分贝分四档。档位没变时 `HUDModel.update` 直接返回，不改 `state`、不触发重绘，所以 App 每块音频都传电平也没关系。`state.inputLevel` 因此是"最近一次显示出来的"音量。
- 剩下的循环动画都有刷新率上限：加载环、光带每秒 30 次，处理中旋转弧每秒 60 次（`HUDFrameLoop.frameRate`）。浮窗看不见（`phase = .hidden`）时圆点和卡片整个不在视图树里，没有任何逐帧动画。
- 实测（演示程序，同一台机器，`top` 每秒采样）：聆听、没说话时演示进程 CPU 从 0.1.1 的约 6.3% 降到 0.0%；省电模式安静时 0.0%；处理中约 7%（和 0.1.1 相同，只持续一两秒）。

### 旁白

阶段变了（出现、加载好、开始处理、送达、出错）时浮窗会让旁白念一句，用的是浮窗原有的无障碍标签；音量变化、出字、加载进度不念。

## 实测得到的几条经验（macOS 27.2）

- 内容要放在玻璃"里面"（对内容本身用 `glassEffect`）。把玻璃做成内容背后的一层再放进 `GlassEffectContainer`，玻璃会盖住内容。
- 给玻璃视图的移除过渡单独挂动画（`AnyTransition.animation`），玻璃外形不会跟着缩，只原地淡掉。所以卡片的长出和缩回都只用外层 `withAnimation` 的那一条动画。
- 玻璃里的内容会被玻璃外形裁切。出字时卡片宽度要跟得快（140ms），否则新字会被卡片边缘挡住。
- 圆点和卡片放在同一个 `GlassEffectContainer` 里、间距 6：卡片长出和缩回时两块玻璃会流动相连，静止时互不粘连。
- 玻璃的明暗跟着背后的内容走，不跟着应用外观走：深色模式的玻璃叠在白色网页上会变成浅灰（实测亮度 0.53），深色模式的浅灰字只剩 1.1:1。系统的分层文字样式（`.secondary` 等）在自定义玻璃上并不会因此翻成深色字。做法是在玻璃里垫一层跟应用外观走的薄底（`Palette.glassScrim`，深色 72%、浅色 65%），再用浮窗专用的文字色 `Palette.HUDInk`。实测各组合对比度见 `coordination/reports/C-03-ui-fixes.md`。
- `TimelineView(.animation)` 只要在视图树里就一直按屏幕刷新率重绘，哪怕画出来的东西没变：0.1.1 聆听时演示进程 CPU 常驻约 6%，去掉后为 0。`.animation(minimumInterval:)` 的上限是有效的，但不和帧数成比例（处理中 60 次约 7%，压到 5 次仍有约 5%），真正省电靠的是不需要时不放 `TimelineView`。
- 裸可执行文件带落单的启动参数时，AppKit 会把它当成要打开的文件而不开默认窗口；演示程序里用 `NSTreatUnknownArgumentsAsOpen = NO` 关掉了。

## 图标

界面里要显示标志的地方有三处：菜单栏图标、首次引导和设置"关于"页里的应用图标。都经 `BrandAssets` 按固定名字取：

| 名字 | 文件 | 来源 |
| --- | --- | --- |
| `MenuBarIcon` | `Resources/Brand.xcassets/MenuBarIcon.imageset/` | 主目录 `Design/logo/03-menubar/MenuBarIcon.imageset/` |
| `AppIconArt` | `Resources/Brand.xcassets/AppIconArt.imageset/`（亮、暗各一张） | 主目录 `Design/logo/02-app-icon/AppIcon-light.svg`、`AppIcon-dark.svg` |

换图标：把新文件按同样的文件名放进对应的 `.imageset` 替换掉，不用改代码。资源里没有这些文件时（整个 `Brand.xcassets` 不在也行）包照样能构建，菜单栏改用系统的麦克风符号，应用图标改成一块中性底加麦克风符号。应用本身的图标（程序坞里那个）在应用外壳的资源里，归系统线。

## 文案

所有文案在 `Strings.swift`，键就是中文原文。新增或改动后运行：

```bash
python3 Packages/VoiceUI/Scripts/sync-strings.py
```

加英文：在 Xcode 里打开 `Localizable.xcstrings` 添加语言即可，源码不用动。
