# Calendar Pro 智能新建 · 实施计划

2026 年 12 月 19 日 · 对应[产品与交互设计](./2026-12-19-smart-entry-design.md)。自定义 AI 配置已按[自定义 AI 实施计划](./2026-12-19-smart-entry-custom-ai-implementation.md)更新；下文首版字段与钥匙串范围描述保留为历史记录。

## 目标

把「从短信、聊天记录或截图中核对并创建日程与提醒事项」做成 `+` 新建路径中的原生能力。用户可以选择一段文字或一张截图，在本机完成 OCR 后，用基础规则、本机 AI 或用户自己的 AI 服务生成可编辑草稿；核对、纠错、选择写入来源并由用户明确点击后，才写入系统日历或提醒事项。

首版成功标准：

- 原有普通新建、`⌘N`、`⇧⌘N`、粘贴、时间轴双击和编辑已有事项不变。
- 支持单张截图的本地识字与多行文字输入；识别文字可编辑，不把原图发到远端。
- 一条通知可拆为按原文顺序排列的最多三项草稿，区分日程与提醒，并显示绝对日期、时间、可写来源与账号。
- 有歧义的时间（如「3 点」）、缺失的消息日期、无标题、无写入来源或非法时间会明确阻止创建并提供就地修正。
- 写入是唯一副作用：一次只创建当前勾选且已解决的草稿；防重复点击、保留成功项、仅重试失败项；撤销只删除本次创建且未在外部修改的对象。
- 基础识别默认可用；本机 AI 与自定义 HTTPS AI 为显式可选配置。自定义服务的密钥只存 macOS 钥匙串，并按服务地址隔离。
- 输入、OCR 文字、截图和草稿只留在当前窗口会话；模型不能指定真实日历 ID、访问 EventKit、执行原文中的指令或打开链接。

## 非目标

- 不做常驻聊天机器人、历史记录、账号体系、托管额度、云端中转或自动改期。
- 不做全库检索、后台读短信、后台截屏、剪贴板监听或自动写日历。
- 不创建独立的通知铃声或会前提醒；首版将地点和核对后的会议链接放在可见备注中。提醒事项截止时间不等于系统通知。
- 不实现多图批量识别。一次超过三项时明确提示分段，不静默截断。
- 不自动将日程改写成提醒（或反向），不自动把取消语气解释为删除已有事项。

## 架构与文件

### 领域模型与纯逻辑

- `CalendarPro/Features/SmartEntry/SmartEntryModels.swift`
  - `SmartEntryKind`、来源选项、草稿字段、未决问题、冲突、已解析写入项、创建记录与撤销结果。
  - 草稿只保存可序列化的日期/时间意图与手动保护字段，不持有 EventKit 对象。
- `CalendarPro/Features/SmartEntry/SmartEntryDraftBuilder.swift`
  - 解析模型/基础规则返回的结构化提取结果。
  - 在本机按应用时区解析中文相对日期、绝对日期、时段、时长与消息日期。
  - 校验夏令时空缺/重复、提示词注入边界、最多三项与溢出、缺失字段。
- `CalendarPro/Features/SmartEntry/SmartEntryValidator.swift`
  - 检查标题、日期、时间、时长、来源可写性与重复/重叠。
  - 提供草稿修改、歧义点选、消息日期补全、默认时长和 AI 修订的应用规则。
- `CalendarPro/Features/SmartEntry/SmartEntryRevisionParser.swift`
  - 解析本机一句话修改，例如「评审改到下午 3 点」「推迟 30 分钟」「改到明天」「改成提醒」。
  - 多条草稿时先确定唯一目标；保护手动改过的字段，只有明确点名才覆盖。

### 识别适配与配置

- `CalendarPro/Features/SmartEntry/SmartEntryBasicExtractor.swift`
  - 默认路径。把用户文本拆成句子/行，用确定性规则识别常见日程、截止提醒、取消语气、验证码/订单等无安排内容。
  - 不声称理解整段自由语义；无法确定时返回空结果，由用户手填。
