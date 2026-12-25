# 提醒事项看板（Reminders Board）设计

- 日期：2026-10-16
- 分支：feat/reminders-board
- 状态：2026-12-12 完成新一轮 UI、UE、UX 重构（实现记录见 `2026-10-16-reminders-board.md`）

> 2026-12-25 起，底栏「提醒清单」取代了日程下的折叠看板。当前交互见
> [提醒清单设计](2026-12-25-reminder-list-design.md)。下文保留早期设计及演进记录。

## 背景与目标

日历弹层已有「日程」分节展示选中日期的事件与提醒，但缺少跨日期的全局任务视角。
本设计在弹层内新增一个可折叠的「提醒事项看板」分节：聚合全部（不限日期）提醒事项，
支持按提醒列表 / 按优先级两种分组、完成态开关、两套时间着色体系与多套预设配色，
让用户一眼掌握逾期、今天、本周与远期任务。

## 需求

1. 弹层日程分节之后新增可折叠分节：默认收起，标题栏展示未完成总数，展开后内部
   ScrollView 限高（2026-10-17 起为 240pt，不含分节标题行）。
2. 数据：全量拉取启用的提醒列表中未完成的提醒事项；「显示已完成」开启时追加已完成项。
3. 分组模式：
   - `list`：按提醒列表名分组，组名排序，组头用列表颜色；
   - `priority`：按优先级档（高/中/低/无）分组，组头用优先级颜色，空档跳过。
4. 组内排序：有到期时间者按时间升序在前，无日期者靠后，同档按标题（不区分大小写）。
5. 颜色体系（两种模式）：
   - `overdue`：逾期 / 未逾期双色；
   - `timeBucket`：过去（今天零点前）、今天、本周（今天起 7 天内）、更晚四桶。
   - 恒定规则：无日期恒用 noDate 色；已完成恒用 completed 色。
6. 优先级映射：`EKReminder.priority` 0=无；1-3=高；4-6=中；7-9=低，纯函数实现；
   任务行以着色圆点作优先级标识。
7. 设置项（`MenuBarPreferences`）：开关、看板提醒列表勾选（空=全选，与现有归一
   语义一致）、分组模式、显示已完成、颜色模式、预设与逐色自定义。
   设置入口：设置窗口侧栏独立「提醒事项」页（`RemindersSettingsView`，
   位于「日程」之后；原「日程」页内的看板组已迁出）。
8. 配色预设：经典 / 暖色 / 冷色 / 高对比度 / 自定义；选中预设整套套用，
   逐色修改任意一色后预设自动转 `custom` 并持久化。
9. 任务行交互：完成勾选复用 `EventService.toggleReminderCompletion` 链路。
10. 文案：中文 key + xcstrings 补 en 翻译。

## 架构

```
RootPopoverView (@State boardReminders, loadBoard())
  └─ CalendarPopoverView (remindersBoardSection, 插在 eventsSection 之后)
       └─ RemindersBoardSection (折叠状态、分组渲染、勾选回调)
            └─ BoardSnapshot.make(...)   ← 纯函数布局，可测
EventService.fetchBoardReminders          ← 双查询取全量（复用 fetchReminders 思路）
MenuBarPreferences / SettingsStore        ← 设置模型与持久化
BoardColorPreferences / BoardColorPreset  ← 颜色模型与预设
```

### 数据层

`fetchBoardReminders(enabledCalendarIDs:includeCompleted:)`：
- 列表过滤与 `fetchReminders` 相同（空数组=全选）；
- 不限日期：`predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, ...)`；
- `includeCompleted` 为真时追加 `predicateForCompletedReminders(nil, nil, ...)`，
  按 `calendarItemIdentifier` 去重合并。

### 纯函数布局

`BoardSnapshot.make(reminders:now:calendar:groupingMode:colorMode:colorPreferences:showCompleted:)`
产出分组结构 + 未完成总数。时间桶以 `now` 所在自然日零点为界做日级比较，
避免小时内颜色抖动。

### 刷新链

RootPopoverView 在 onAppear、提醒授权变化、偏好变化、EventKit store 变化、
跨天（dayChangeRevision）与看板勾选后重取看板数据；`showRemindersBoard` 关闭
或未授权时清空。落地前按当前开关校验，避免过期数据回写。

