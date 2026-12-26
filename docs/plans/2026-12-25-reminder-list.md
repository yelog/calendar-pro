# 提醒清单实现记录

对应[提醒清单设计](2026-12-25-reminder-list-design.md)。

## 独立浮窗实施计划

目标：让用户可以对照月历处理跨日期提醒，两个底栏工具采用统一的 AppKit 浮窗和 SwiftUI 标题区。

1. 先改 `CalendarProUITests/CalendarPopoverUITests.swift` 的同窗断言：清单不属于月历窗口，两个窗口能同时操作，切换工具、Esc 和关闭按钮不改变选中日。
2. 在 `CalendarPro/App/` 复用休假规划的 `NSPanel` 定位与尺寸逻辑。`PopoverController.swift` 和 `AppDelegate.swift` 的测试入口都要接入；清单发起的详情和编辑使用清单作为锚点。
3. 在 `CalendarPro/Views/RootPopoverView.swift` 和 `Popover/CalendarPopoverView*.swift` 移除页面覆盖和焦点拦截。`Popover/RemindersBoardSection.swift` 使用标准浮窗标题、关闭按钮和主题，保留独立筛选和滚动。
4. 用 `python3 tools/affected_tests.py` 预览并定向验证窗口、长列表、主题、权限与设置路径。

## 实现

- `CalendarToolWindowController` 统一管理提醒清单和休假规划的 `NSPanel`。两个工具共用 `calendarToolPanel()` 外观和侧边定位规则，宽 460 pt，与月历间隔 10 pt。清单目标高度 560 pt，不随加载或筛选变化；休假规划仍按内容调整高度。
- `PopoverController` 在清单打开时保留月历，重复点击只聚焦已有窗口。清单发起的详情和编辑以清单为锚点，不再扣除菜单栏箭头高度。结束编辑后焦点回到清单，关闭清单后回到月历。UI 测试窗口复用这套控制逻辑。
- `CalendarPopoverViewModel.Page` 只区分月历和搜索。清单的显示与数据独立于页面切换，不需要隐藏或冻结原月历。macOS 15 及以上允许月历网格在窗口重新获得焦点的同一次点击中选中日期。
- `RootPopoverView` 只在清单可见且有权限时查询跨日期数据。关闭入口、退出清单或撤销授权时作废旧请求。月历标记、日程、搜索仍按自身范围取数。
- `ReminderListWindowView` 向独立窗口传入主题、时区和隐藏标题设置。`RemindersBoardSection` 固定标题、操作按钮与筛选栏，仅列表滚动。`BoardSnapshot` 增加日期分组，近期完成项在撤销期间留在原位置，历史记录不计入未完成总数。
- 旧的 `showRemindersBoard` 开关控制底栏入口。解码时忽略旧排序中的 `reminders` 和 `boardDefaultExpanded`，缺少分组字段时使用 `date`。
- 修正语言回退逻辑。中文译文与键名相同的条目使用应用所选语言，只有缺少翻译的条目才回退到系统默认语言。

## 验证记录

独立浮窗改动在 macOS 27.3.1 原工程分批验证，去重后 95 项单元测试、5 项界面测试均通过，无跳过。部分界面测试曾因系统截图失败或其他应用抢占焦点中断，单独复测通过，保留原工程的截图步骤。没有修改系统授权或真实账户中的提醒。

- 单元测试覆盖窗口生命周期、编辑保护、无箭头的子窗口定位、月历状态、分组与完成保留、长列表滚动和弹窗尺寸。
- `testReminderListOpensBesideCalendarAndSharesPlannerPlacement` 在原来的同窗实现上失败。改动后验证月历尺寸与选中日不变、方向键隔离、Esc 和关闭按钮、重复打开、一次点击选日、两个工具互切及重新启动。另测底栏设置、主题切换、搜索返回和智能录入预览。
- 复测核心交互：`python3 tools/affected_tests.py --only CalendarProUITests/CalendarPopoverUITests/testReminderListOpensBesideCalendarAndSharesPlannerPlacement --run`。

月历（340 pt）和未授权清单（460 × 560 pt）分别截自 UI 测试的两个窗口，已去掉窗口外的桌面像素。中图用 57 条模拟提醒在相同大小的原生面板内渲染，验证长标题换行、时间列和独立滚动。实际菜单栏弹窗、macOS 14 和真实账户读写仍需手动验证。

| 月历底栏 | 清单及分组 | 尚未连接 |
| --- | --- | --- |
| ![月历底栏](screenshots/2026-12-25-reminder-list-footer-zh-dark.png) | ![57 条模拟提醒](screenshots/2026-12-25-reminder-list-zh-dark.png) | ![连接系统提醒事项](screenshots/2026-12-25-reminder-list-access-zh-dark.png) |

## 手动回归

1. 在 340 和 360 pt 月历分别选择其他日期、滚动总览，再打开清单。月历应保持可见、尺寸和浏览位置不变。清单聚焦时方向键不应改变选中日；点击月历日期应直接选中且不收起清单。在清单按 Esc 或点右上角关闭按钮，月历应保留最新选中日。
2. 切换筛选、折叠分组并滚动，重复点击「提醒清单」应保留原位置且只显示一个清单。改点「休假规划」再切回，两个工具应在同一侧互相替换。检查靠近屏幕边缘时的可见范围。关闭菜单栏月历再打开，不应自动打开清单。
3. 未授权时确认有「连接提醒事项」和关闭按钮。已授权时，在测试列表中准备今天、逾期、未来、无日期及重复任务。打开超过 50 项的清单，核对筛选数量、长标题、滚动到底部、折叠、分组切换和明暗外观。
4. 仅在可写测试列表中通过 ＋ 或 ⇧⌘N 新建，检查详情、新建和编辑窗口与清单顶部对齐。编辑时点击窗口外不应丢失草稿。结束编辑后在原清单勾选再撤销，核对状态与计数。切到只读来源，确认不能勾选。开启隐藏标题后检查日程、清单和辅助提示。
5. 在设置中更改清单来源、完成保留时长和配色，重开后核对。关闭底栏入口，单日和总览中的提醒须保持可用。切换面板预设，检查入口是否跟随预设。
