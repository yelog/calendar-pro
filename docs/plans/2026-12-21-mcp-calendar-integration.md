# Calendar Pro MCP 日程连接器实施计划

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** 为 Calendar Pro 增加一个本机优先的 MCP 日程连接器，让其他 AI Agent 在明确授权下查询、创建、更新、完成和删除日历事件及提醒事项。

**Architecture:** Calendar Pro 主应用继续独占 EventKit 权限和数据访问。一个随应用分发的 `CalendarProMCPBridge` 通过 STDIO 暴露标准 MCP 工具，并通过仅限当前用户访问的本机 IPC 调用主应用。MCP 工具层使用独立的 Codable DTO、来源白名单、写入模式、版本检查和短时确认令牌，避免把 EKEvent/EKReminder 或 SwiftUI 状态直接暴露给 Agent。

**Tech Stack:** Swift 6、SwiftUI、AppKit、EventKit、Foundation Codable、Network.framework 本机 IPC、XCTest。MCP SDK 版本先通过技术验证确定，保持 macOS 14 最低系统版本；若采用官方 Swift SDK，则固定到支持 macOS 14 的 0.12.x，不因为 MCP 单独提高最低系统版本。

---

## 1. 产品定义

### 1.1 用户价值

MCP 让用户可以在其他 Agent 中完成这些任务：

- 查看今天的事件和提醒事项
- 按关键字、日期范围、日历来源查找安排
- 获取事件或提醒事项的完整详情
- 新增事件或提醒事项
- 修改标题、时间、备注和来源
- 完成提醒事项
- 在确认后删除安排

首期目标用户是已经在同一台 Mac 上使用 Calendar Pro 和本地 AI Agent 的高频用户。日程数据仍以 macOS 日历和提醒事项为唯一事实来源，Calendar Pro 不建立第二套日程数据库。

### 1.2 产品边界

首期纳入：

- 日历事件
- 提醒事项
- 本机 Agent
- 当前用户已经授权的账户
- 明确选择的日历和提醒事项列表
- 读取、创建、更新、完成提醒事项

首期暂缓：

- 远程云端 Agent 直接访问本机
- 参会人邀请和会议响应
- 整个重复系列的编辑和删除
- 新建闹钟、通知和复杂重复规则
- 跨设备同步
- 后台替用户自动接受或拒绝写入

### 1.3 默认产品策略

| 能力 | 默认状态 | 开启条件 |
| --- | --- | --- |
| 查询来源 | 开启 | MCP 已启用且 macOS 权限可用 |
| 查询今天 | 开启 | 日历或提醒事项至少有一类权限 |
| 关键字搜索 | 开启 | 至少有一个可搜索来源 |
| 查看详情 | 开启 | 提供有效的事件或提醒事项 ID |
| 创建 | 关闭 | 用户在设置中开启写入，并选择目标来源 |
| 更新 | 关闭 | 用户在设置中开启写入，并选择目标来源 |
| 完成提醒事项 | 关闭 | 用户在设置中开启写入，并选择提醒事项列表 |
| 删除 | 关闭 | 用户开启删除，并对每次操作确认 |

## 2. 现有代码复用与改造范围

### 2.1 可直接复用的能力

- `EventService` 已经管理 EventKit 权限、日历列表、提醒列表、查询和 CRUD。
- `CalendarItemDateResolver` 已处理应用时区、浮动时间、全天事件、夏令时和提醒事项日期组件。
- `CalendarItem` 已统一事件和提醒事项的展示属性。
- `storeChangeRevision` 和 `.EKEventStoreChanged` 已提供外部变更通知基础。
- `SmartEntryCalendarGateway` 已封装部分创建和删除流程，可以复用来源排序和权限判断思路。
- `AppDelegate` 已持有共享的 `EventService`，适合挂载 MCP 控制器。

参考文件：

- `CalendarPro/Features/Events/EventService.swift`
- `CalendarPro/Features/Events/CalendarItem.swift`
- `CalendarPro/Features/Events/CalendarItemDateResolver.swift`
- `CalendarPro/Features/SmartEntry/SmartEntryCalendarGateway.swift`
- `CalendarPro/App/AppDelegate.swift`

### 2.2 必须补充的能力

