# 主题样式实现记录

对应[主题样式设计](2026-12-25-theme-style-design.md)。

## 实现

- `SettingsStore` 独立保存 `themeStyle`。缺失或未知值使用经典样式。重置日历显示、切换面板预设或更改日程视图不改变主题。
- `ThemeStyle.effectiveStyle` 同时检查编译器和系统版本。使用 Xcode 26 或更新版本构建并运行在 macOS 26 或更新版本时可用原生 Liquid Glass。旧环境只切换实际显示，不覆盖已保存的选择。
- `CalendarTheme.swift` 集中管理 SwiftUI 环境、控件玻璃与内容背景。相邻操作放进 `GlassEffectContainer`，用 `glassEffect` 或系统按钮样式渲染。主弹窗由 `NSPopover` 负责窗口背后的混合，不再覆盖 `thickMaterial`；独立的透明浮窗仍保留这层材质。
- 设置、主弹窗和独立浮窗都观察同一份设置。切换时不替换内容根视图，也不改编辑器打开时确定的日历和时区。独立窗口复用关闭按钮与详情操作栏。
- 「主题样式」和「日历显示」复用预览数据和日期格。主题页与真实月历共用翻月按钮，预览里的「今天」只更新示例，不注册主月历快捷键。

## 原生弹窗优化前后对照

每张图左侧为优化前、右侧为优化后。用隔离的本地程序将实际 `CalendarPopoverView` 和 `PopoverSizingHostingController` 放入原生 `NSPopover`，在 macOS 27.3.1 上截取。两侧使用相同的测试背景和示例数据（2026-12-25 14:06、天气、两条未保存的提醒）。设置页使用实际 `ThemeSettingsView`。图片按原始分辨率并排拼接，未调色。

| 场景 | 观察 | 原图 |
| --- | --- | --- |
| 彩色背景，360 pt | 背景颜色穿过月历；顶部和底部操作组、天气入口与底色分离。 | [浅色对照](screenshots/2026-12-25-glass-compare-light.png) |
| 白色文档，340 pt | 能隐约看到背后文档的明暗变化，控件不再与白底混在一起。 | [文档对照](screenshots/2026-12-25-glass-compare-paper.png) |
| 深色外观，340 pt | 保留深色背景的色差，强化农历和气象指标的文字。 | [深色对照](screenshots/2026-12-25-glass-compare-dark.png) |
| 主题设置 | 只在预览中用示例渐变演示玻璃，不改变实际桌面。 | [设置对照](screenshots/2026-12-25-glass-compare-preview.png) |

## 第一轮界面实测（优化前）

以下截图由独立测试程序加载应用的设置视图与原生弹窗生成，使用示例数据。月历背后的渐变和顶部日期是用于检查对比度的测试背景与定位按钮，应用不会更改桌面背景。

<img src="screenshots/2026-12-25-theme-settings.png" alt="主题样式设置与可交互月历预览" width="840">

| 经典 | Liquid Glass 浅色 | Liquid Glass 深色 |
| --- | --- | --- |
| ![经典月历](screenshots/2026-12-25-theme-classic.png) | ![浅色玻璃月历](screenshots/2026-12-25-theme-glass-light.png) | ![深色玻璃月历](screenshots/2026-12-25-theme-glass-dark.png) |

## 第一轮验证记录

- 47 项定向单元测试通过，无跳过。覆盖设置保存、弹窗尺寸、详情与编辑窗口、智能录入等相关行为。
- 新增主题 UI 测试通过。检查默认选中经典、即时切换、返回月历时保留所选日期与 340 pt 宽度、重启恢复和切回经典。
- 原有月历导航、提醒清单、搜索和智能录入设置 4 项 UI 测试在取截图或读取控件时失败。临时副本仅省略截图附件，保留交互和断言，4 项均通过。仓库中的原有测试未改动。
- 用中文 340 pt、英文 360 pt 检查原生弹窗。编辑中的示例日程从经典切换至 Liquid Glass 再切回，标题草稿、输入焦点和窗口尺寸均保持不变。旧版 macOS 的回退和系统辅助功能开关仍需实机检查。

## 第二轮：原生弹窗与操作层

- 单独移除主弹窗厚磨砂后，白底能看到模糊的窗口轮廓，彩色背景也更明显。为避免玻璃按钮在白色文档上消失，弹窗操作组增加 `Color.primary.opacity(0.12)` 的中性色调，独立浮窗不使用此色调。
- 在 412 pt 高度下，`safeAreaBar` 默认过渡会让日期与月份标题重叠。改用顶部 `.hard`、底部 `.soft` 的滚动边界，复查后标题清楚，最后一条提醒能完全滚到底栏上方。340 pt 经典主题同场景截图逐像素比对无差异。
- 50 项定向 XCTest 通过，0 跳过。`PopoverSizingTests` 验证两条操作栏计入自然高度且受可用屏幕高度限制。`testThemeStyleUpdatesOpenCalendarAndSurvivesRelaunch` 覆盖主题保存、保留选中日期、提醒清单返回、翻月、今天以及搜索和退出。另选了月历视图模型、节气与农历分类、主题持久化相关测试。此次未在旧系统或开启辅助功能选项的系统上实测。

复测布局和交互：`python3 tools/affected_tests.py --only CalendarProTests/PopoverSizingTests --only CalendarProUITests/CalendarPopoverUITests/testThemeStyleUpdatesOpenCalendarAndSurvivesRelaunch --run`。UI 测试运行于独立测试窗口，材质仍需通过原生弹窗核对。

## 手动回归

1. 在设置侧栏「显示」下打开「主题样式」，确认默认选中「经典」。翻动示例月份，切换主题后月份与选中日应保留。关闭设置再打开月历，确认翻月、今天、搜索、显示选项和提醒清单仍可用。
2. 在 340 和 360 pt 两种宽度分别检查中文和英文、明暗外观、高饱和度背景、减少透明度和增强对比度。检查今天、选中日期、周末、班休与农历。旧系统应显示版本说明并禁用 Liquid Glass。
3. 打开详情、编辑器、休假规划、天气或番茄统计，切换主题，检查背景、操作和关闭按钮。编辑中的草稿应保留。核对重启后仍使用上次的主题，切回经典后原有配色与面板布局不变。
