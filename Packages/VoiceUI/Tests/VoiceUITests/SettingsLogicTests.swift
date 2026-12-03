import AppKit
import Testing
@testable import VoiceUI

// 快捷键显示文字、菜单栏状态、设置与引导的纯逻辑。

@Suite("快捷键显示文字")
struct HotkeyDisplayTests {
    @Test("修饰键分左右的写法")
    func modifierLabels() {
        #expect(ModifierKeyChoice.rightCommand.shortLabel == "右 ⌘")
        #expect(ModifierKeyChoice.leftOption.shortLabel == "左 ⌥")
        #expect(ModifierKeyChoice.rightControl.shortLabel == "右 ⌃")
        #expect(ModifierKeyChoice.leftShift.shortLabel == "左 ⇧")
        #expect(ModifierKeyChoice.function.shortLabel == "fn")
        #expect(ModifierKeyChoice.rightCommand.menuLabel == "右 ⌘ Command")
        #expect(ModifierKeyChoice.leftControl.menuLabel == "左 ⌃ Control")
        #expect(ModifierKeyChoice.function.menuLabel == "fn（地球仪键）")
        #expect(ModifierKeyChoice.allCases.count == 9)
    }

    @Test("三种触发方式的一行写法")
    func labels() {
        #expect(HotkeyDisplay.label(MultiTapHotkey(key: .rightCommand, count: 2)) == "右 ⌘ ×2")
        #expect(HotkeyDisplay.label(MultiTapHotkey(key: .leftOption, count: 3)) == "左 ⌥ ×3")
        #expect(HotkeyDisplay.label(ComboHotkey()) == "⌥ Space")
        #expect(HotkeyDisplay.label(ComboHotkey(keyCode: 2, keyLabel: "D", modifiers: [.command, .shift, .control])) == "⌃ ⇧ ⌘ D")
        #expect(HotkeyDisplay.label(HoldHotkey(isEnabled: true, key: .rightOption)) == "右 ⌥ 按住")
    }

    @Test("键帽条的分段：后缀单独一段")
    func parts() {
        #expect(HotkeyDisplay.parts(MultiTapHotkey()) == [.key("右 ⌘"), .suffix("×2")])
        #expect(HotkeyDisplay.parts(ComboHotkey()) == [.key("⌥"), .key("Space")])
        #expect(HotkeyDisplay.parts(HoldHotkey(key: .function)) == [.key("fn"), .suffix("按住")])
    }

    @Test("默认：连按两次右 ⌘，另开 ⌥ Space，长按关闭（D201）")
    func defaults() {
        let d = HotkeySettings.default
        #expect(d.multiTap.isEnabled && d.multiTap.key == .rightCommand && d.multiTap.count == 2)
        #expect(d.multiTap.interval == 0.35)
        #expect(d.combo.isEnabled && d.combo.keyCode == 49 && d.combo.modifiers == [.option])
        #expect(!d.hold.isEnabled)
        #expect(d.needsInputMonitoring)
        #expect(HotkeyDisplay.summary(d) == "右 ⌘ ×2 / ⌥ Space")
        #expect(HotkeyDisplay.primaryLabel(d) == "右 ⌘ ×2")
    }

    @Test("汇总只列启用的；都没启用写“未设置”")
    func summary() {
        var s = HotkeySettings.default
        s.multiTap.isEnabled = false
        #expect(HotkeyDisplay.summary(s) == "⌥ Space")
        #expect(!s.needsInputMonitoring)
        s.hold.isEnabled = true
        #expect(HotkeyDisplay.enabledLabels(s) == ["⌥ Space", "右 ⌥ 按住"])
        s.combo.isEnabled = false
        s.hold.isEnabled = false
        #expect(HotkeyDisplay.summary(s) == "未设置")
        #expect(HotkeyDisplay.primaryLabel(s) == nil)
        #expect(HotkeyDisplay.instruction(s) == nil)
    }