- MCP 工具 schema 和版本化 DTO
- 事件、提醒事项和来源的脱离 EventKit 的可编码模型
- 独立的 MCP 来源白名单和读写策略
- 通过 `lastModifiedDate` 生成的并发版本
- 创建幂等键
- 写入预览和短时确认令牌
- 面向 Agent 的结构化错误
- 主应用和 STDIO Bridge 之间的本机 IPC
- MCP 设置页、状态指示、配置复制和审计摘要
- Bridge 的签名、打包和发布验证

事件的地点和链接目前由详情界面读取，但创建请求和编辑请求没有统一承载字段。MCP 适配前应给 `CalendarEventCreationRequest` 增加带默认值的 `location` 和 `url`，并让 `makeEditing` 保留已有值，避免破坏现有编辑流程。

当前 UI 搜索只按标题筛选，且范围限制为 366 天。MCP 搜索应扩展为标题、备注和地点，并保留明确的日期范围和结果上限。当前 UI 查询语义是“事件按开始时间，未完成提醒按截止时间”，MCP 输出要返回实际搜索范围和搜索依据。

## 3. MCP 工具清单

工具名称采用稳定的英文 snake_case。所有工具返回 `structuredContent`，同时返回一段适合 Agent 直接阅读的简短文本。工具错误使用结构化错误码，不把 EventKit 原始错误直接暴露给模型。

### 3.1 来源工具

#### `list_schedule_sources`

用途是让 Agent 先取得准确的日历和提醒事项列表，避免使用同名来源。

输入：

```json
{}
```

输出核心字段：

```json
{
  "eventCalendars": [
    {
      "id": "calendar-id",
      "title": "工作",
      "accountTitle": "iCloud",
      "writable": true,
      "allowed": true
    }
  ],
  "reminderLists": [
    {
      "id": "list-id",
      "title": "待办",
      "accountTitle": "iCloud",
      "writable": true,
      "allowed": true
    }
  ],
  "eventAccess": "ready",
  "reminderAccess": "ready",
  "writeMode": "read_only"
}
```

### 3.2 查询工具

#### `get_today_schedule`

输入字段：

- `includeEvents`，默认 `true`
- `includeReminders`，默认 `true`
- `includeCompletedReminders`，默认 `false`
- `sourceIds`，可选
- `limit`，默认 50，最大 100

语义：

- “今天”使用 Calendar Pro 当前显示时区
- 事件按与当天重叠判断，包含跨午夜事件
- 提醒事项按截止日期判断
- 返回 `timeZone` 和 `dayStart`，让 Agent 能解释边界

#### `search_schedule`

输入字段：

- `query`，可选，搜索标题、备注和地点
- `from`，可选 ISO 8601 日期或时间
- `to`，可选 ISO 8601 日期或时间
- `kinds`，可选 `event`、`reminder`
- `sourceIds`，可选
- `includeCompletedReminders`，默认 `false`
- `limit`，默认 50，最大 100
- `cursor`，可选

规则：

- 未提供日期时，默认查询今天前后各 30 个自然日
- 单次查询最多覆盖 366 个自然日
- 事件默认按开始时间进入结果，并在输出中标注 `searchBasis: start_date`
- 可选的增强模式可以按重叠窗口返回跨日事件
- 结果不足以覆盖全部数据时返回 `truncated: true` 和 `nextCursor`

#### `get_schedule_item`

输入字段：

- `kind`
- `id`

事件输出包括：

- 标题、开始时间、结束时间、全天状态、时区
- 日历 ID、日历名称、账户名称
- 备注、地点、链接
- 会议链接识别结果
- 取消状态、重复状态、参会人摘要
- `modifiedAt`、`version`

提醒事项输出包括：

- 标题、截止时间、是否包含时间
- 完成状态和完成时间
- 列表 ID、列表名称、账户名称
- 备注、链接、优先级、重复摘要、提醒摘要
- `modifiedAt`、`version`

参会人邮箱默认不返回，除非用户在设置中显式开启敏感详情。

### 3.3 写入工具

#### `create_event`

必填字段：

- `title`
- `calendarId`
- `startAt`
- `endAt`

可选字段：

- `timeZone`
- `allDay`
- `notes`
- `location`
- `url`
- `clientRequestId`
- `confirm`

约束：