## 权衡与备选

- 取数单查询 vs 双查询：选择与 `fetchReminders` 一致的双查询去重，行为可预期；
  已完成查询在开关关闭时不发起，避免全量历史拉取。
- 行模型携带 `EKReminder` vs 纯值 + id 反查：选择纯值（`RemindersBoardRow`），
  布局保持可 Equatable/可测；UI 层用字典按 id 反查 EKReminder 转发勾选回调。
- 时间桶「本周」按滚动 7 天窗口（今天零点起）而非自然周，语义与需求一致且实现简单。

## 风险

- 已完成提醒全量查询在大历史库下可能较慢：当前按需发起（开关关闭不查询），
  后续可加完成时间下界。
- `predicateForIncompleteReminders` 传 nil 边界依赖 EventKit 文档行为
  （nil 表示不设限），与既有 `fetchReminders` 的 nil-start 用法一致。

## 验收

- 全部单测通过（BoardSnapshotTests + SettingsStoreTests 新增用例）；
- 弹层出现可折叠分节，两种分组、两种着色、四套预设切换生效；
- 逐色修改后预设转自定义并重启保留；勾选完成即时刷新计数。

## 第四轮变更：完成闪烁保留显示（2026-10-17）

> 历史记录：闪烁与固定保留交互已在 2026-12-12 重构中替换。

用户真机反馈：点击完成提醒事项后行立即消失，缺少「已记录完成」的感知。

- 新增设置项 `boardCompletedRetentionSeconds`（`MenuBarPreferences`，默认 3，
  旧 JSON 缺键解码走默认）；`RemindersSettingsView` 看板展示组新增
  「完成后保留显示」Picker：立即隐藏(0)/1/3/5/10 秒，xcstrings 补 en。
- 快照过滤纯函数化：`BoardSnapshot.make` 增加 `retentionSeconds`；
  未开启显示已完成时，`completionDate`（EventKit 原生完成时间，字段实名 completionDate）落在
  `now - retentionSeconds` 之后（严格大于）的已完成行保留展示并标记
  `isPendingHide`；超期、缺失 completionDate 或 retention=0 时维持旧行为立即隐藏。
  显示已完成模式下全部常驻，无待隐藏标志。
- 取数配套：`EventService.fetchBoardReminders` 增加
  `recentCompletedWindowStart`，关闭显示已完成时按完成时间窗口截断拉取
  已完成提醒，避免为 3 秒窗口拉取全量历史；保留行「到点隐藏」由
  `RootPopoverView.loadBoard` 落地后统一调度的延时重取完成（@MainActor
  Task，单任务句柄先取消防堆积）。
- UI：待隐藏行勾选框（仅勾选框）以 1 秒周期（0.5 淡出 + 0.5 淡入）闪烁，
  行划线与 completed 色样式不变。
- 测试：BoardSnapshotTests 补保留窗口四用例；MenuBarPreferencesTests 补
  默认值与旧 JSON 解码默认；SettingsStoreTests 补 setter 持久化。

## 2026-12-12 重构：从任务堆栈到可扫读看板

### 设计诊断

截图中 58 条提醒事项直接铺在日程之后，各分组没有数量、折叠或范围筛选。
用户必须在内层和外层滚动之间切换，才可能看到后面的内容；固定 240pt 限高
还会把弹层切成两个互相竞争的滚动区。红色时间大量重复，列表名、标题、日期
与复选框几乎处在同一视觉权重，长标题和窄弹层下更难快速判断下一步。

旧交互还有四个具体问题。点击完成后行会闪烁并在数秒后消失，用户难以确认
操作结果。复选框与标题行的点击目标没有清楚分层。筛选和分组展开状态会跨
弹层重新打开保留，下一次看到的状态不可预测。只读列表仍显示可点的完成圆圈。

这次不扩大产品范围，只重做提醒看板本身，保留现有 EventKit 数据源、设置模型、
分组/优先级/配色能力和日程区域。

### 新的信息层级