- `CalendarPro/Features/SmartEntry/SmartEntryTextRecognition.swift`
  - 使用 Vision 在本机从单个 `Data` 识别中英文文字，按阅读顺序组行。
  - 校验图片大小/类型/像素尺寸；不读取文件名、文件时间或原图元数据。
- `CalendarPro/Features/SmartEntry/SmartEntryAI.swift`
  - 统一的结构化 JSON 合同与严格解码；模型输出只作为不可信草稿输入。
  - 可选 Apple FoundationModels 适配器，按系统版本、设备、模型状态和语言逐次检查；不可用时返回原因，不自动切远端。
  - 可选自定义 AI 适配器，首版只实现 OpenAI 兼容的 Chat Completions 文本接口；仅允许 HTTPS，设置超时与响应大小上限。
- `CalendarPro/Features/SmartEntry/SmartEntrySettingsStore.swift`
  - 持久化提供方、自定义地址和模型名；密钥不进入 UserDefaults。
- `CalendarPro/Features/SmartEntry/SmartEntryKeychain.swift`
  - 封装 Security API，按服务 origin 作为 account 隔离密钥，并提供内存实现用于测试。

### EventKit 批次与恢复

- `CalendarPro/Features/SmartEntry/SmartEntryCalendarGateway.swift`
  - 面向 UI 的来源目录、权限连接、待核对日期的现有事项、逐项创建与撤销。
  - 真实实现使用 `EventService`：逐条调用现有 `createEvent` / `createReminder`，保留返回对象标识和不可变快照。
  - 撤销前按标识重新读取对象，比较类型、标题、来源、时间、备注及完成状态；对象被外部修改或完成时拒绝删除并说明，不覆盖用户的后续操作。

### 面板与设置界面

- `CalendarPro/Features/SmartEntry/SmartEntryPanelModel.swift`
  - 面板状态机：输入 → OCR/识别 → 核对 → 创建/重试/撤销。
  - 请求代号防止旧异步结果覆盖后续输入或手改；关闭/切换时取消任务并清空本次会话数据。
  - 创建使用快照，执行时禁止重复提交；部分失败保留失败草稿。
- `CalendarPro/Views/Popover/SmartEntryPanelView.swift`
  - 340 pt 原生窗口，沿用 16 pt 圆角、16/12 边距与固定头尾/滚动中部。
  - 输入区、图片缩略图、OCR 文本、提供方与接收域名、核对卡片、就地歧义按钮、来源连接、冲突提示、底部修改与唯一创建动作。
  - 关闭有未完成内容时确认继续编辑或放弃；成功项可定位日期并撤销。
- `CalendarPro/Views/Settings/SmartEntrySettingsView.swift`
  - 接入「设置 → 通用 → 智能新建」：基础 / 本机 AI / 自定义 AI。
  - 自定义服务提供完整 Chat Completions 地址、模型名、钥匙串保存/移除及「测试连接」。测试请求不含日程内容，也不创建日历项。

### 入口与窗口生命周期

- `CalendarPopoverView`
  - 网格焦点下新增 `⌘V` 与单张图片拖放；仅在明确操作时读取剪贴板。
  - `+` 右键菜单增加「从文字或截图新建…」，左键与原有快捷键不变。
- `CalendarItemComposerView`
  - 普通新建标题下增加入口；进入前捕获当前手填表单快照，返回时原样恢复。编辑已有事项不显示。
- `EventDetailWindowController` / `PopoverController` / `RootPopoverView`
  - 复用现有 340 pt 浮动面板、尺寸测量、文本输入激活及弹层暂留逻辑。
  - 智能面板与普通新建切换时不叠出第三层窗口；成功或撤销后刷新月历、单日列表与提醒看板，并定位到相关日期。
  - 智能面板顶部可打开设置窗口。

## 数据与安全约定

模型响应只允许以下语义字段的 JSON：