- `endAt` 必须晚于 `startAt`
- 全天事件使用日期语义，结束日期仍遵循现有 EventKit 独占结束规则
- 未传 `timeZone` 时使用应用显示时区
- `clientRequestId` 在本地保留 24 小时，重复请求返回第一次创建结果

#### `update_event`

输入字段：

- `id`
- `patch`
- `expectedVersion`
- `confirm`

首期允许的 patch：

- `title`
- `calendarId`
- `startAt`
- `endAt`
- `allDay`
- `notes`
- `location`
- `url`

更新采用补丁语义。`expectedVersion` 必须与当前事件一致，否则返回 `conflict`。

重复事件首期只允许更新当前实例。工具必须明确返回 `recurrenceScope: this_event`。

#### `create_reminder`

必填字段：

- `title`
- `reminderListId`

可选字段：

- `dueAt`
- `includesTime`
- `notes`
- `clientRequestId`
- `confirm`

#### `update_reminder`

输入字段：

- `id`
- `patch`
- `expectedVersion`
- `confirm`

首期允许修改标题、列表、截止时间、是否包含时间和备注。

#### `set_reminder_completed`

输入字段：

- `id`
- `completed`
- `expectedVersion`
- `confirm`

该工具单独存在，避免 Agent 为了完成提醒事项而调用通用更新工具。

#### `delete_event` 与 `delete_reminder`

输入字段：

- `id`
- `expectedVersion`
- `confirmationToken`

删除流程分为两步：

1. 首次调用返回待确认摘要、影响范围和短时 `confirmationToken`。
2. 第二次调用携带令牌后执行删除。

令牌有效期 5 分钟，只能使用一次，绑定到具体 ID、版本和操作类型。重复事件首期只允许删除当前实例。

## 4. 数据契约和错误模型

### 4.1 统一日程对象

新增 `CalendarPro/Features/MCP/MCPModels.swift`，使用 Codable 定义以下模型：

```swift
enum MCPScheduleKind: String, Codable, Sendable {
    case event
    case reminder
}

struct MCPScheduleItemReference: Codable, Equatable, Sendable {
    let kind: MCPScheduleKind
    let id: String
}

struct MCPSourceDTO: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let accountTitle: String?
    let kind: MCPScheduleKind
    let writable: Bool
}

struct MCPScheduleItemDTO: Codable, Equatable, Sendable {
    let reference: MCPScheduleItemReference
    let title: String
    let startAt: Date?
    let endAt: Date?
    let dueAt: Date?
    let allDay: Bool
    let includesTime: Bool
    let timeZoneIdentifier: String?
    let source: MCPSourceDTO
    let notes: String?
    let location: String?
    let url: URL?
    let completed: Bool?
    let canceled: Bool?
    let recurrence: MCPRecurrenceDTO?
    let modifiedAt: Date?
    let version: String
}
```

`Date` 的 JSON 编解码统一使用 ISO 8601。返回对象始终带有 `version`，写入工具把它作为并发检查依据。

### 4.2 错误码

| 错误码 | 含义 | Agent 处理方式 |
| --- | --- | --- |
| `mcp_disabled` | MCP 未启用 | 提示用户到设置开启 |
| `permission_required` | macOS 权限不足 | 引导用户打开设置授权 |
| `source_not_allowed` | 来源不在白名单 | 重新查询来源或请求用户开启 |
| `source_not_found` | 来源 ID 不存在 | 重新调用来源工具 |
| `item_not_found` | 日程已删除或 ID 失效 | 重新搜索 |
| `read_only_source` | 来源不可写 | 选择可写来源 |
| `write_disabled` | 当前处于只读模式 | 请求用户开启写入 |
| `confirmation_required` | 需要二次确认 | 使用返回的确认信息 |
| `confirmation_expired` | 确认令牌过期 | 重新发起预览 |
| `conflict` | 外部修改后版本不一致 | 重新获取详情并让用户确认 |
| `invalid_schedule` | 时间范围无效 | 修正输入 |
| `unsupported_recurrence_scope` | 暂不支持该重复范围 | 使用当前实例范围 |
| `rate_limited` | 调用频率超限 | 退避重试 |
| `internal_error` | 未预期的内部错误 | 展示简短信息并记录日志 |

## 5. 权限模型

权限按拒绝优先的顺序判断：

