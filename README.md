<p align="center">
  <img src="./calendar-pro.png" alt="Calendar Pro Icon" width="144" height="144" />
</p>

<h1 align="center">Calendar Pro</h1>

<p align="center">
  在 Mac 菜单栏看班休、查日程、进会议、排假期。
</p>

<p align="center">
  macOS 14+ · SwiftUI + AppKit · EventKit · Sparkle
</p>

<p align="center">
  <a href="https://github.com/yelog/calendar-pro/releases/latest">下载稳定版 DMG</a> ·
  <a href="#快速开始">安装与本地开发</a> ·
  <a href="./CHANGELOG.md">更新记录</a>
</p>

<table>
  <tr>
    <th>亮色主题 · 日程列表</th>
    <th>暗色主题 · 时间轴</th>
  </tr>
  <tr>
    <td align="center">
      <img width="360" alt="亮色月历中的春节连休、补班标记和单日日程列表" src="./docs/screenshots/calendar-light.png" />
    </td>
    <td align="center">
      <img width="360" alt="暗色月历中的单日时间轴，按时间展示日程和提醒事项" src="./docs/screenshots/calendar-dark.png" />
    </td>
  </tr>
  <tr>
    <th colspan="2">日程详情与一键入会</th>
  </tr>
  <tr>
    <td colspan="2" align="center">
      <img width="710" alt="左侧是设计评审的会议议程和加入腾讯会议按钮，右侧月历显示每天的日程和提醒事项数量" src="./docs/screenshots/event-detail.png" />
    </td>
  </tr>
</table>

## 概览

Calendar Pro 是 macOS 原生菜单栏日历。点开时钟即可查看今天的安排、周末是否补班和下个假期。已有的日历与提醒事项继续由系统管理。

最新稳定版为 `0.3.10`。详见[更新记录](./CHANGELOG.md)。

## 使用指南

在设置窗口按 ⌘F 搜索「开机」「农历」「总览」等关键词，用 ↑ / ↓ 选择结果，按回车跳到对应设置，按 Esc 清空搜索。大多数设置即时生效。通过页面内的链接前往其他设置后，点「返回」可回到原来的位置。