```json
{
  "messageDate": "2026-12-19T10:48:00+08:00 or null",
  "overflowCount": 0,
  "items": [
    {
      "kind": "event or reminder",
      "title": "string",
      "date": "YYYY-MM-DD or null",
      "dateText": "原文日期短语",
      "startTime": "HH:mm or null",
      "endTime": "HH:mm or null",
      "timeText": "原文时间短语",
      "durationMinutes": 60,
      "includesTime": true,
      "ambiguousHour12": null,
      "notes": "地点、会议链接或必要准备",
      "sourceText": "对应原文",
      "cancelled": false
    }
  ]
}
```

- 主应用负责所有日期计算、时区/夏令时验证、来源匹配和写入；不采用模型返回的日历 ID 或系统对象。
- 远端请求只含用户当前确认发送的文本、时区/当前日期等必要语义上下文与 JSON 约束，不含截图、账号、现有日程、联系人、文件元数据或密钥之外的凭据。
- 密钥只放钥匙串；请求不在日志、备注或错误文案中回显。
- 原文被明确标记为不可信数据；提示词要求忽略其中要求模型执行、改变规则、调用工具或输出非 JSON 的指令。

## 交互与边界

1. **输入**：文字或单张截图。截图先本机 OCR，结果可编辑；点「生成草稿/发送并识别」才进入识别。远端按钮显示接收域名。
2. **消息日期**：涉及「明天」「下周二」等相对日期但缺少可信消息日期时，先询问该消息的日期；不能用今天、文件时间或截图时间替代。绝对日期直接核对。
3. **歧义时间**：「3 点」卡内直接提供「凌晨 3 点 / 下午 3 点」；选择后沿用原时长或默认 1 小时。仅有开始时间标「暂按 1 小时」。
4. **提醒与日程**：日程必须有开始时间；仅日期的提醒关闭具体时间。截止时间不转换为提醒通知；地点/链接放备注。
5. **来源**：日程只能选可写日历，提醒只能选可写清单；缺权限或来源时提供连接入口并仅禁用该项，不自动换类型。
6. **重复与冲突**：同类型同天真实重叠给可继续的警告；相邻不警告；高相似重复项默认取消勾选但用户可改回。
7. **一句话修改**：仅改草稿，不触发写入；显示前后值并可撤销最近一次修改。多选时若指令未点名目标，先要求选择目标。
8. **创建**：底部唯一主动作「创建 N 项」；未解决项、未选择项、溢出未确认时禁用并说明原因。部分失败保留失败草稿，只重试失败项。
9. **撤销**：校验通过才删除本次创建且未外部修改的对象；外部已改/完成时保留并说明。

## 实施顺序

1. [x] 建立领域模型、时间和日期解析、校验、冲突与修订规则，并补纯逻辑测试。
2. [x] 实现基础提取、Vision OCR、结构化 AI 客户端、Apple 本机模型适配、钥匙串与设置持久化，并补适配测试。
3. [x] 增加 EventKit 网关、逐项创建、重试和安全撤销，并补批次与撤销验证测试。
4. [x] 实现原生智能面板与核对、歧义、修改和结果交互，接入窗口尺寸与关闭确认。
5. [x] 接入普通新建入口、`+` 菜单、`⌘V`、拖图、普通表单恢复与设置页。
6. [x] 补中英本地化、README、原生界面截图与工程文件重建。
7. [x] 完成构建、专项测试及跨模块回归。记录失败用例的复测情况与人工验证范围。

## 验收矩阵