```text
传输身份
  → MCP 总开关
  → macOS EventKit 权限
  → 读写模式
  → 事件日历白名单 / 提醒列表白名单
  → 操作类型权限
  → 版本检查
  → 删除或敏感操作确认
```

### 5.1 设置持久化

在 `SettingsStore` 中增加 `MCPPreferences`，保存：

- `isEnabled`
- `writeMode`
- `allowsDelete`
- `allowedEventCalendarIDs`
- `allowedReminderCalendarIDs`
- `includeSensitiveDetails`
- `launchAppWhenBridgeConnects`
- `auditLoggingEnabled`

来源 ID 使用 EventKit 的 `calendarIdentifier`。设置页面显示来源标题和账户名称，保存时只保存 ID。

### 5.2 传输安全

- MCP 边界使用 STDIO。
- 主应用 IPC 使用 `Network.framework` 监听随机 TCP 端口，并且只绑定 `127.0.0.1`。
- 描述文件权限设为 `0600`，监听器只接受回环地址连接。
- 描述文件位于 `~/Library/Application Support/CalendarPro/mcp/endpoint.json`，包含端口、进程 ID、随机 nonce 和协议版本。
- 令牌保存在 Keychain，服务名使用 `com.yelog.CalendarPro.mcp`。
- 日志中禁止写入备注、参会人邮箱、完整 URL、认证令牌和原始工具参数。
- 不接受来自局域网或公网的连接。

### 5.3 macOS 权限体验

MCP 调用不自动触发权限弹窗。权限缺失时返回 `permission_required`，设置页提供“连接日历”和“连接提醒事项”按钮。

设置页需要清楚区分：

- MCP 访问开关
- 日历权限
- 提醒事项权限
- AI Agent 写入开关
- 可访问来源

## 6. 技术架构

### 6.1 组件关系

```text
AI Agent
  │ MCP STDIO / JSON-RPC
  ▼
CalendarProMCPBridge
  │ 本机 RPC，127.0.0.1 随机 TCP 端口
  ▼
Calendar Pro 主应用
  ├─ MCPController
  │   ├─ MCPToolCatalog
  │   ├─ MCPAccessPolicy
  │   ├─ MCPConfirmationStore
  │   └─ MCPAuditLogger
  ├─ EventKitScheduleStore
  └─ EventService / EKEventStore
```

### 6.2 主应用模块

新增目录 `CalendarPro/Features/MCP/`：

- `MCPModels.swift`，工具输入、输出、DTO 和错误码
- `MCPToolCatalog.swift`，工具名称、描述和 JSON Schema
- `MCPToolHandler.swift`，工具分发和参数校验
- `MCPAccessPolicy.swift`，开关、来源白名单和操作权限
- `MCPConfirmationStore.swift`，短时令牌和一次性消费
- `MCPAuditLogger.swift`，脱敏调用记录
- `MCPEventKitScheduleStore.swift`，EventKit 到 DTO 的映射
- `MCPIPCServer.swift`，主应用本机 RPC 服务
- `MCPController.swift`，生命周期、状态和外部变更处理

新增协议，方便单测不依赖真实 EventKit 数据库：

```swift
@MainActor
protocol MCPScheduleStore: AnyObject {
    func listSources() async throws -> MCPSourcesDTO
    func query(_ request: MCPQueryRequest) async throws -> MCPQueryResultDTO
    func getItem(_ reference: MCPScheduleItemReference) async throws -> MCPScheduleItemDTO
    func createEvent(_ request: MCPCreateEventRequest) async throws -> MCPScheduleItemDTO
    func updateEvent(_ request: MCPUpdateEventRequest) async throws -> MCPScheduleItemDTO
    func deleteEvent(_ request: MCPDeleteRequest) async throws
    func createReminder(_ request: MCPCreateReminderRequest) async throws -> MCPScheduleItemDTO
    func updateReminder(_ request: MCPUpdateReminderRequest) async throws -> MCPScheduleItemDTO
    func deleteReminder(_ request: MCPDeleteRequest) async throws
    func setReminderCompleted(_ request: MCPSetReminderCompletedRequest) async throws -> MCPScheduleItemDTO
}
```

`MCPEventKitScheduleStore` 只负责调用 `EventService` 和映射 EventKit 对象。MCP handler 不直接持有 `EKEvent`、`EKReminder` 或 SwiftUI ViewModel。