| 想做的事 | 操作 |
| --- | --- |
| 切换主题 | 在「设置 → 月历外观 → 主题样式」选择「经典」（默认）或 Liquid Glass（macOS 26 及以上）。明暗跟随系统。预览使用示例数据，可翻月和选择日期。 |
| 调整月历 | 在「设置 → 月历外观」预览宽度、周起始日、行数、周末、日程与提醒标记和农历。蓝色粗体数字和左侧小圆点表示今天，蓝色圆角框表示选中。选中今天或班休日时，原有标记仍然可见。 |
| 自定义菜单栏 | 在「设置 → 菜单栏」勾选显示项，拖动左侧手柄或点右侧箭头排序。切换「平时」「临近日程」「专注中」查看示例。节假日倒计时、日程提示和番茄计时固定在末尾。 |
| 显示天气 | 先在「设置 → 天气」开启天气，选择自动定位或手动搜索城市。要在菜单栏显示气温，再到「设置 → 菜单栏 → 显示项」勾选「天气」并选择格式。 |
| 比较每天的安排 | 日期下方左蓝条表示日程，右紫条表示未完成提醒。短条越长，数量越多。按住 ⌥ 临时查看可见类别的整月数量，点击「整月数量」可保持显示到弹层关闭。 |
| 隐藏或恢复月历标记 | 点击选中日期下的「日程」或「提醒事项」，可分别开关对应标记。两类都关掉后，仍可点击原处恢复。重启应用后保留选择，日程列表和提醒清单不受影响。要连同统计行一起隐藏，在右下角「显示选项」关闭「显示日程与提醒标记」。 |
| 查看当天安排 | 在「设置 → 日程视图 → 单日」启用单日视图，选择「列表」（默认）或「时间轴」。也可点「当天安排」旁的时钟或列表图标切换，两处同步并记住选择。双击时间轴的空白时段可新建日程。 |
| 查看多天安排 | 在「设置 → 日程视图 → 总览」启用总览，选择未来 30、90、180 天或不限。单日和总览分别选择来源。设置页顶部的「单日／总览」只切换正在编辑的内容，月历仍记住上次查看的视图。 |
| 管理跨日期的提醒 | 点月历底栏的「提醒清单」，在独立浮窗筛选今天、逾期或无日期的提醒。点「…」切换分组或显示已完成。按 Esc 收起浮窗，月历仍在原处。在「设置 → 提醒清单」可隐藏入口、单独选择列表，或设置完成后保留多久，不影响单日和总览。 |
| 共享屏幕 | 在「设置 → 通用」或月历右下角的显示选项中开启「隐藏日程和提醒事项标题」。菜单栏、日程列表、时间轴、提醒清单、搜索结果和系统通知使用通用标题。临近卡片和日程通知也会隐藏地点。详情和编辑窗口仍显示原文。 |
| 调整面板布局 | 打开「设置 → 面板布局」，选择「极简」「办公」或「生活」，核对变化后点「应用布局」。可在本页撤销，或拖动模块调整顺序。预设保留番茄时钟和已选来源。「极简」和「生活」会关闭单日和总览，日程通知将失去来源。 |
| 接入日程与待办 | 分别点击「连接日历」「连接提醒事项」。不授权也可以使用月历和节假日。开机启动由你决定。 |
| 找一条安排 | 在月历中按 ⌘F，按标题、日期区间和来源筛选。默认查选中日期前后各 30 天，无结果时可扩大到 366 天。按 Esc 返回。 |
| 快速新建 | 在月历中按 ⌘N 新建日程，按 ⇧⌘N 新建提醒。输入「明天下午三点项目评审，持续半小时」，核对后选择「应用时间」或「保留原文和时间」，再保存。时间识别在本机完成。 |
| 继续编辑草稿 | 新建或编辑日程、提醒事项时，点外部或切换到其他应用会一并收起月历和编辑器。点编辑器的 × 或按 Esc 只收起编辑器。有改动时，在月历顶部点「继续编辑」可恢复。每次运行仅在内存中保留一份草稿，退出后不保留。 |
| 智能新建 | 月历获得焦点后按 ⌘V，或拖入一张截图。也可右键点 `+` 或在普通新建标题下选择「从文字或截图新建…」。核对可编辑的日程和提醒事项后，点「创建 N 项」。 |
| 连接 AI 客户端 | 在「设置 → MCP 服务」启用本机服务，选择访问范围，核对写入权限后添加客户端配置。首次连接建议保留只读模式，详见 [MCP 使用说明](./docs/mcp.md)。 |
| 查看临近日程 | 「设置 → 日程提醒」可选仅圆点、简短倒计时或标题和倒计时。默认提前 15 分钟出现空心点，开始后变为实心。简短模式在最后 5 分钟显示倒计时，开始后 3 分钟内显示「刚开始」。升级保留原有样式。 |
| 接收系统通知 | 在「设置 → 日程提醒」开启「发送日程通知」，允许日历和通知权限后可发送测试通知。默认提前 5 分钟静音提醒一次，可选开始时再提醒、播放提示音或只通知线上会议。菜单栏提示可独立关闭。 |
| 快速入会 | 点月历中的日程卡片或使用通知操作。有会议链接时可加入，线下日程可看地点和详情。同一时刻有多场时先选择。只想对本次日程追加通知，可点「开始时再提醒」。 |
| 从其他应用操作 | 在「设置 → 通用 → 全局快捷键」为显示月历、新建日程、新建提醒和入会选择组合键。默认均未设置。 |
| 跨地区约时间 | 在「设置 → 地区与节假日」启用地区，指定工作地区来确定班休和节假日倒计时。点「节日类别」选择要显示的节日。其他已启用地区的假期会在选中日期和日程编辑器中提示。 |
| 安排休假 | 中文界面下，工作地区选中国大陆或香港，点击底部「休假规划」。按 1 到 5 天的请假预算同屏比较方案、复制方案图或计算工作日。选择目标日历后复查定时日程冲突，确认后才会写入全天占位。 |
| 在开会前专注 | 在「设置 → 番茄时钟」启用。卡片根据已选日历建议结束时间，默认留 5 分钟准备，可设为 0–30 分钟。点「专注到…」到点即停，或仅本次沿用原时长。看到「未检查日程」时仍可手动计时。 |
| 调整本轮和下一轮 | 空闲时点卡片右下角的计时器图标临时调整时长，也能右键未完成的提醒事项选「开始专注」。新启用时休息结束后默认等待确认，旧版已启用的用户保留自动续轮。遇到日程冲突时都等你选择。 |
| 从通知继续专注 | 在「设置 → 番茄时钟 → 阶段结束提醒」开启「发送系统通知」并允许通知。休息结束且正在等待确认时，展开通知即可选「开始下一轮」或「再休息 5 分钟」。若已自动续轮，通知只提示已开始。 |
| 查看专注统计 | 点卡片上的「查看统计」或「今日…分钟」，计时中从更多菜单打开。提前休息记为跳过，结束专注或确认关闭计时器记为中断。两者都不计入完成时长和长休息轮次。[计时与统计规则](./docs/plans/2026-12-27-pomodoro-calendar.md) |
| 检查版本和更新 | 月历设置按钮出现小圆点时，打开「设置 → 关于与更新」查看新版和下载大小。默认约每天自动检查一次，可单独开启自动下载并在退出时安装。检查失败时可重试或前往 GitHub 下载。 |

