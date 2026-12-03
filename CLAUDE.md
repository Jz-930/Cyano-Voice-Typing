# CLAUDE.md

## 回复语言

用简体中文回复，代码注释与提交信息也用简体中文。

## 项目

**Cyano Voice Typing**：给 Mac 定制的原生语音输入法，识别全部在本机模型上完成。

- 只支持 Apple Silicon 与 macOS，用系统原生技术开发，不做跨平台。
- 全新项目，从头编写，界面重新设计。
- 注重效率、质量、稳定性、美观，四项都要做到位。
- 远端仓库：`https://github.com/Jz-930/Cyano-Voice-Typing`（**公开仓库**）。

## 参考项目（只读）

`reference/nextalk/` 是用户此前二次开发的 Linux / Windows 语音输入项目的本地克隆，来自**私有仓库**，已被 `.gitignore` 排除。

- 用途：了解产品行为、交互约定和踩过的坑。重点看 `win/docs/local-voice-framework.md`、`win/README_zh.md`、`win/CHANGELOG.md`、`11-10-updating.md`、`win/voice_capsule/lib/services/audio_inference_pipeline.dart`、`win/backend/qwen/asr_backend.py`。
- 不修改该目录，不把其中的源码、文档或素材复制进本仓库。本仓库是公开的，参考仓库是私有的。
- 那套代码是 Flutter + Python 后端的跨平台结构，本项目不沿用其架构，只借鉴行为与经验。

### 千问在 Mac 上的跑法：`~/Documents/Cyano-Text-work-Dev`（只读）

用户的另一个项目，已经在 Apple 芯片上用纯 Swift 跑通千问 Qwen3-ASR，没有 Python。**只读，不得修改该项目的任何文件。**

- 依赖：`soniqo/speech-swift`（Apache-2.0，固定提交 `acc12681e84cbeab885130fab740a8e3db95a5f1`）的 `Qwen3ASR`、`SpeechVAD`、`AudioCommon`，加 `ml-explore/mlx-swift` 0.31.6。
- 模型：Hugging Face 上的 `aufklarer/Qwen3-ASR-1.7B-MLX-8bit`（默认，约 2.3 GB）和 `-4bit`（约 2.1 GB）。
- 值得看的文件：`Packages/ScribeEngines/Package.swift`、`Sources/ScribeEngines/QwenRecognizer.swift`、`ModelStore.swift`，以及 `decisions.md` 的 D4、D8、D34。
- 它记录的经验：必须用 Xcode / `xcodebuild` 构建，`swift build` 不会生成 MLX 的 Metal 着色器库；MLX 缓存上限设 1 GiB；加载后预热没有带来速度好处，反而抬高内存峰值；整段长音频直接识别会严重退化，要按停顿切块。
- 该项目是整段转写，没有做边说边出的预览；预览要在本项目里另行设计（依赖库里有 `StreamingASR` 可参考）。

## 从参考项目继承的交互约定

这些是用户在旧项目里明确要求、新项目默认保留的行为，界面可以重做，行为不要丢：

- 按快捷键立即开始录音，模型未就绪时先把录音暂存，就绪后补送，不丢开头。
- 录音期间浮窗显示预览文字；预览只显示，不输入到目标应用。
- 再按一次快捷键结束：立刻给出"正在处理"的反馈，继续采集约 1 秒尾音，尾音计入最终识别。
- 最终文字只提交一次；提交完成前按 Esc 可取消，取消后迟到的结果不得影响下一次录音。
- 识别失败或麦克风中断时保留录音，可以直接重试，不需要重说。
- 模型加载、就绪、处理中的状态要真实反映，迟到的回调用会话代次隔离。
- 浮窗不抢焦点。
- 文本后处理（填充词、重复词、标点、自定义替换词表）对所有引擎一致，预览与最终结果走同一套规则。

## 工程约定

- 模型权重、虚拟环境、用户配置、录音、日志不进仓库。
- 自动测试不使用真实麦克风录音，不向用户正在使用的输入框注入文字；用模拟音频或隔离样本。
- 任何可能阻塞的调用（音频设备、模型加载、文件与网络）不放在主线程。
- 只改任务要求的内容，不顺手做无关的格式化。

## 开发环境

Mac17,13（M5 Pro，48 GB），macOS 27.2，Xcode 27.2，Swift 6.4。已有 `xcodegen`、`swiftformat`、`gh`、Homebrew。

## 已定的技术口径

- **语言与界面**：Swift，SwiftUI 加 AppKit。最低 macOS 26，仅 arm64。
- **工程**：`project.yml` 由 xcodegen 生成工程；功能代码放在 `Packages/` 下的本地 Swift 包。构建和测试一律用 `xcodebuild`，`swift build` 不生成 MLX 的 Metal 着色器库。
- **应用形态**：菜单栏常驻应用，不显示 Dock 图标；不启用 App Sandbox（要向其他应用输入文字）；启用 Hardened Runtime。
- **识别引擎**：`soniqo/speech-swift` 固定提交 `acc12681e84cbeab885130fab740a8e3db95a5f1` 加 `mlx-swift` 0.31.6。主力模型 `aufklarer/Qwen3-ASR-1.7B-MLX-8bit`；轻量模型暂定 `aufklarer/Qwen3-ASR-0.6B-MLX-8bit`，待实测确认。
- **预览**：录音时定时用同一个模型重识别已录部分，结束后用完整录音出最终结果。待实测确认。
- **文字输入**：默认写入剪贴板、模拟 ⌘V、再恢复剪贴板。
- **快捷键**：默认按一下开始、再按一下结束；同时支持按住说话。
- **开发用 Bundle ID**：`com.cyano.voicetyping.dev`。
- **开发用模型**：放主检出目录的 `models/`，不入库。

## 目录与分工

| 目录 | 内容 | 归哪条线 |
| --- | --- | --- |
| `Packages/VoiceCore/` | 不依赖模型库的纯逻辑：引擎接口、录音会话状态机、文本后处理、设置模型 | 核心线 |
| `Packages/VoiceEngines/` | 千问引擎、模型管理、音频采集 | 核心线 |
| `Tools/core/` | 核心线的测量和开发脚本 | 核心线 |
| `project.yml`、`App/` | 工程定义、应用外壳、各模块的组装 | 系统线 |
| `Packages/SystemKit/` | 全局快捷键、文字输入、权限、浮窗窗口机制 | 系统线 |
| `Tools/system/` | 系统线的脚本 | 系统线 |
| `Design/` | 视觉样张和设计稿 | 界面线 |
| `Packages/VoiceUI/` | SwiftUI 界面 | 界面线 |

`SystemKit` 和 `VoiceUI` 不依赖识别相关的包，由 `App/` 把各模块组装起来。包与包之间的接口要改，先经统筹。

## 多对话协作

这个项目用"一个统筹对话加几条工作线对话"的方式开发。

- 统筹只定路线、派工、审查、汇报，不动手写功能代码。
- 每条工作线只在上表中自己的目录里动手，在自己的 worktree 和分支上提交；不合并 `main`，不推送。
- 路线、各线交接说明、决定记录、各包报告在主检出目录的 `coordination/` 下，不入库。各线开工先读 `coordination/RULES.md` 和自己那份交接说明的页首。