### 6.3 Bridge

新增命令行 target `CalendarProMCPBridge`：

- 通过 STDIO 与 Agent 通信
- 读取主应用描述文件
- 应用未运行时按设置尝试启动主应用
- 等待主应用健康状态后转发调用
- 主应用不可用时返回 `app_not_running`，不自行操作 EventKit
- stdout 只输出 MCP 协议内容，诊断日志写 stderr

Bridge 放入：

```text
CalendarPro.app/Contents/Helpers/CalendarProMCPBridge
```

打包脚本需要复制、签名和验证该文件。设置页提供可复制的本机客户端配置。

### 6.4 IPC 协议

IPC 是内部协议，不向 Agent 暴露。每条请求包含：

```json
{
  "requestId": "uuid",
  "protocolVersion": 1,
  "nonce": "per-installation-nonce",
  "method": "tools.call",
  "payload": {}
}
```

响应包含：

```json
{
  "requestId": "uuid",
  "ok": true,
  "payload": {},
  "error": null
}
```

要求：

- 每个请求有超时
- 每个响应带对应 `requestId`
- 不依赖连接本身保存工具状态
- 预览令牌和幂等键由显式字段传递
- 主应用关闭时 Bridge 能得到明确错误

## 7. 实施里程碑

以下估算以一名熟悉 Swift、EventKit 和 macOS 打包的开发者为基准。每个里程碑都应先完成定向测试，再进入下一阶段。

### M0 技术验证和契约冻结

目标是用最小原型验证传输、权限和打包路径。

交付：

- 确定 MCP SDK 版本或自实现协议范围
- 验证 macOS 14 构建
- 验证主应用和 Bridge 的 EventKit 权限边界
- 验证至少两个目标 Agent 的 STDIO 配置
- 冻结工具名称、字段、错误码和版本策略
- 冻结本机 IPC 方案

修改范围：

- 新增 `docs/plans/2026-12-21-mcp-calendar-integration.md` 的决策记录
- 可能新增临时 `tools/mcp-spike/`，验证后删除或转为正式 target

验收：

- `xcodebuild build -project CalendarPro.xcodeproj -scheme CalendarPro -destination 'platform=macOS'` 通过
- Bridge 能完成 `initialize`、`tools/list` 和一个只读 ping
- 未授权时返回明确的权限错误
- 未验证通过前不引入正式写入工具

### M1 只读 Alpha

目标是让 Agent 稳定完成来源、今天、搜索和详情查询。

主要文件：

- 创建 `CalendarPro/Features/MCP/MCPModels.swift`
- 创建 `CalendarPro/Features/MCP/MCPToolCatalog.swift`
- 创建 `CalendarPro/Features/MCP/MCPToolHandler.swift`
- 创建 `CalendarPro/Features/MCP/MCPAccessPolicy.swift`
- 创建 `CalendarPro/Features/MCP/MCPEventKitScheduleStore.swift`
- 创建 `CalendarPro/Features/MCP/MCPIPCServer.swift`
- 创建 `CalendarPro/Features/MCP/MCPController.swift`
- 创建 `CalendarProMCPBridge/` target
- 修改 `CalendarPro/App/AppDelegate.swift` 挂载 `MCPController`
- 修改 `CalendarPro/Settings/SettingsStore.swift` 增加只读设置
- 修改 `CalendarPro/Views/Settings/SettingsRootView.swift` 增加 MCP 设置导航

测试：

- 创建 `CalendarProTests/MCP/MCPModelsTests.swift`
- 创建 `CalendarProTests/MCP/MCPToolCatalogTests.swift`
- 创建 `CalendarProTests/MCP/MCPQueryHandlerTests.swift`
- 创建 `CalendarProTests/MCP/MCPAccessPolicyTests.swift`
- 创建 `CalendarProTests/MCP/MCPIPCServerTests.swift`
- 创建 `CalendarProUITests/MCPSettingsUITests.swift`

验收重点：

- Agent 可以列出来源、查询今天、关键字搜索和读取详情
- 返回结果包含时区、来源、版本和搜索范围
- 未授权、来源未允许、无结果、日期范围无效都有结构化错误
- Calendar Pro UI 仍能正常使用，MCP 查询不阻塞主线程

### M2 受控写入 Beta