月历获得键盘焦点后，按 ← / → 移动一天，↑ / ↓ 移动一周，⌘← / ⌘→ 切换月份，⌘T 回到今天。退出应用可使用右下角的显示选项菜单。更多边界和手工验证步骤见[开发记录](./docs/plans/2026-12-12-work-calendar.md)。

### 日程提醒

在「设置 → 日程提醒」顶部查看提醒来源，点「更改来源」可直接调整。启用单日时，提醒优先使用单日来源，即使月历正在显示总览。若单日里的「日历」已关闭，日程通知也会失去来源。只有关闭整个单日视图后，才会使用总览的选择。两种视图都关闭时没有提醒来源。

菜单栏还可显示有截止时间的提醒事项。系统日程通知只处理有具体时间的日历日程，跳过全天、空闲、已拒绝、已取消或已结束的日程。页面中的示例会议可用来对比两种提示时间，测试通知只验证系统通知能否发送。

开启通知后，Calendar Pro 在本机安排提醒，不改动原日历的闹钟。默认跳过与已有日历闹钟同一分钟的自动通知。若系统日历没有发送这些提醒，可关掉此项。手动为单次日程追加的开始提醒优先。通过 Calendar Pro 成功打开会议链接后会取消该场后续通知。

通知受 macOS 通知权限和专注模式影响。应用运行时会更新未来 7 天内最近的 48 条通知，重新打开或唤醒时核对变更。退出应用后，已安排的通知可能继续送达，期间改期、取消的日程要等下次启动才能同步。如需停止通知，请先在设置中关闭开关。

### 从短信或截图新建

例如，粘贴「12 月 22 日 14:00–15:00 在松林厅开新品评审会。请在 12 月 21 日 17:00 前提交原型。」基础识别会建议一条日程和一条截止提醒。可以勾选其中一项，点开修改，也可以输入「评审改到下午 3 点」。回车只更新草稿。创建前请核对日期、时区、时间和日历或清单。

- 一次处理一张图片、最多三项。截图先在本机识字，文字可删改。截图里有「明天」「下周二」等说法却没有明确发送日期时，需要补充日期。「3 点」等含糊时间需手动确认。
- 可能重复的事项默认不勾选，普通时间冲突只提示。部分创建失败时可单独重试。窗口关闭前可撤销本次创建，已被外部修改或无法核实的事项会保留。
- 在「设置 → 智能新建」选择识别方式。默认的基础识别使用本机规则，适合格式清晰的中文通知。可选本机 AI 依赖支持 Apple 智能的系统、设备和语言。不可用时可手动选基础识别。
- 自定义 AI 支持 OpenAI 兼容（Chat Completions）和 Anthropic（Messages）两种接口格式。选择格式后填写 API 前缀（例如 `http://127.0.0.1:3425/v1` 或 `https://api.openai.com/v1`），应用会拼接生成和模型列表路径。远端服务必须使用 HTTPS，只有 `localhost`、`127.0.0.1`、`[::1]` 可使用本机 HTTP。密钥按接口格式与完整前缀保存在 macOS 钥匙串；测试连接和加载模型可直接使用尚未保存的草稿，点击「保存配置」后才应用变更。模型可从列表选择，也可手动输入。测试连接只使用虚构会议，服务费用和数据保留规则由所选服务商决定。
- 自定义 AI 的服务配置在同一个设置窗口内保留草稿。切页或切换识别方式时，若有新输入的密钥，应用会先询问是否保存。选择「放弃新密钥」只清除新输入的密钥，其他编辑内容仍可继续修改。关闭设置窗口时若有未保存的更改，应用会再次询问。
- 选择自定义 AI 时，点击「发送文字并识别」或按 ⌘↩ 才发送输入框文字、日期和时区上下文及提取要求。请先删除验证码等私人内容。不会附加截图、已有安排、通讯录或日历账户。修改指令在本机处理，应用不保存这次输入和改稿历史。

