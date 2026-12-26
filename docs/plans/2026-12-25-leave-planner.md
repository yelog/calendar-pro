# 休假规划浮窗 Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** 落实[休假规划浮窗设计](2026-12-25-leave-planner-design.md)，从今天找到可用假期，保持单组比较与日历安全写入。

**Architecture:** 沿用 VacationPlanningService 的候选、评分和去重逻辑。CalendarToolWindowController 管理固定尺寸与焦点，VacationGuideWindowView 管理年份与展开项，VacationOpportunityCardView 展示日期、方案和现有占位流程。

**Tech Stack:** Swift 6、SwiftUI、AppKit、EventKit、XCTest / XCUITest。

---

### 1. 定位和候选

- 在 `CalendarProTests/VacationPlanning/VacationPlanningServiceTests.swift` 覆盖假期进行中、年末、手动回看和预算切换。先验证旧界面年末未跳到次年。
- `CalendarPro/Features/VacationPlanning/VacationOpportunity.swift` 用放假块起点标识组，选项仍以完整日期范围标识。`CalendarPro/Features/VacationPlanning/VacationPlanningService.swift` 在自动模式按最早可请日期筛出可行候选再取前三，无可行候选的历史组仍保留。
- `CalendarPro/App/PopoverController.swift` 从主月历注入当前时间；`CalendarPro/Views/Popover/VacationGuideWindowView.swift` 按入口区分自动定位和手动浏览。

### 2. 布局与交互

- `CalendarPro/App/CalendarToolWindowController.swift` 对齐共享侧窗，取消休假窗口按内容反复调整尺寸。`CalendarPro/Views/Popover/VacationGuideWindowView.swift` 压缩工具栏、固定底栏、详情按需展示。
- `CalendarPro/Views/Popover/VacationOpportunityCardView.swift` 实现摘要、单组展开、七列色带与方案差值。保留预览校验、复制隐私及已有可访问性标识。增加日期、文案测试。
- `CalendarProUITests/CalendarPopoverUITests.swift` 验证跨年、回看、选择、折叠、模式和窗口稳定性。检查隔离测试的浮窗截图。

### 3. 验证

先用 `python3 tools/affected_tests.py` 传入本次 Swift 文件预览候选。单测 `python3 tools/affected_tests.py --only CalendarProTests/VacationPlanningServiceTests --run`。仅执行关联的浮窗和月历 UI 测试方法，不运行整个 UI 测试类。预期无失败、无跳过。检查 `git diff --check`。

手动复核：经典和 Liquid Glass 深浅外观，周一/周日开头，短屏、减少动态效果、键盘和 VoiceOver。使用专用测试日历，验证取消、只读、目标切换、权限撤销、重复占位和方案图隐私；不使用个人日历做写入测试。

## 实现与复核记录

- 复用共享工具窗的定位和主题。休假规划改用 615 pt 目标高度，取消内容测高回调。上下键切换展开节日，左右键比较方案，Esc 关闭。预览选择目标后才检查并允许确认，未授权时提供主动连接入口。
- 相关 43 项单元测试全部通过。跨年独立 UI 用例在旧版未找到 2027 年；新版单独通过，验证自动前进、单组展开、左右键、预算、工作日模式、主动回看和返回月历。提醒清单互换单独复测通过。原搜索返回用例在主窗口截屏时出现 `Failed to create screenshot`，未稳定跑完；隔离设置下曾完整验证春节备选与计算模式。未向真实日历写入。
- 以下为 macOS 隔离 UI 测试中截取的未授权状态，未使用示例账户代替真实授权。

| 从 12 月 25 日打开 | 春节切换为最长方案 |
| --- | --- |
| ![元旦跨年](screenshots/2026-12-25-leave-planner-zh-dark.png) | ![春节方案比较](screenshots/2026-12-25-leave-comparison-zh-dark.png) |

## 第二轮：统一日期格与优化打开速度

- **日期格。** `CalendarGridView` 拆出主月历共用的星期、数字、角标、次行文字和连续背景。`VacationCalendarView` 从本次规划的节假日映射生成 `CalendarDay`，不为每个格子重新读取假日文件。`PopoverController` 传入与主月历相同的今天，手动浏览时不改变今天的含义。
- **首屏。** 旧版在首次 `onChange` 中同步生成方案并调用 EventKit。以 2026-12-25 自动跨年为例，在有检查来源时会先后查两次整年，且各向前后扩展 10 天。现用 `.task(id:)` 和 `@concurrent` 在后台解析、生成候选、查询和排序。工作线程独立创建 `EKEventStore`，不跨线程传递 EventKit 对象；仅在任务未取消且请求仍匹配时更新 UI。
- **减少实际工作量。** 无可请日期的当年直接跳过日程查询。按每组全部候选请假日的首末日期生成半开区间，合并重叠区间，不提前截断前三名。仅保存当前窗口、当前请求的已排序候选；1–5 天预算本地筛选。通知触发原范围复查时保留列表，不沿用旧的无冲突结论。补班提示使用本次解析结果，假日解码按文件复用日期解析器。
- **复核方式。** 使用固定日期和模拟忙闲数据验证跨年、候选范围、补班和所有预算。离屏 `NSPanel` 测试阻塞后台数据源并检查首屏可布局，随后放行并验证滚动列表与尺寸。以下为无个人日历授权的原生渲染；并非桌面自动化截图。

| 深色 | 浅色 |
| --- | --- |
| ![新版日期格深色](screenshots/2026-12-25-leave-grid-zh-dark.png) | ![新版日期格浅色](screenshots/2026-12-25-leave-grid-zh-light.png) |

本轮验证：使用内置中国大陆数据，从 2026-12-25 自动打开时不查已过期的 2026 年日程，2027 年合并为 7 个查询区间，共覆盖 113 个本地日。该结果来自模拟忙闲查询，不是个人日历实测耗时。分批去重共 118 项单测有通过记录，其中 34 项为休假规划测试。最后一次 34 项合跑时测试宿主在连接 XCTest 前挂起；随后单独重试刷新范围、首屏布局与跨年查询，3 项均通过，0 跳过。两项桌面 UI 测试因 `Timed out while enabling automation mode` 未能启动。

手动补验：在可用的 macOS 桌面上从今天和历史月份打开，加载期间连续翻年、切换模式、关闭重开，检查旧请求不会覆盖新年份。用已授权的专用测试日历验证节前、节后忙闲变化及预览复查。分别记录点击到窗口出现、到首批方案可用的时间；避免把纯计算耗时当作用户端到端延迟。