目标是加入创建、更新和完成提醒事项，同时保持可恢复和可审计。

主要文件：

- 修改 `MCPToolHandler.swift`
- 修改 `MCPAccessPolicy.swift`
- 创建 `CalendarPro/Features/MCP/MCPWriteGuard.swift`
- 创建 `CalendarPro/Features/MCP/MCPConfirmationStore.swift`
- 创建 `CalendarPro/Features/MCP/MCPIdempotencyStore.swift`
- 创建 `CalendarProTests/MCP/MCPWriteGuardTests.swift`
- 创建 `CalendarProTests/MCP/MCPConcurrencyTests.swift`
- 创建 `CalendarProTests/MCP/MCPIdempotencyTests.swift`

验收重点：

- 只允许白名单来源写入
- 只读模式拒绝所有写入
- 缺少 `expectedVersion` 或版本冲突时不会覆盖外部变更
- 重试同一个 `clientRequestId` 不会重复创建
- 创建和更新返回写入后的完整 DTO
- 完成提醒事项不会改变标题、备注和截止时间
- 每次写入产生脱敏审计记录

### M3 删除能力和正式发布

目标是加入受控删除并完成打包、签名、升级和用户文档。

主要文件：

- 创建 `CalendarPro/Features/MCP/MCPAuditLogger.swift`
- 修改 `CalendarPro/Features/MCP/MCPConfirmationStore.swift`
- 修改 `CalendarPro/Features/MCP/MCPToolHandler.swift`
- 修改 `scripts/build/package-app.sh`
- 修改 `scripts/build/codesign-and-notarize.sh`
- 修改 `docs/release-checklist.md`
- 修改 `README.md`
- 新增 `docs/mcp.md`，记录客户端配置和用户隐私说明

验收重点：

- 删除第一次调用只生成预览，不执行删除
- 令牌绑定 ID、版本和操作类型
- 令牌过期、重复使用和错误 ID 都不会删除数据
- Bridge 可在干净安装后的 `.app` 中运行
- Ad-hoc 签名和 Developer ID 签名都能验证嵌套 Bridge
- Sparkle 更新后 Bridge 仍然存在且可执行
- README 和设置页说明 Agent 可能读取日程内容

### M4 后续能力

根据 Beta 数据决定是否支持：

- 重复系列编辑
- 闹钟和通知
- 地点、链接和优先级完整写入
- 会议响应
- Streamable HTTP 直接端点
- 日程变更订阅

这些能力不应阻塞首期 MCP 发布。

## 8. 任务拆分

每个任务完成后先运行对应的最小检查，再开始下一个任务。

### Task 1 设计并测试 MCP DTO

**Files:**

- Create `CalendarPro/Features/MCP/MCPModels.swift`
- Test `CalendarProTests/MCP/MCPModelsTests.swift`

**Steps:**

1. 写 ISO 8601 日期编码、来源 DTO、统一日程 DTO 和错误码测试。
2. 运行 `xcodebuild test -project CalendarPro.xcodeproj -scheme CalendarPro -destination 'platform=macOS' -only-testing:CalendarProTests/MCPModelsTests`，确认新类型缺失导致测试失败。
3. 实现 Codable 模型、枚举和错误的可编码表示。
4. 重跑定向测试，确认日期、可选字段和错误码均通过。
5. 运行 `git diff --check`。

### Task 2 建立可测试的日程存储协议

**Files:**

- Create `CalendarPro/Features/MCP/MCPScheduleStore.swift`
- Create `CalendarPro/Features/MCP/MCPEventKitScheduleStore.swift`
- Modify `CalendarPro/Features/Events/EventService.swift`
- Test `CalendarProTests/MCP/MCPEventKitScheduleStoreTests.swift`
- Test `CalendarProTests/Events/EventServiceTests.swift`

**Steps:**

1. 写 mock store 测试，覆盖事件、提醒事项、来源和 ID 映射。
2. 运行定向测试确认协议和实现缺失。
3. 给 `CalendarEventCreationRequest` 增加可选地点和链接字段，默认值保持现有调用方行为；`makeEditing` 读取现有事件的地点和链接，`createEvent` 与 `updateEvent` 写回这两个字段。
4. 定义 `MCPScheduleStore`，实现 EventService 适配器。
5. 复用 `CalendarItemDateResolver`，禁止在 MCP 层重新实现日期转换。
6. 重跑测试并检查 EventKit 对象没有出现在 DTO 公共字段中。

