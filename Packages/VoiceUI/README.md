# VoiceUI

Cyano Voice Typing 的界面：浮窗（方向 C · 光标气泡）、菜单栏图标与菜单、设置窗口、首次引导。SwiftUI，最低 macOS 26。

只依赖系统框架，不依赖 `VoiceCore`、`VoiceEngines`、`SystemKit`，没有第三方依赖。界面全部由本包自己定义的朴素值类型和回调驱动：不录音、不识别、不查权限、不读写设置存储、不摆窗口。这些由 `App/` 组装时接上。

视觉规格以 `Design/samples/c/index.html?part=spec` 为准，色板以 `Design/logo/README.md` 第 2 节为准。

## 目录

| 位置 | 内容 |
| --- | --- |
| `Sources/VoiceUI/Theme/` | `Palette` 颜色、`HUDMetrics` 尺寸、`Typography` 字号、`HUDMotion` 每条衔接的时长曲线、`GlassSurface` 玻璃表面 |
| `Sources/VoiceUI/HUD/` | 浮窗：`HUDState`（输入）、`HUDPresentation` / `HUDTransition` / `HUDLayout`（纯逻辑）、`HUDModel`（状态持有者）、`HUDView` 及圆点、卡片、预览文字 |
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

- **浮窗**：选一条时间线点"播放"，浮窗按真实使用的顺序自动走一遍；"全部连播"把六条时间线连起来，覆盖所有状态。可调速度（放慢到 0.1× 看衔接）、背景（花哨壁纸、浅色网页、深色背景，后两种不随应用外观变，用来看"深色应用配浅色内容"这类情形）、摆法（光标下方 / 光标上方 / 屏幕底部）、壁纸、外观、"减弱动态效果"、"降低透明度"。勾"用真的浮窗显示"会把浮窗放进一个不抢焦点的透明面板，浮在所有窗口之上。
- **菜单栏**：图标四态；窗口里有一个能点开的菜单，屏幕右上角菜单栏里也有一个真的图标。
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

#### C-03 改了哪些字段（系统线照这张表改 `App/Sources/AppModel+Interface.swift`）

模型随安装包自带、界面上只叫"完整""轻型"（D25）。旧写法都还能编译，但标成了"已弃用"，编译时会提示改成新写法；改完后下一轮可以把旧写法删掉。

| 位置 | 改成 | 旧写法（已弃用） |
| --- | --- | --- |
| 引擎 | `EngineOption(id:tier:state:sizeLabel:memoryBytes:)`，`tier` 传 `.full`（完整）或 `.light`（轻型），名称和说明由界面给："完整 · 更准，占内存多一些""轻型 · 更快，占内存少" | `EngineOption(id:title:detail:…)`：会把"千问 1.7B（8 位）"这类名字带到界面上 |
| 引擎状态 | 没有下载了：`.downloading` 已删除。`.notDownloaded` 只表示"安装包里缺这个模型"（开发期才会有），显示"未安装"、不可选；`.downloaded` 显示"未加载 · 用时自动加载"；`.failed(message:)` 显示"加载失败：…"，不再有"重新下载"按钮 | — |
| 设置回调 | `SettingsActions(requestPermission:setLevelMonitoring:showOnboarding:open:)` | 带 `downloadEngine:` `cancelDownload:` 的那个：两个下载回调被忽略 |
| 快捷键不可用的原因 | **新增** `SettingsStatus.hotkeyIssue: String?`：一句话，比如"“⌥ Space”不可用：已被占用。仍使用 右 ⌘ ×2"；能用时传 nil。显示在"快捷键"分组里、紧挨着当前快捷键。App 现有的 `hotkeyError` 可以直接传进来。三种方式全关时界面自己会提示，不用传 | — |
| 第三方声明 | **新增** `SettingsStatus.thirdPartyNotices: [ThirdPartyNotice]`，每条是 `ThirdPartyNotice(name:source:license:text:)`：名称、来源或版权行、许可证名、许可证全文。显示在"关于 › 第三方声明"，可滚动、可选中复制。这是界面上唯一出现模型名字的地方。想直接打开这一页：`SettingsView(…, opensThirdPartyNotices: true)` | `SettingsLink.acknowledgements`：界面不再发出，留着只为 App 现有的 `switch` 能编译 |
| 首次引导 | `OnboardingState(permissions:hotkeyInstruction:)`；必需的权限（麦克风、辅助功能）都给了就能继续 | 带 `model:` 的那个：`model` 被忽略，`OnboardingModelStatus` 整个类型已弃用 |
| 引导回调 | `OnboardingActions(requestPermission:later:finish:)` | 带 `prepareModel:` 的那个：被忽略 |

界面上不出现"千问"、参数量、位数：有一项单元测试把所有样例和档位文案扫一遍（`noModelNamesInUI`）。App 自己拼的文字（比如菜单栏"需要处理：…"、`failed(message:)` 的原因、`hotkeyIssue`）界面原样显示，也请不要带模型名。

模型按需加载、闲置释放：`SettingsValues.modelIdleRelease`（`ModelIdleRelease`：30 秒〔默认〕、1 分钟、5 分钟、15 分钟、1 小时、从不；`seconds` 给出秒数，"从不"为 nil）是用户选的释放时间，计时和释放由 App / 核心线做。模型的现状由 App 写进 `SettingsStatus.engines`：加载着是 `.ready` 并在 `memoryBytes` 填实测占用（界面显示"已加载 · 占用内存 2.1 GB"），闲置释放后改成 `.released`、`memoryBytes` 置 nil（界面显示"已释放 · 不占内存，用时自动加载"）。

`SettingsValues` 里的 `HotkeySettings` 和系统线的 `HotkeyConfiguration` 三种触发方式一一对应（`multiTap` / `combo` / `hold`，各自有 `isEnabled`）；`PermissionKind` 和系统线同名类型一一对应。

## 实测得到的几条经验（macOS 27.2）

- 内容要放在玻璃"里面"（对内容本身用 `glassEffect`）。把玻璃做成内容背后的一层再放进 `GlassEffectContainer`，玻璃会盖住内容。
- 给玻璃视图的移除过渡单独挂动画（`AnyTransition.animation`），玻璃外形不会跟着缩，只原地淡掉。所以卡片的长出和缩回都只用外层 `withAnimation` 的那一条动画。
- 玻璃里的内容会被玻璃外形裁切。出字时卡片宽度要跟得快（140ms），否则新字会被卡片边缘挡住。
- 圆点和卡片放在同一个 `GlassEffectContainer` 里、间距 6：卡片长出和缩回时两块玻璃会流动相连，静止时互不粘连。
- 玻璃的明暗跟着背后的内容走，不跟着应用外观走：深色模式的玻璃叠在白色网页上会变成浅灰（实测亮度 0.53），深色模式的浅灰字只剩 1.1:1。系统的分层文字样式（`.secondary` 等）在自定义玻璃上并不会因此翻成深色字。做法是在玻璃里垫一层跟应用外观走的薄底（`Palette.glassScrim`，深色 72%、浅色 65%），再用浮窗专用的文字色 `Palette.HUDInk`。实测各组合对比度见 `coordination/reports/C-03-ui-fixes.md`。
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