## 核心特性

- **可配置菜单栏显示项**支持单独开关和排列日期、时间、星期、农历、节假日和天气。番茄计时格式可在菜单栏设置中调整。
- **应用独立时区**：通用设置支持跟随系统或搜索指定时区，状态栏、月历、日程和提醒统一显示；编辑器固定打开时的时区，保留已有事项的时间语义。
- **原生月历弹层**支持月份切换、年份/月选择器、今日高亮和周起始日配置。日期下方的短条分别表示日程和未完成提醒的数量。
- **农历与传统节日**：支持多种农历展示格式，适合中文用户的日常查看习惯。
- **老黄历**：基于农历日柱提供当日宜忌建议。
- **地区化节假日**：内置中国大陆、香港、美国、英国节假日提供方，支持远程节假日清单刷新与缓存回退。
- **公历纪念日**：支持公历节日与纪念日展示。
- **天气**：开启天气模块后，点年月旁的云朵可切换月历天气图标。单击天气摘要打开多日预报，比较气温、降水和日程数量。点预报行可跳到对应日期，跨月也能查看当天安排。预报天数和可用指标取决于所选平台。
- **番茄钟**：内置番茄工作法计时器，支持阶段结束提醒，菜单栏显示计时状态，含统计面板。
- **拼假建议**：自动识别法定假日与周末组合，给出拼假机会提示。
- **日历与提醒事项集成**：基于 EventKit 读取系统日历和提醒事项，可按日历源/列表精细筛选；支持创建、编辑、删除日程和提醒事项。
- **MCP Agent 集成**：应用包内置 `CalendarProMCPBridge`，支持其他 AI Agent 通过 MCP 查询当天安排、关键词搜索、读取详情，以及按权限创建、更新、完成和二次确认删除日程或提醒事项。配置和安全边界见 [MCP 使用说明](./docs/mcp.md)。
- **详情体验完善**：点击日程可打开独立详情窗口，展示参会人、备注、日历颜色和会议链接（支持 Zoom、Google Meet、Microsoft Teams、腾讯会议、飞书、Webex、钉钉等平台识别与一键加入）；提醒事项支持完成状态切换和打开系统提醒事项应用。
- **菜单栏提示**：支持中文日期样式、按分钟或按秒动态刷新、来源色圆点和日程倒计时。
- **桌面应用能力**：支持开机启动、Sparkle 自动更新（稳定版与预发布版双通道）、签名打包与 DMG 分发。

## 适用场景

- 希望在菜单栏快速查看日期、时间、星期和节假日。
- 需要一个比系统日历更轻、更聚焦"查看与快速操作"的月历工具。
- 希望在中文语境下同时看到农历、老黄历、法定节假日和调休信息。
- 习惯在菜单栏快速浏览当天会议和提醒事项，而不是频繁切换到完整日历应用。
- 需要番茄钟辅助专注工作，并希望计时状态在菜单栏可见。
- 需要快速查看天气，结合日历规划出行。
- 寻找法定假日附近的拼假机会，提前规划长假。

## 功能边界

- 这是一个菜单栏日历与信息查看工具，以"查看、跳转、快速处理"为核心。
- 支持基本的日程与提醒事项创建、编辑、删除，但不以替代完整日历应用为目标。
- 智能新建只生成待核对的草稿。它不会后台读取短信或剪贴板、自动更新已有安排、邀请他人或设置会前通知。提醒事项的截止时间与系统通知分开。
- 节假日数据目前聚焦中国大陆、香港、美国、英国，尚未内置全球规则引擎。
- 天气数据依赖远程 API，首次使用可授予位置权限或手动搜索城市；和风天气需要在设置中填写自己的 API Host 与 API Key。