    @Test("没带修饰键的组合键无效，不计入")
    func invalidCombo() {
        var s = HotkeySettings(multiTap: MultiTapHotkey(isEnabled: false), combo: ComboHotkey(modifiers: []))
        #expect(!s.combo.isValid)
        #expect(HotkeyDisplay.enabledLabels(s).isEmpty)
        s.combo.modifiers = [.command]
        #expect(HotkeyDisplay.enabledLabels(s) == ["⌘ Space"])
    }

    @Test("引导页里的动作说法")
    func instruction() {
        #expect(HotkeyDisplay.instruction(.default) == "连按两次右 ⌘")
        #expect(HotkeyDisplay.instruction(HotkeySettings(multiTap: MultiTapHotkey(key: .leftControl, count: 3))) == "连按三次左 ⌃")
        #expect(HotkeyDisplay.instruction(HotkeySettings(multiTap: MultiTapHotkey(isEnabled: false))) == "按 ⌥ Space")
        let hold = HotkeySettings(multiTap: MultiTapHotkey(isEnabled: false), combo: ComboHotkey(isEnabled: false), hold: HoldHotkey(isEnabled: true))
        #expect(HotkeyDisplay.instruction(hold) == "按住右 ⌥")
    }

    @Test("设置页的说明文字：间隔 0.35 秒（D202）")
    func hints() {
        let hint = HotkeyDisplay.hint(for: .multiTap, settings: .default)
        #expect(hint.hasPrefix("0.35 秒内连按两次右 ⌘ 开始说话，再连按两次结束"))
        #expect(hint.contains("Esc 取消"))
        #expect(hint.contains("单按 ⌘ 和 ⌘ 组合键照常给其他应用"))
        let hold = HotkeyDisplay.hint(for: .hold, settings: HotkeySettings(hold: HoldHotkey(isEnabled: true, key: .rightOption, minimumDuration: 0.5)))
        #expect(hold.hasPrefix("按住右 ⌥ 超过 0.5 秒开始说话，松开即结束"))
        #expect(!HotkeyDisplay.hint(for: .combo, settings: .default).isEmpty)
    }

    @Test("次数和秒数的写法")
    func numbers() {
        #expect(HotkeyDisplay.timesText(2) == "两次")
        #expect(HotkeyDisplay.timesText(3) == "三次")
        #expect(HotkeyDisplay.timesText(4) == "4 次")
        #expect(HotkeyDisplay.secondsText(0.35) == "0.35")
        #expect(HotkeyDisplay.secondsText(0.3) == "0.3")
        #expect(HotkeyDisplay.secondsText(1) == "1")
    }

    @Test("主键的显示文字：特殊键查表，其余用按键给的字符")
    func keyLabels() {
        #expect(HotkeyDisplay.keyLabel(keyCode: 49, characters: " ") == "Space")
        #expect(HotkeyDisplay.keyLabel(keyCode: 36, characters: "\r") == "↩")
        #expect(HotkeyDisplay.keyLabel(keyCode: 122, characters: nil) == "F1")
        #expect(HotkeyDisplay.keyLabel(keyCode: 2, characters: "d") == "D")
        #expect(HotkeyDisplay.keyLabel(keyCode: 41, characters: ";") == ";")
        #expect(HotkeyDisplay.keyLabel(keyCode: 200, characters: nil) == "Key 200")
    }

    @Test("组合键修饰键按 ⌃ ⌥ ⇧ ⌘ 的顺序")
    func modifierOrder() {
        #expect(HotkeyModifierSet([.command, .control, .option, .shift]).symbols == ["⌃", "⌥", "⇧", "⌘"])
        #expect(HotkeyModifierSet([]).symbols.isEmpty)
    }
}