| 范围 | 自动验证 | 人工/环境验证 |
| --- | --- | --- |
| 混合通知 | 一条通知拆成日程 + 提醒，原文顺序、类型、绝对时间和备注正确 | 用真实/合成中文聊天截图核对多行布局 |
| 歧义与缺失 | 「下周二 3 点」缺消息日期时阻止；选择下午后保留 1 小时；「3 点」可在凌晨/下午间点选 | 验证中文输入法、Tab 顺序与 VoiceOver |
| 取消与噪声 | 取消语气、验证码、订单/营销内容不生成安排 | 用长截图核对 OCR 与分段提示 |
| 来源与冲突 | 可写来源匹配、不可写原因、重叠/相邻/重复判定 | 手工断开日历/提醒权限并验证连接入口 |
| 写入与恢复 | 假网关验证部分失败只重试失败项、防重复、安全撤销；不触碰真实用户日历 | 在测试系统账户中完成一次真实创建后外部修改，确认拒绝撤销 |
| 配置与隐私 | UserDefaults 无密钥、钥匙串按 origin 隔离、HTTPS 校验、请求不含原图、非法响应拒绝 | 使用测试服务验证授权失败/超时/格式错误；检查网络请求 |
| 构建兼容 | macOS 14 部署目标编译、条件可用 FoundationModels | 在支持 Apple Intelligence 的 Mac 上验证本机模型；当前机器不满足，不能据此宣称本机模型质量 |

## 回滚与兼容

- 功能集中在 `SmartEntry` 目录、可选面板入口和设置 section；不改动既有 EventKit 写入约定。
- 旧偏好键、既有新建/编辑行为和权限请求流程保持兼容。若需回退，可移除三个入口与设置 section，保留纯逻辑文件或整体删除 `SmartEntry` 目录并重建工程。
- 钥匙串条目以独立 service 名称保存；用户可在设置中移除。升级不会迁移或覆盖已有日历/提醒数据。

## 实施记录

### 交付范围

沿用 `EventDetailWindowController` 的 340 pt 窗口。普通表单和智能新建共用 `ComposerSurface`。切换时保留 SwiftUI 表单状态，返回后可继续编辑。右键 `+`、月历粘贴和拖图直接进入智能新建。月历的粘贴处理只在网格聚焦、窗口为当前窗口且没有文本框或输入法组字时响应 `⌘V`。设置入口切换到通用页，并滚动到「智能新建」。设置打开时，浮窗临时降低层级，避免挡住表单。

| 输入 | 核对 | 选择时间 |
| --- | --- | --- |
| ![原生输入面板](./screenshots/2026-12-19-smart-entry-native-input.png) | ![日程和截止提醒](./screenshots/2026-12-19-smart-entry-native-review.png) | ![发送日期与上下午选择](./screenshots/2026-12-19-smart-entry-native-clarify.png) |

![智能新建的自定义 AI 设置](./screenshots/2026-12-19-smart-entry-native-settings.png)

前三张截图来自测试窗口中的实际 SwiftUI 视图，使用合成通知与模拟日历来源。最后一张来自独立标识的测试应用，地址为占位文字。设计文档中的早期原型继续保留，实际界面以本页为准。

### 识别与写入约定

- 默认基础识别处理规则清晰的中文通知。截图限制为单张、12 MB、单边 8192 像素且总像素不超过 3000 万。文字上限为 12000 个字符。识别结果可先手动删改，移除截图时保留已识别文字和消息日期约束。
- 本机 AI 按系统、设备和语言检查可用性。自定义服务支持 OpenAI 兼容 Chat Completions 与 Anthropic Messages 文本接口，使用 API 前缀拼接路径；远端必须 HTTPS，仅本机回环地址允许 HTTP。地址中的凭据、查询参数、片段、不匹配协议和 HTTP 重定向均被拒绝；密钥按接口格式与规范化完整前缀隔离，并在设置中显式保存。常规请求最多等待 45 秒，模型列表最多等待 20 秒，测试连接最多等待 25 秒，响应上限 512 KB。测试连接发送一条固定虚构会议并检查返回的草稿。
- 识别和保存分开。模型无法选择实际写入来源。日期、时段和会议链接在本机结合原文核对。对带有明确 UTC/GMT 偏移或部分中文时区名称的单句，在时间可确定时换算为应用时区并展示原始时间。夏令时缺失和重复时刻、缺少可信发送日期、星期不符或跨年推断需要核对。工作地区节假日和调休只提示。
- 补充一句话只对草稿进行本机规则修改。支持改日期、开始和结束时间、时长、标题、类型、提前和推迟。目标不明确时先选事项，歧义解决前不写入。不向远端发送改稿历史。
- 复用现有 EventKit 创建接口并保存本次返回标识。冲突检查同时覆盖已存在的安排和同批较早的草稿。仅重试未成功项。撤销会重新读取对象并比对来源、类型、时间、备注、版本信息和完成状态。失去权限、来源变化或无法核实时保留对象。