### Task 3 实现查询工具

**Files:**

- Create `CalendarPro/Features/MCP/MCPToolCatalog.swift`
- Create `CalendarPro/Features/MCP/MCPToolHandler.swift`
- Test `CalendarProTests/MCP/MCPQueryHandlerTests.swift`

**Steps:**

1. 写 `list_schedule_sources`、`get_today_schedule`、`search_schedule` 和 `get_schedule_item` 的 schema 测试。
2. 写日期范围、默认 30 天、366 天上限、关键字字段和分页测试。
3. 实现参数校验和 handler 分发。
4. 实现统一的结构化结果和错误码。
5. 运行 `python3 tools/affected_tests.py CalendarPro/Features/MCP/MCPToolCatalog.swift CalendarPro/Features/MCP/MCPToolHandler.swift --run`。

### Task 4 实现权限策略和设置存储

**Files:**

- Create `CalendarPro/Features/MCP/MCPAccessPolicy.swift`
- Modify `CalendarPro/Settings/SettingsStore.swift`
- Modify `CalendarPro/Views/Settings/SettingsRootView.swift`
- Create `CalendarPro/Views/Settings/MCPSettingsView.swift`
- Test `CalendarProTests/MCP/MCPAccessPolicyTests.swift`
- Test `CalendarProUITests/MCPSettingsUITests.swift`

**Steps:**

1. 写策略测试，覆盖总开关、只读、来源白名单、删除关闭和敏感字段关闭。
2. 增加 `MCPPreferences` 的 Codable 持久化和默认值迁移测试。
3. 实现设置页和权限状态显示。
4. 验证设置页不自动请求权限，点击连接按钮才调用 EventService 权限请求。
5. 运行设置相关单测和 UI 测试。

### Task 5 实现主应用 IPC 服务

**Files:**

- Create `CalendarPro/Features/MCP/MCPIPCServer.swift`
- Create `CalendarPro/Features/MCP/MCPController.swift`
- Modify `CalendarPro/App/AppDelegate.swift`
- Test `CalendarProTests/MCP/MCPIPCServerTests.swift`

**Steps:**

1. 写请求 ID、nonce、超时、错误响应和关闭重连测试。
2. 实现仅限当前用户的本机监听和描述文件原子写入。
3. 在 AppDelegate 启动和终止流程中挂载、停止 `MCPController`。
4. 在 `.EKEventStoreChanged` 后使查询缓存失效，不缓存日程详情。
5. 运行主应用构建和 IPC 定向测试。

### Task 6 增加 STDIO Bridge

**Files:**

- Create target `CalendarProMCPBridge`
- Create `CalendarProMCPBridge/main.swift`
- Modify `CalendarPro.xcodeproj/project.pbxproj` or regenerate with `ruby tools/generate_xcodeproj.rb`
- Test `CalendarProTests/MCP/MCPBridgeTransportTests.swift`

**Steps:**

1. 写 STDIO 帧解析、stderr 日志、主应用不可用和转发超时测试。
2. 实现 stdout 只输出 MCP 协议内容，诊断日志写 stderr。
3. 实现描述文件读取、nonce 校验、启动主应用和等待健康状态。
4. 将 Bridge 复制到 `CalendarPro.app/Contents/Helpers/`。
5. 用两个实际目标 Agent 验证 `initialize`、`tools/list`、只读工具和错误恢复。

### Task 7 实现写入保护

**Files:**

- Create `CalendarPro/Features/MCP/MCPWriteGuard.swift`
- Create `CalendarPro/Features/MCP/MCPConfirmationStore.swift`
- Create `CalendarPro/Features/MCP/MCPIdempotencyStore.swift`
- Modify `CalendarPro/Features/MCP/MCPToolHandler.swift`
- Test `CalendarProTests/MCP/MCPWriteGuardTests.swift`
- Test `CalendarProTests/MCP/MCPConcurrencyTests.swift`
- Test `CalendarProTests/MCP/MCPIdempotencyTests.swift`

**Steps:**