## 技术架构

- `AppKit` 负责菜单栏状态项、弹层生命周期和独立详情窗口等桌面交互外壳。
- `SwiftUI` 负责弹层、设置页和详情界面，保持界面实现现代化且易维护。
- `EventKit` 提供系统日历与提醒事项读写能力。
- `Sparkle` 提供稳定版与预发布版自动更新能力。
- 节假日数据采用"内置 JSON + 远程 Manifest + 本地缓存"策略，在离线场景下依然可用；GitHub Actions 每日从官方公告镜像校验并创建或更新数据 PR，合并后即可更新 Feed，无需为新年度数据单独发版。
- 天气数据通过远程 API 获取，默认使用 Open-Meteo；也可在设置中切换到和风天气，适合中国大陆网络与本地 AQI 口径。自动位置优先使用系统定位，失败时回落到 IP 定位。

## 节假日显示流程

```mermaid
flowchart TD
    N[GitHub Actions 每日校验官方公告\n并创建/更新数据 PR] --> O[合并后更新 feed/holidays manifest + payloads]
    O --> A
    A[HolidayFeedClient 刷新远程 manifest] --> B[HolidayCacheStore 缓存各地区各年份 JSON]
    B --> C[BundledHolidayDataLoader 按 region/year 读取]
    D[App Bundle 内置 Holidays JSON] --> C
    C --> E[MainlandCNProvider / HongKongProvider / USProvider / UKProvider]
    E --> F[HolidayResolver]
    G[MenuBarPreferences\nactiveRegionIDs / enabledHolidayIDs] --> F
    F --> H[CalendarDayFactory.makeMonthGrid]
    H --> I{是否为工作地区}
    I -->|是| J[CalendarDay.badges]
    I -->|否| S[地区名称与班休提示]
    J --> K[CalendarDayCellView]
    K --> L{badge kind}
    L -->|statutoryHoliday / publicHoliday| M[节假日名称与休假标记]
    L -->|workingAdjustmentDay| W[补班标记]
    L -->|无 badge| R[回退显示农历/节气文本]
```

## 快速开始