@Suite("菜单栏状态")
struct MenuBarStateTests {
    @Test("状态说明")
    func statusLine() {
        #expect(MenuBarSamples.state(.idle).statusLine == "就绪 · 在本机识别")
        #expect(MenuBarSamples.state(.loadingModel(progress: 0.62)).statusLine == "模型加载中 62%")
        #expect(MenuBarSamples.state(.loadingModel(progress: nil)).statusLine == "模型加载中…")
        #expect(MenuBarSamples.state(.listening).statusLine == "正在聆听 · Esc 取消")
        #expect(MenuBarSamples.state(.processing).statusLine == "正在处理…")
        #expect(MenuBarSamples.state(.needsAttention("缺少麦克风权限")).statusLine == "需要处理：缺少麦克风权限")
    }

    @Test("选中的引擎没有模型文件时如实说")
    func noModel() {
        var s = MenuBarSamples.state(.idle)
        s.engines[1].state = .notDownloaded // 安装包里缺这个模型（开发期才会有）
        s.selectedEngineID = "light"
        #expect(s.statusLine == "还没有可用的识别模型")
    }

    @Test("图标样子跟着活动走")
    func iconStyle() {
        #expect(MenuBarSamples.state(.idle).iconStyle == .idle)
        #expect(MenuBarSamples.state(.loadingModel(progress: nil)).iconStyle == .loading)
        #expect(MenuBarSamples.state(.listening).iconStyle == .recording)
        #expect(MenuBarSamples.state(.processing).iconStyle == .recording)
        #expect(MenuBarSamples.state(.needsAttention("x")).iconStyle == .attention)
    }

    @Test("第一个按钮：聆听时是结束；处理中不可点")
    func toggle() {
        #expect(!MenuBarSamples.state(.idle).isDictating)
        #expect(MenuBarSamples.state(.listening).isDictating)
        #expect(MenuBarSamples.state(.idle).canToggleDictation)
        #expect(!MenuBarSamples.state(.processing).canToggleDictation)
    }

    @Test("引擎名下的小字")
    func engineNote() {
        #expect(MenuBarMenu.note(for: MenuBarSamples.engines[0]) == "2.3 GB")
        #expect(MenuBarMenu.note(for: MenuBarSamples.engines[1]) == "1.0 GB")
        #expect(MenuBarMenu.note(for: EngineOption(id: "x", tier: .light, state: .notDownloaded)) == "未安装")
        #expect(MenuBarMenu.note(for: EngineOption(id: "x", tier: .light, state: .loading(progress: nil))) == "加载中")
        #expect(MenuBarMenu.note(for: EngineOption(id: "x", tier: .light, state: .failed(message: "内存不足"))) == "加载失败：内存不足")
    }

    @Test("图标按固定名字取；取不到时的后备也是同样大小的模板图像")
    @MainActor
    func brandAssets() {
        #expect(BrandAssets.menuBarIconName == "MenuBarIcon")
        #expect(BrandAssets.appIconName == "AppIconArt")
        for image in [BrandAssets.menuBarIcon(side: 18), BrandAssets.fallbackMenuBarIcon(side: 18)] {
            #expect(image.isTemplate)
            #expect(image.size == CGSize(width: 18, height: 18))
        }
        // 后备用的系统符号在这台系统上确实存在。
        #expect(NSImage(systemSymbolName: BrandAssets.fallbackMenuBarSymbol, accessibilityDescription: nil) != nil)
        #expect(NSImage(systemSymbolName: BrandAssets.fallbackAppIconSymbol, accessibilityDescription: nil) != nil)
    }

    @Test("菜单栏图标四种样子都画得出来，都是模板图像")
    @MainActor
    func icons() {
        for style in MenuBarIconStyle.allCases {
            let image = MenuBarIcon.image(for: style)
            #expect(image.isTemplate)
            #expect(image.size.height == MenuBarIcon.side)
            #expect(image.size.width >= MenuBarIcon.side)
        }
    }
}

@Suite("设置与引导")
struct SettingsLogicTests {
    @Test("引擎状态：本机有模型文件才可选")
    func engineAvailability() {
        #expect(EngineState.ready.isAvailable)
        #expect(EngineState.downloaded.isAvailable)
        #expect(EngineState.loading(progress: nil).isAvailable)
        #expect(!EngineState.notDownloaded.isAvailable)
        #expect(!EngineState.failed(message: "x").isAvailable)
    }