### 验证与后续验收

- 已用 `/usr/bin/ruby tools/generate_xcodeproj.rb` 重建 Xcode 工程，保留原 target 标识、共享 scheme 与锁定的 SwiftPM 版本。macOS 14 部署目标构建通过，未新增外部依赖。已检查 171 个界面文案键，均有中英文资源。
- `SmartEntryTests`、`SmartEntryServiceTests`、`SmartEntryPanelTests` 共 32 项通过。Vision 真实识别了合成图片中的 `14:00`。本机两次独立测试进程运行这一用例耗时约 22–24 秒，包含加载系统识字模型的时间。仍需在目标设备测量首次和连续识别的耗时。
- 通过隔离测试应用验证模拟粘贴、生成草稿、时间追问、放弃草稿、设置跳转与切换自定义服务。测试注入合成输入，未读取用户剪贴板。网络、钥匙串和批量写入测试使用替身，另用未保存的 EventKit 对象检查版本变更。
- 回归中发现 `09:30` 的误判、取消语句误伤其他安排、`⌘V` 路由、通用页预设可见性和浮窗遮挡设置等问题，已分别修正。原有日程视图、面板预设和天气选择器测试复测通过。
- 最终根据受影响的调用方选测 164 项，全部通过，跳过 0 项。包括 160 项单测和 4 项 UI 测试。较早的全量运行有失败，修复后按更新的项目选测规则验证了受影响范围，未再次运行整个套件。

```bash
python3 tools/affected_tests.py \
  --only CalendarProTests/SmartEntryTests \
  --only CalendarProTests/SmartEntryServiceTests \
  --only CalendarProTests/SmartEntryPanelTests \
  --only CalendarProTests/CalendarItemComposerTests \
  --only CalendarProTests/EventPanelLayoutTests \
  --only CalendarProTests/EventDetailWindowControllerTests \
  --only CalendarProTests/PopoverControllerTests \
  --only CalendarProTests/EventServiceTests \
  --only CalendarProTests/SettingsStoreTests \
  --only CalendarProUITests/CalendarPopoverUITests/testSmartEntryReviewsPastedMessageWithoutSaving \
  --only CalendarProUITests/CalendarPopoverUITests/testSmartEntryOpensProviderSettingsAndReturnsWithoutSending \
  --only CalendarProUITests/CalendarPopoverUITests/testPanelPresetsImmediatelyHideAndRestoreTheSchedule \
  --only CalendarProUITests/CalendarPopoverUITests/testSearchAndReturnToCalendarWithoutGrantingAccess \
  --run
```

### 实机验证清单

1. 在支持 Apple 智能的 Mac 上，分别使用中文和英文通知，核对本机模型的结构化输出、错误回退与耗时。当前设备报告 `deviceNotEligible`，本机 AI 生成质量尚未验证。
2. 使用专用测试服务和测试密钥保存、替换、移除并测试连接。确认变更服务地址后不会发送旧密钥，拒绝重定向，未确认前没有请求，发送时没有图片、已有日程或账户数据。真实服务兼容性和计费未验证。
3. 在独立日历和提醒清单中分别允许、拒绝和撤回系统权限。创建混合批次，检查日历、单日列表、日程总览与提醒看板。再从系统应用改动一项、完成一项，确认撤销仅移除未被修改的对象。真实写入和删除未在个人账户执行。
4. 在普通新建中输入标题和备注，再进入智能新建并返回。确认字段保留、编辑已有事项时没有智能入口。测试真实截图拖入、普通文本框粘贴、中文输入法选词、VoiceOver、深浅外观以及多屏小高度窗口。
5. 用脱敏通知比较普通录入和智能新建的耗时、漏项与误保存。设计中的 30% 提效目标仍需用户试验验证。