从[稳定版发布页](https://github.com/yelog/calendar-pro/releases/latest)下载 DMG。打开后将 Calendar Pro 拖到「应用程序」，启动应用，点击菜单栏中的日期或时间。

### 环境要求

- macOS `14.0+`
- 本地编译需要 Xcode `16+`，原生 Liquid Glass 需要 Xcode `26+` 构建
- 查看和编辑日程或提醒事项时，需要分别授予对应的系统权限

### 本地开发

```bash
open CalendarPro.xcodeproj
```

或直接使用命令行：

```bash
xcodebuild build \
  -project CalendarPro.xcodeproj \
  -scheme CalendarPro \
  -destination 'platform=macOS'
```

### 运行测试

日常开发先预览范围。`python3 tools/affected_tests.py` 默认读取相对 `HEAD` 的已暂存、未暂存改动和未跟踪文件。工作区有多项任务时，传入本次修改的仓库相对路径。

```bash
python3 tools/affected_tests.py CalendarPro/Features/Events/MeetingActionResolver.swift
python3 tools/affected_tests.py CalendarPro/Features/Events/MeetingActionResolver.swift --run
```

工具优先匹配同名 XCTest 类，找不到时检查测试中直接引用的 Swift 类型。单个测试类的文件如果只增改了测试方法，就只选这些方法。改动共享辅助代码或同一文件包含多个测试类时，按文件选择单测类。UI 测试始终精确到方法。

预览会列出候选范围和命令，执行时检查实际通过数。请结合改动内容复核间接调用方。遇到无法匹配的文件或无法确定具体方法的 UI 改动时，工具会提示补充判断，`--run` 会停止，避免误跑。

用 `--only` 指定复核后的完整集合，可重复传入单测类、单测方法或 UI 方法。工具复用 `.build/ScopedTests` 构建缓存，使用独立的应用标识，涉及 UI 时串行执行。

```bash
python3 tools/affected_tests.py --run \
  --only CalendarProTests/CalendarSearchTests \
  --only CalendarProUITests/CalendarPopoverUITests/testSearchAndReturnToCalendarWithoutGrantingAccess
```

**完整回归**时使用以下命令。共享 Scheme 的默认测试动作会执行全部单测和 UI 测试。

```bash
xcodebuild test \
  -project CalendarPro.xcodeproj \
  -scheme CalendarPro \
  -destination 'platform=macOS'
```

已安装并运行 Calendar Pro 时，可用独立的应用标识和临时构建目录验收全部 UI 用例。签名参数只对这次测试生效。

```bash
xcodebuild test -project CalendarPro.xcodeproj -scheme CalendarPro \
  -destination 'platform=macOS' -derivedDataPath "$(mktemp -d)" \
  -parallel-testing-enabled NO \
  -only-testing:CalendarProUITests \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
  'PRODUCT_BUNDLE_IDENTIFIER=com.yelog.holidaycheck.$(PRODUCT_NAME:rfc1034identifier)'
```

节假日同步工具使用 Python 标准库，可单独校验：

```bash
python3 -B -m unittest tools/tests/test_sync_holidays.py
python3 tools/sync_holidays.py --years 2027 --dry-run
```

`tools/sync_holidays.py` 会校验 `gov.cn` 公告来源、放假/调休日期、重复项和跨年记录，只在内容变化时更新 Feed、内置资源与 Manifest。Manifest 版本采用带时间的单调值，保证同一天内的修订也能被客户端识别；跨年记录只有在目标年份已有完整年度数据时才合并，不会发布单独由邻年公告拼出的“半套年份”。`tools/add_holiday_resources.rb` 负责把新增年份注册为 Xcode 资源。

`.github/workflows/sync-holidays.yml` 每天运行同步器并创建或更新 `automation/holiday-feed-sync` PR。仓库需要在 **Settings > Actions > General** 中允许 GitHub Actions 创建 Pull Request；数据在 PR 审核合并前不会上线。普通 Feed 数据更新不需要发版，但客户端刷新、缓存和提示逻辑的改动仍需随应用版本发布。

## 打包与分发

项目已内置打包脚本，可直接生成通用二进制 DMG：

```bash
bash scripts/build/package-app.sh
```

脚本会完成以下工作：

- 解析 Swift Package 依赖
- 归档通用二进制应用
- 将 `CalendarProMCPBridge` 嵌入 `CalendarPro.app/Contents/Helpers`
- 注入 Sparkle 公钥
- 对 App、Sparkle 和 MCP Bridge 进行本地 ad-hoc 签名
- 在正式签名模式下使用 Developer ID 对嵌套组件按顺序签名，并执行 hardened runtime 和嵌套签名校验
- 产出 `dist/CalendarPro-<version>-universal.dmg`

如需正式签名与公证，可结合以下环境变量启用：

- `CODESIGN_ENABLED=1`
- `APPLE_TEAM_ID`
- `APPLE_ID`
- `APPLE_APP_PASSWORD`

发布前，在 [CHANGELOG.md](./CHANGELOG.md) 对应版本下分别写入 `### Highlights (en)` 和 `### Highlights (zh-Hans)`，每种语言用 1–3 条等量的单行列表概括用户能感受到的变化。可参考 0.3.9，运行 `python3 tools/release_app.py check <版本>` 预检。

推送 `v*` 标签后，GitHub Actions 从 `main` 两个更新源的最大构建号递增，先上传 DMG、SHA-256 和 Sparkle 签名，再从公开链接下载并校验签名、校验和及包内版本。全部通过后才更新 appcast。预发布只写入预发布源，正式版写入两个源。若 Release 已创建但更新源尚未发布，可用同一标签重试以核验原包。
Sparkle appcast 默认通过 `raw.githubusercontent.com` 读取 [docs/appcast.xml](./docs/appcast.xml) 与 [docs/appcast-beta.xml](./docs/appcast-beta.xml)，避免 GitHub Pages 或自定义域名重定向导致更新检查失败。

## 权限与运行时行为

- 日历权限：用于读取和编辑系统日历中的日程。
- 提醒事项权限：用于读取提醒事项，并支持创建、编辑和切换完成状态。
- 登录项权限：开启开机启动时，系统可能要求用户在"系统设置 > 通用 > 登录项"中批准。
- 位置权限：天气功能可按城市搜索，也可使用当前位置获取天气数据；自动模式优先使用系统定位，拒绝或失败时回落到 IP 定位。
- 网络访问用于天气、节假日清单、Sparkle 更新检查，以及用户主动测试或调用的自定义 AI 服务。智能新建的基础识别和截图识字可离线使用。

## 项目结构

```text
CalendarPro/
├── App/                       # 菜单栏控制、弹层控制、详情窗口、更新与开机启动
├── Features/
│   ├── Almanac/               # 老黄历宜忌建议
│   ├── Calendar/              # 月历网格与日期模型
│   ├── Events/                # 日程/提醒事项访问、会议链接识别与加入
│   ├── Holidays/              # 节假日提供方、解析与注册表
│   ├── Lunar/                 # 农历、节气与传统节日
│   ├── MenuBar/               # 菜单栏文本渲染、刷新调度与即将开始事件监控
│   ├── Pomodoro/              # 番茄钟计时、提醒与统计
│   ├── VacationPlanning/      # 拼假机会分析
│   └── Weather/               # 天气获取、城市搜索与日期感知预报
├── Infrastructure/
│   ├── Data/                  # 节假日 Manifest、缓存与远程拉取
│   ├── AppLanguage.swift      # 语言切换
│   ├── AppLocalization.swift  # 本地化字符串
│   ├── LocaleFeatureAvailability.swift
│   └── TimeRefreshCoordinator.swift
├── Resources/
│   ├── Assets.xcassets/       # 应用图标与资源
│   └── Holidays/              # 内置节假日 JSON（mainland-cn / hong-kong / uk / us）
├── Settings/                  # 偏好设置与持久化
└── Views/
    ├── Popover/               # 弹层视图（月历、日程卡片、天气条、老黄历条、番茄钟条等）
    └── Settings/              # 设置页视图（通用、显示、日程与专注、智能与集成、关于与更新）

CalendarProTests/              # 单元测试
CalendarProUITests/            # UI 测试
feed/holidays/                 # 远程节假日数据源
tools/                         # 节假日同步与工程生成工具
scripts/build/                 # 打包、签名、公证脚本
CalendarProMCPBridge/          # MCP STDIO Bridge 可执行目标
docs/                          # appcast 与发布清单
```

## 当前已支持内容

- 菜单栏时间/日期/星期/农历/节假日组合展示
- 即将开始事件红点提示
- 中国大陆法定节假日与调休信息
- 香港公众假期数据
- 美国公众假期数据
- 英国公众假期数据
- 公历纪念日与节日
- 老黄历宜忌建议
- 月历日程与未完成提醒标记可独立开关，支持全部隐藏、重启后记住选择和按需查看整月数量
- 当前天气与逐日天气预报（含详细气象指标与城市搜索）
- 番茄工作法计时器（含阶段结束提醒与统计）
- 拼假机会分析
- 月历面板中的当天日程与提醒事项列表
- 日程与提醒事项的创建、编辑、删除
- 会议链接识别（Zoom、Google Meet、Microsoft Teams、腾讯会议、飞书、Webex、VooV Meeting、Whereby、GoTo Meeting、钉钉）
- 日历颜色在日程卡片中展示
- Sparkle 自动更新与稳定/预发布双通道

## 许可证

本项目基于 [MIT License](./LICENSE) 开源。

## 维护说明

- 如果你修改了节假日数据结构，请同时检查 [feed/holidays](./feed/holidays) 与 [docs/appcast.xml](./docs/appcast.xml) 相关流程。
- 新年度放假安排发布后，运行 `python3 tools/sync_holidays.py --years <year>`；日常同步由 `.github/workflows/sync-holidays.yml` 自动执行。同步产生的 PR 需要人工审核合并后才会进入线上 Feed。
- 如果你调整了发布逻辑，请同步更新 [scripts/build/package-app.sh](./scripts/build/package-app.sh) 和 [scripts/build/codesign-and-notarize.sh](./scripts/build/codesign-and-notarize.sh)。