    @Test("闲置后释放内存：六个选项，默认 30 秒")
    func idleRelease() {
        #expect(ModelIdleRelease.allCases.map(\.title) == ["30 秒", "1 分钟", "5 分钟", "15 分钟", "1 小时", "从不"])
        #expect(ModelIdleRelease.allCases.map(\.seconds) == [30, 60, 300, 900, 3600, nil])
        #expect(ModelIdleRelease.default == .seconds30)
        #expect(SettingsValues().modelIdleRelease == .seconds30)
    }

    @Test("已释放的模型仍可选；占用内存只在已加载且有数值时显示")
    func releasedAndMemory() {
        #expect(EngineState.released.isAvailable)
        let loaded = SettingsSamples.status.engines[0]
        #expect(loaded.state == .ready)
        #expect(loaded.memoryLabel == "占用内存 2.1 GB")
        let released = SettingsSamples.released.engines[0]
        #expect(released.state == .released)
        #expect(released.memoryLabel == nil)
        var unknown = loaded
        unknown.memoryBytes = nil
        #expect(unknown.memoryLabel == nil)
        var stale = loaded // 状态已不是"已加载"时，即使数值没清也不显示
        stale.state = .released
        #expect(stale.memoryLabel == nil)
    }

    @Test("浮窗位置偏好 → 实际摆法（D17）")
    func hudPosition() {
        #expect(HUDPositionPreference.followCaret.placement(caretAvailable: true) == .caretBelow)
        #expect(HUDPositionPreference.followCaret.placement(caretAvailable: true, caretFitsBelow: false) == .caretAbove)
        #expect(HUDPositionPreference.followCaret.placement(caretAvailable: false) == .aboveDock)
        #expect(HUDPositionPreference.aboveDock.placement(caretAvailable: true) == .aboveDock)
        // 设置里只有两个选项：跟随光标（默认）、固定在屏幕底部。
        #expect(HUDPositionPreference.allCases == [.followCaret, .aboveDock])
        #expect(HUDPositionPreference.allCases.map(\.title) == ["跟随文字光标", "固定在屏幕底部"])
        #expect(SettingsValues().hudPosition == .followCaret)
    }

    @Test("输入监控没给时要提示；列表里没有这一项不提示")
    func inputMonitoring() {
        #expect(!SettingsSamples.status.hasInputMonitoring)
        #expect(SettingsStatus().hasInputMonitoring)
        #expect(SettingsSamples.status.state(of: .microphone) == .granted)
    }

    @Test("权限：只有输入监控是可选的")
    func permissionKinds() {
        #expect(PermissionKind.microphone.isRequired)
        #expect(PermissionKind.accessibility.isRequired)
        #expect(!PermissionKind.inputMonitoring.isRequired)
        #expect(PermissionKind.allCases.allSatisfy { !$0.title.isEmpty && !$0.reason.isEmpty })
    }

    @Test("设置五页都有标题和图标")
    func pages() {
        #expect(SettingsPage.allCases.count == 5)
        #expect(SettingsPage.allCases.map(\.title) == ["通用", "识别与输入", "文本处理", "权限", "关于"])
        #expect(SettingsPage.allCases.allSatisfy { !$0.symbolName.isEmpty })
    }

    @Test("引导：必需项齐了才能继续；输入监控不拦")
    func onboardingGate() {
        #expect(!OnboardingSamples.fresh.canContinue)
        #expect(!OnboardingSamples.inProgress.canContinue)
        #expect(OnboardingSamples.complete.canContinue && OnboardingSamples.complete.isComplete)
        var s = OnboardingSamples.complete
        s.permissions[2].state = .denied // 输入监控
        #expect(s.canContinue)
        #expect(!s.isComplete)
        s.permissions[1].state = .denied // 辅助功能
        #expect(!s.canContinue)
    }

