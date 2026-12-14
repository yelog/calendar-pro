# 月历日程与提醒标记实现记录

对应[设计说明和实施计划](./2026-12-13-calendar-day-markers-design.md)。本次修改保留日期格原有高度和工程结构，复用原有显示开关。用户无需重新授权或迁移设置。

## 2026-12-14 班休改版

月历用 `CalendarDayMarkerVisibility.columns(for:)` 根据筛选结果与可见网格的数据确定列数。只出现一种标记时整列居中，两种都有时仍按左右分列。短条高 2 pt，短条和数字共用 16 pt 宽的列，`99+` 用窄体，紧凑宽度下两个 `99+` 也能与选中框留出空隙。整月数量模式只显示数字，保留角标和日期格高度。见[班休改版与截图](./2026-12-12-work-calendar.md#2026-12-14-月历班休)。

## 初版实现

- `CalendarDay.swift` 中的 `CalendarDayActivity` 将活动计数限制为非负数。`CalendarDayMarkerVisibility` 支持全部显示、只看日程、只看提醒和全部隐藏，实际显示类别取用户选择与可用来源的交集。
- `SettingsStore.dayMarkerFilter` 通过独立的同名 `UserDefaults` 键保存每次选择，避免修改 `menuBarPreferences` 触发列表重载和总览分页重置。缺失或无效值回退到 `.all`，恢复日历默认设置时也重置为 `.all`。
- `EventService.swift` 增加 `scheduledDayActivities`，一次返回可见网格内每天的两类数量。`scheduledEventDayCounts` 统计日程，`scheduledReminderDayCounts` 统计未完成提醒。原有 `scheduledEventDays` 继续返回日期集合，供忙碌日和拼假冲突检查使用。
- `RootPopoverView.swift` 用 `dayMarkerResult` 将按天计数与来源、可见日期区间、时区和 `storeChangeRevision` 绑定。只展示匹配当前条件的结果，快速翻月时取消中间请求。选中日期不在当前可见网格时隐藏统计行，避免把网格外日期误报为 0。
- `CalendarGridView.swift` 把单一圆点替换为左右各 16 pt 的双向短条，中间留 4 pt。数量档位为 `0/1/2–3/4–6/7–9/10+`，宽度为 `0/4/7/10/13/16` pt。两条都从中缝向外延伸，蓝色日程向左，紫色提醒向右。没有农历时，默认把短条放在日期数字正下方。
- 日期格副标题与整月数量共用同一行。日程数字在左列，提醒数字在右列。0 项留空，超过 99 项显示 `99+`。悬停或选中日期可查看完整数字。分类筛选只影响网格显示，不改变列表、查询和日期朗读。
- 统计行中每个可用类别都能独立切换，关闭后仍显示当天数量，查询期间显示 `—`。仅一类来源可用时仍可点击。权限和来源变化不改写偏好。
- 全部隐藏时保留统计行。两类来源都不可用或关闭“显示日程与提醒标记”总开关时，停止月历标记查询并隐藏统计行，恢复后沿用原选择。
- `CalendarPopoverView.swift` 支持点击固定整月数量和按住 Option 临时查看。没有可见类别时取消固定、禁用数量按钮并忽略 Option。局部监听使用 macOS 14 支持的 `NSEvent.addLocalMonitorForEvents`，只处理当前键盘窗口的按键变化。应用失活时复位，视图销毁时移除监听。弹层重开时通过 `presentationGeneration` 重置固定状态，保留分类偏好。
- `GeneralSettingsView.swift` 的月历预览同步总开关和分类偏好，包含仅日程、仅提醒、两者都有和 10 项封顶四种示例。分类按钮用中英文提示下一次点击将显示或隐藏哪一类标记。

## 数据规则

- 查询区间是当前可见月历网格，包括前后月份补位日期，不额外查询整月之外的日期。
- 日程包含当前视图启用且已授权的日历来源。跨日事件在每个实际覆盖的自然日各计 1 次，午夜结束时不计入下一天。
- 全天、空闲和已拒绝事件沿用现有“有安排”规则；已取消事件不计数。
- 提醒只包含当前视图启用且已授权的提醒清单中，当天到期且未完成的提醒。无日期和已完成提醒不进入计数。
- 重复提醒按当天是否命中重复规则各计 1 次。沿用现有重复规则判断，未单独处理被排除的例外日期。

## 2026-12-14 双开关验证

- Debug 构建成功。在本次提交的独立副本中使用单独的应用标识运行全部 634 项单元测试，0 失败。可见性测试覆盖 8 种点击结果和 16 种来源与偏好组合。设置测试验证了缺省值、非法值、四种偏好重载、总开关、来源变化和恢复默认。
- 原始界面测试中，2 项通过，10 项因 Xcode 无法生成窗口截图而中断。在临时工程副本中仅略过两处截图附件的生成，保留全部 98 处功能断言，重跑 12 项均通过。核对过副本中的应用源码与仓库一致，仓库中的截图测试保留原样。
- 在临时 AppKit 窗口加载实际 `CalendarPopoverView`，注入示例数据，连续四次启动测试进程并复用独立的 `UserDefaults` 域。全部隐藏、只看提醒和只看日程的重启前后截图分别一致。模拟弹层重开后保留分类，固定的整月数量自动解除。
- 验证了 Option 预览和单来源切换。固定整月数量后关闭最后一类，副标题恢复。此时点击数量按钮或按住 Option 都不会改变月历。只看提醒时移除提醒来源，日程仍然隐藏，可点击日程按钮独立开关。
- 用 `CalendarDisplaySettingsView` 验证了四种预览。全部隐藏时关闭再打开总开关，预览与关闭前一致。恢复默认后的预览与初始状态一致。[查看实际组件的四种显示状态](./2026-12-13-calendar-day-markers-design.md#预览)。
- 真实账户授权变化、系统菜单栏弹层和 VoiceOver 仍需按文末步骤手测。

## 初版验证记录

以下测试结果和截图来自双开关改动前的版本，记录了当时的单选筛选、单来源回退和弹层重开行为。双开关的验收见文末手动回归步骤。

### 自动检查

- `jq empty CalendarPro/Resources/Localizable.xcstrings` 和 `git diff --check` 均通过。
- `EventServiceTests` 40 项、`MonthCalendarServiceTests` 9 项，共 49 项，0 失败。覆盖跨日重叠、取消事件、全天事件、重复提醒、已完成提醒、无日期提醒、跨时区午夜边界、计数档位和单来源回退。
- 完整 `CalendarProTests` 633 项，0 失败，包含上述 49 项。
- 完整 `CalendarProUITests` 12 项，0 失败。在独立应用标识下检查了无来源时隐藏入口、预览的两类数量、关闭再恢复标记、紧凑宽度、翻月和键盘导航。[日历显示设置截图](./screenshots/2026-12-13-markers-settings.png)来自界面测试。
- Debug 构建成功，部署目标为 macOS 14，架构为 arm64。

### 复现命令

```bash
xcodebuild test -project CalendarPro.xcodeproj -scheme CalendarPro \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/calendar-pro-marker-tests \
  -parallel-testing-enabled NO \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
  -only-testing:CalendarProTests/EventServiceTests \
  -only-testing:CalendarProTests/MonthCalendarServiceTests
```

```bash
xcodebuild test -project CalendarPro.xcodeproj -scheme CalendarPro \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/calendar-pro-marker-tests \
  -parallel-testing-enabled NO \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
  -only-testing:CalendarProTests

xcodebuild test -project CalendarPro.xcodeproj -scheme CalendarPro \
  -destination 'platform=macOS' -derivedDataPath "$(mktemp -d)" \
  -parallel-testing-enabled NO -only-testing:CalendarProUITests \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
  'PRODUCT_BUNDLE_IDENTIFIER=com.yelog.markercheck.$(PRODUCT_NAME:rfc1034identifier)'

xcodebuild build -project CalendarPro.xcodeproj -scheme CalendarPro \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath /tmp/calendar-pro-marker-build \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-
```

构建中仍有既有的 EventKit 提醒查询 Swift 6 并发警告和 App Intents 元数据跳过提示，均不在本次改动范围。

### 离屏视觉检查

使用实际 `CalendarGridView` 和 `CalendarDayMarkerSummaryView`，搭配每天都有安排的示例计数生成五张预览。

| 场景 | 结果 |
| --- | --- |
| [中文浅色 360 pt](./screenshots/2026-12-13-markers-zh-light.png) | 仅日程、仅提醒和两者都有可直接区分，短条不挤压日期和农历 |
| [中文深色 360 pt](./screenshots/2026-12-13-markers-zh-dark.png) | 选中日、班休角标、节气和高密度标记可同时辨认 |
| [中文深色 340 pt · 整月数量](./screenshots/2026-12-13-markers-zh-dark-counts.png) | 数字替换副标题，日程左列、提醒右列，两位数不溢出 |
| [英文浅色 340 pt](./screenshots/2026-12-13-markers-en-light.png) | 示例统计行未截断，无农历时短条位于日期数字下方 |
| [英文深色 340 pt · 只看日程](./screenshots/2026-12-13-markers-en-dark-events.png) | 提醒短条和数字同步隐藏，统计行保留筛选状态 |

### 独立窗口交互检查

用临时 AppKit 测试窗口加载真实 `CalendarPopoverView`，传入示例数据并在窗口内模拟按键和点击。以下结果来自单独的交互检查，不计入上述 XCTest 数量。

1. 按下 Option 后显示各日数量，松开后截图与初始状态逐字节相同。
2. 点击固定数量，再点击提醒分类，网格只保留紫色提醒及其数字。[查看筛选截图](./screenshots/2026-12-13-markers-filter-reminders.png)
3. 模拟提醒来源变为不可用，网格恢复蓝色日程，统计行仅有日程静态数量和整月数量按钮。[查看单来源截图](./screenshots/2026-12-13-markers-events-only.png)
4. 恢复两种来源并模拟重新打开弹层，截图与初始状态逐字节相同。

### 尚未验证

- 未在真实账户中用 EventKit 数据核对跨日、重复提醒、已完成提醒和权限撤销后的实际计数。
- 独立窗口没有覆盖实际菜单栏弹层的焦点切换、窗口材质、阴影及监听释放。
- 未运行 VoiceOver 逐格朗读，也未覆盖系统放大字体和辅助功能显示设置。

## 后续手动回归

1. 在已授权的测试账户创建跨午夜日程、全天日程、标为空闲的日程、已取消日程和重复提醒，核对日期格短条、整月数量和选中日期统计行。
2. 依次切换到只看日程、全部隐藏、只看提醒和全部显示。每次都核对设置预览，重开弹层并完全退出再启动，确认分类保持且日程列表和提醒看板内容不变。
3. 只看日程时撤销日历权限，确认提醒标记仍隐藏，提醒按钮可用。恢复权限后应重新显示日程。分别只启用一种来源，确认可以关闭和恢复该类标记。
4. 在标准和紧凑宽度、浅色和深色模式下按住 Option，松开后确认农历恢复。点击固定整月数量后关闭最后一类，确认统计行保留、数量按钮禁用、Option 无效。重新开启一类后应显示原副标题。
5. 关闭总开关，确认统计行隐藏。重新开启后检查分类选择仍保留，再恢复日历默认设置并确认两类都开启。
6. 翻月后选中日期不在新网格中时，确认统计行隐藏且不会显示 0。返回选中日期所在月份后统计行恢复。
7. 用 VoiceOver 检查日期格是否朗读可用类别的准确数量，以及分类按钮的选中态和提示。