1. 写只读拒绝、来源拒绝、版本冲突、重复令牌、过期令牌和重复创建测试。
2. 实现 `expectedVersion` 检查和 `clientRequestId` 记录。
3. 实现创建、更新和完成提醒事项 handler。
4. 实现删除预览和一次性确认令牌。
5. 在真实 EventKit 权限环境下完成一次手动创建、外部修改、冲突和删除验证。

### Task 8 完成打包、文档和发布验收

**Files:**

- Modify `scripts/build/package-app.sh`
- Modify `scripts/build/codesign-and-notarize.sh`
- Modify `docs/release-checklist.md`
- Modify `README.md`
- Create `docs/mcp.md`

**Steps:**

1. 写脚本检查，确认 Bridge 存在、可执行、签名覆盖和路径稳定。
2. 修改打包脚本复制 Bridge 并在签名后验证嵌套可执行文件。
3. 添加客户端配置、权限说明、隐私说明和故障排查文档。
4. 运行 `bash scripts/build/package-app.sh`。
5. 运行 `codesign --verify --deep --strict --verbose=2 dist/CalendarPro.app`。
6. 在干净用户目录安装并验证设置、Bridge、读取和受控写入。

## 9. 验收标准

### 9.1 产品验收

- 用户能在设置中独立开启 MCP、只读或写入模式。
- 用户能选择事件日历和提醒事项列表的白名单。
- Agent 可以查询今天的事件和提醒事项，并获得明确时区。
- Agent 可以按关键字和日期范围查询，并知道查询范围是否被截断。
- Agent 可以通过 ID 查询详情，不依赖标题猜测目标。
- 用户关闭写入后，任何创建、更新、完成和删除调用都失败且不改变数据。
- 删除必须经过预览和二次确认。
- 设置页和文档明确说明日程内容可能会被连接的 AI 服务读取。

### 9.2 数据正确性验收

- 跨午夜事件出现在正确的日期查询中。
- 全天事件不会被错误转换为定时事件。
- 浮动时间、指定时区和夏令时转换与 UI 结果一致。
- 重复提醒事项在当前支持范围内不重复返回。
- 完成的提醒事项默认不出现在今天和搜索结果中。
- 事件和提醒事项来源 ID 不会因同名来源而混淆。

### 9.3 并发和安全验收

- 外部应用修改后，旧版本更新被拒绝并返回 `conflict`。
- 重复的创建请求只生成一个对象。
- 删除确认令牌不能跨对象、跨版本或重复使用。
- MCP 服务只接受当前用户的本机连接。
- 日志和诊断输出不包含认证令牌、备注和参会人邮箱。
- 关闭 Calendar Pro 后，Bridge 得到确定的 `app_not_running` 错误，不会自行访问 EventKit。

### 9.4 性能和稳定性验收

- 本机查询 100 条以内的结果，正常 EventKit 数据规模下 p95 小于 2 秒。
- MCP 调用不会阻塞菜单栏弹层和设置窗口。
- 连续 100 次查询不会导致内存持续增长或 EventKit 对象泄漏。
- `.EKEventStoreChanged` 后下一次查询能得到最新数据。
- Bridge 重启后能重新连接主应用，不需要用户重新配置。

### 9.5 工程和发布验收

- 相关 XCTest 定向通过。
- `xcodebuild build` 通过。
- `xcodebuild test -project CalendarPro.xcodeproj -scheme CalendarPro -destination 'platform=macOS'` 通过，或在 UI 环境受限时记录具体未执行范围。
- `git diff --check` 通过。
- Ad-hoc 和正式签名都能验证嵌套 Bridge。
- Sparkle 更新后的应用仍包含正确版本的 Bridge。
- 至少两个目标 MCP 客户端完成真实配置和端到端验证。

## 10. 监控指标和 Beta 复盘

默认只保留本机脱敏统计，不上传日程内容。建议观察：

- MCP 设置开启率
- 首次成功查询率
- 权限授权完成率
- `permission_required`、`source_not_allowed`、`conflict` 的比例
- 创建重复率
- 用户取消删除的比例
- Bridge 连接失败率
- 查询和写入延迟
- MCP 开启后的持续使用率

Beta 复盘重点是判断用户是否真的需要写入、哪些字段最常用、冲突是否频繁，以及删除确认是否足够清晰。高级重复规则、闹钟和远程 HTTP 访问都应基于这些数据排优先级。