    @Test("引导只有权限，没有模型这一步（D25）")
    func onboardingNoModel() {
        #expect(OnboardingSamples.fresh.permissions.map(\.kind) == PermissionKind.allCases)
        #expect(OnboardingSamples.inProgress.hotkeyInstruction == "连按两次右 ⌘")
        // 权限全给了就能继续，不再等模型。
        let s = OnboardingState(permissions: PermissionKind.allCases.map { PermissionItem(kind: $0, state: .granted) }, hotkeyInstruction: nil)
        #expect(s.canContinue && s.isComplete)
    }

    @Test("模型只叫完整、轻型；名称和说明由档位给")
    func engineTiers() {
        #expect(EngineTier.allCases.map(\.title) == ["完整", "轻型"])
        #expect(EngineTier.full.detail == "更准，占内存多一些")
        #expect(EngineTier.light.detail == "更快，占内存少")
        let e = EngineOption(id: "x", tier: .full, state: .ready)
        #expect(e.title == "完整" && e.detail == "更准，占内存多一些" && e.tier == .full)
    }

    @Test("界面上任何样例和文案都不出现模型名、参数量、位数（D25）")
    func noModelNamesInUI() {
        let forbidden = ["千问", "Qwen", "qwen", "1.7B", "0.6B", "8-bit", "8 位", "4-bit", "4 位"]
        var texts: [String] = []
        for engine in SettingsSamples.status.engines + MenuBarSamples.engines {
            texts += [engine.title, engine.detail, engine.id, MenuBarMenu.note(for: engine) ?? ""]
        }
        texts += EngineTier.allCases.flatMap { [$0.title, $0.detail] }
        texts += SettingsSamples.values.text.replacements.flatMap { [$0.from, $0.to] }
        texts.append(MenuBarSamples.idle.statusLine)
        for text in texts {
            for word in forbidden { #expect(!text.contains(word), "\(text) 里出现了 \(word)") }
        }
    }

    @Test("快捷键问题：App 传的原因在前，三种方式全关时界面自己补一句")
    func hotkeyProblems() {
        #expect(HotkeyDisplay.problems(settings: .default, issue: nil).isEmpty)
        #expect(HotkeyDisplay.problems(settings: .default, issue: "  ").isEmpty)
        #expect(HotkeyDisplay.problems(settings: .default, issue: "被占用") == ["被占用"])
        var off = HotkeySettings.default
        off.multiTap.isEnabled = false
        off.combo.isEnabled = false
        #expect(HotkeyDisplay.problems(settings: off, issue: nil) == ["三种方式都关掉了：现在只能从菜单栏开始听写。"])
        #expect(HotkeyDisplay.problems(settings: off, issue: "被占用").count == 2)
        #expect(SettingsSamples.hotkeyBroken.hotkeyIssue != nil)
        #expect(SettingsStatus().hotkeyIssue == nil)
    }

    @Test("第三方声明由 App 传入，默认为空")
    func notices() {
        #expect(SettingsStatus().thirdPartyNotices.isEmpty)
        #expect(!SettingsSamples.status.thirdPartyNotices.isEmpty)
        #expect(SettingsSamples.notices.allSatisfy { !$0.name.isEmpty && !$0.license.isEmpty })
        #expect(Set(SettingsSamples.notices.map(\.id)).count == SettingsSamples.notices.count)
    }

    @Test("字节数写法")
    func bytes() {
        #expect(ByteText.string(2_300_000_000) == "2.3 GB")
        #expect(ByteText.string(640_000_000) == "640 MB")
        let p = ByteText.progress(done: 320_000_000, total: 640_000_000)
        #expect(p.done == "320" && p.total == "640 MB")
    }
}


@Test("组合键仅允许功能键或带有效修饰键的普通按键")
func supportsUnmodifiedFunctionKeys() {
    var combo = ComboHotkey(keyCode: 96, modifiers: []) // F5
    #expect(combo.isValid)
    combo.keyCode = 49 // 空格
    #expect(!combo.isValid)
    combo.modifiers = [.shift]
    #expect(!combo.isValid)
    combo.modifiers = [.shift, .command]
    #expect(combo.isValid)
}