1. 标题行只承担「提醒事项」、未完成总数、展开、新建和显示选项。
2. 范围筛选固定为「全部、今天、逾期、无日期」，每项显示未完成数。
3. 每个列表或优先级分组显示图标、名称、未完成数和一个清楚的分组折叠箭头。
4. 任务行以复选框为独立操作，标题行负责打开详情，日期和重复标记右对齐。
5. 近期完成项留在原位，标题划线并出现显式「撤销」，保留时间结束后消失。

筛选计数只统计未完成项。某分组在筛选后没有任务时整组隐藏，避免空白标题。
「全部」包含当前可见的已完成历史；其余筛选只保留符合范围的未完成项，以及
仍在撤销窗口内的完成项。筛选、分组折叠和范围在每次重新打开弹层时复位，
分组与显示已完成等持久偏好保持不变。

### 长列表与滚动

弹层只保留一个外层滚动区，提醒看板不再嵌套 ScrollView，也不设固定内容高度。
当筛选结果变长时，整个弹层在屏幕可用高度内滚动。每个分组最多预览 4 条任务，
第五条以内全部显示；超过时提供「再显示 N 项」和「只显示前 4 项」。完成历史
排在可操作任务之后，不会挤掉近期任务。分组与显示全部的临时状态只服务当前
一次查看，重新筛选、重开弹层或切换分组即回到可预测的摘要视图。

### 视觉与交互

- 行高至少 28pt，复选框点击区为 26×28pt，整行标题区域独立可点。
- 标题使用系统 13pt 正文，分组标题 12pt 半粗体，数量和日期使用等宽数字。
- 日期相对文案为昨天、今天、明天，跨年时补全年份；重复任务保留循环图标。
- 分组颜色只用于图标底色，日期按当前明暗模式混合中性色，减少整屏高饱和红。
- 优先级圆点只在按列表分组时出现，避免与优先级分组头重复表达。
- 鼠标悬停提供 6% 中性底色，点击态提供 10% 底色；不改变布局。
- 展开动画 0.16 秒、筛选动画 0.12 秒；开启减少动效时全部关闭。
- 颜色之外还提供逾期图标、优先级 `!!!`、VoiceOver 标签和帮助文本。

### 数据与状态一致性

看板数据由 `RemindersBoardData` 同时发布可展示快照和按 `boardIdentifier`
索引的 EventKit 对象，避免标题、日期或列表相同的提醒被错误路由。勾选直接
更新当前对象和计数，再在后台重取，减少先刷新再消失的闪烁。保存失败时回滚
提醒并显示错误。编辑、删除、新建、详情窗口和外部 EventKit 变更都会刷新看板。

看板查询优先使用当前已加载的提醒列表；新建按钮只在看板可见范围内存在可写
列表时出现，并将该列表排到编辑器首位。分组使用列表稳定标识，跨账号同名列表
不会被合并。

### 无障碍与边界状态

展开/收起、筛选、新建、显示选项、分组折叠、任务详情和完成状态都有辅助标签、
当前值和稳定标识。只读提醒禁用完成按钮并说明原因。无颜色区分开启时，逾期
与优先级补充图标或文字符号。加载态保留布局，空筛选提供明确结果文案，隐私
模式隐藏任务标题。

### 验收

- 58 条任务在 360pt 中文深色和 340pt 英文浅色下保持标题可读、日期不重叠。
- 四个筛选的计数正确，筛选后空分组不显示。
- 分组折叠、再显示和缩回均保持顺序，缩回后不残留展开高度或空白。
- 完成一条后计数立即下降、保留行可撤销，保留期结束自动消失。
- 同名同日期任务分别定位到正确 EventKit 对象。
- 长列表只在弹层外层滚动，键盘焦点和 VoiceOver 语义仍可到达每个操作。

### 界面

![中文深色 58 项摘要](screenshots/2026-12-12-reminders-board-zh-dark.png)

![中文深色完成撤销](screenshots/2026-12-12-reminders-board-undo-zh-dark.png)

![英文浅色窄弹层](screenshots/2026-12-12-reminders-board-en-light.png)

![中文深色展开 58 项](screenshots/2026-12-12-reminders-board-expanded-zh-dark.png)
