# Calendar Pro MCP 实现记录

日期：2026-12-21

## M0 技术验证

- 固定 `modelcontextprotocol/swift-sdk` 到 `0.12.1`，该版本的 Package.swift 最低 macOS 版本为 13.0，因此主应用和 Bridge 均保持 macOS 14.0。
- 新增 `CalendarProMCPBridge` command-line target，使用 MCP STDIO transport。
- 主应用继续独占 EventKit。Bridge 通过 `Network.framework` 连接主应用的 127.0.0.1 TCP IPC 服务。
- IPC 描述文件位于 `~/Library/Application Support/CalendarPro/mcp/endpoint.json`，目录权限为 0700，文件权限为 0600，连接请求带 nonce。
- Bridge smoke test 已完成 `initialize`、`tools/list` 和主应用不可用时的 `app_not_running` 错误返回。

## M1 只读 Alpha

已实现四个只读工具：

- `list_schedule_sources`
- `get_today_schedule`
- `search_schedule`
- `get_schedule_item`

主应用增加了 Codable DTO、EventKit 查询适配器、结构化错误、MCP 开关、EventKit 权限状态和事件日历/提醒事项列表白名单。日期转换复用现有 `CalendarItemDateResolver`，查询结果包含时区、来源、搜索范围、版本和截断状态。

## M2 受控写入 Beta

已加入以下受控写入工具：

- `create_event`
- `update_event`
- `create_reminder`
- `update_reminder`
- `set_reminder_completed`

写入必须同时满足 MCP 已启用、写入模式为 `read_write`、EventKit 已授权、来源在白名单内且来源允许修改。更新和完成操作要求携带读取时返回的 `expectedVersion`，版本不一致时返回 `conflict`，不会覆盖外部修改。创建操作支持 `clientRequestId`，主应用内保留 24 小时，相同操作和参数会重放第一次结果，复用同一键但参数不同会返回 `idempotency_conflict`。

事件创建和更新现在会保留地点与链接字段。提醒事项完成操作只改变完成状态，标题、备注和截止时间沿用 EventKit 当前值。

## M3 受控删除

已加入以下能力：

- `delete_event` 和 `delete_reminder` 采用预览和执行两阶段流程。首次调用只做权限、来源和版本检查，返回删除摘要与确认令牌，第二次携带令牌才调用 EventKit 删除。
- 删除令牌有效期为 5 分钟，只能使用一次，并绑定工具名、日程类型、对象 ID 和 `expectedVersion`。过期、重复使用、错误对象或版本都不会执行删除。
- 设置中新增独立的“允许删除”开关，默认关闭。删除仍需开启受控写入和来源白名单。
- MCP 调用写入 JSON Lines 审计文件 `~/Library/Application Support/CalendarPro/mcp/audit.jsonl`。日志只保存时间、工具、结果、日程类型、对象 ID 和来源 ID，不保存备注、完整链接或原始参数。目录权限为 0700，日志文件权限为 0600，可在设置中关闭记录。
- 重复事件删除固定使用 EventKit 的 `.thisEvent` 范围，并在预览和结果中返回 `recurrenceScope: this_event`。

## M3 发布集成

- `CalendarPro` target 依赖 `CalendarProMCPBridge` target，并在构建阶段将 Bridge 复制到 `CalendarPro.app/Contents/Helpers/CalendarProMCPBridge`。
- `scripts/build/package-app.sh` 在归档和复制后检查 Bridge 存在且可执行，对本地构建和正式构建都执行 `codesign --verify --deep --strict`。
- `scripts/build/codesign-and-notarize.sh` 按由内到外的顺序签名 Sparkle、Bridge 和主 App。Bridge 使用 hardened runtime，主 App 使用现有 entitlements，最终执行嵌套签名校验。
- 新增 `tools/tests/test_release_scripts.py`，覆盖 shell 语法、工程依赖、Bridge 嵌入路径、签名命令和发布文档的静态验收。
- 发布说明和检查项分别记录在 [`docs/mcp.md`](../mcp.md) 和 [`docs/release-checklist.md`](../release-checklist.md)。

## 验证结果

- `xcodebuild build -project CalendarPro.xcodeproj -scheme CalendarPro -destination 'platform=macOS'` 通过。
- `CalendarProMCPBridge` 在 `MACOSX_DEPLOYMENT_TARGET = 14.0` 下构建通过。
- MCP 及相关设置定向 XCTest 86 项通过，覆盖 DTO、工具 schema、权限策略、查询 handler、受控写入分发、删除预览、确认令牌绑定和过期、审计日志持久化、只读和来源权限、版本冲突、幂等键以及设置迁移。
- `xcodebuild build-for-testing` 通过，包含 `MCPSettingsUITests` 的编译验证。
- MCP 设置 UI 的实际 UI runner 在当前环境中未建立连接就被系统终止，因此没有把该 UI 用例记为通过。
- Bridge 的发布脚本静态验收通过，包含 `bash -n`、工程嵌入配置和嵌套签名命令检查。
- 本地 `VERSION=0.0.0-m3-test bash scripts/build/package-app.sh` 通过，生成通用 DMG。归档中的 Bridge 和 `dist/CalendarPro.app` 中的 Bridge 均通过可执行检查，App 通过 ad-hoc `codesign --verify --deep --strict`。
- 挂载生成的 DMG 后再次确认其中的 App 包含 Bridge，并通过嵌套签名校验。
- 从 `dist/CalendarPro.app/Contents/Helpers/CalendarProMCPBridge` 运行 MCP smoke test，`initialize` 成功，`tools/list` 返回 11 个工具，包含删除工具。

## 设置页配置引导补充

- 设置页依次呈现启用本机 MCP、选择访问范围、配置 AI 客户端。标题旁的「配置教程」打开 `docs/mcp.md`。服务状态只表示本机服务是否已启动，内部 IPC 端口不参与客户端配置。
- 复用 `CalendarAccessRow` 处理授权与系统设置跳转。授权后就地选择来源。空数组代表允许全部，因此自定义范围时禁用最后一个已选来源的取消操作。写入、删除和审计选项保留在独立区域。
- 2026-12-25：第 3 步改为[客户端配置管理](2026-12-25-mcp-client-management-design.md)，按用户配置文件显示状态，支持开关、路径修复和短时撤销。已配置不代表已连接。
- 手动配置仍根据当前应用包生成 Codex TOML、Claude Desktop 和 Cursor JSON 或 STDIO 命令路径。只有内置 Bridge 可执行时才提供复制。复制成功仅短暂提示，用户在客户端通过 `list_schedule_sources` 验证连接。
- 手动回归时检查中英文、最小窗口尺寸、已拒绝权限后从系统设置返回、单独授权一种来源、自定义范围和受控写入下的删除开关。客户端验证按[配置教程](../mcp.md)操作，检查移动应用后的新路径。
- 真实 Developer ID 签名、公证和 Apple 票据 stapling 需要发布机上的证书与凭据，本地验收不代替这些步骤。

## 已知边界

- 确认令牌当前只保存在应用进程内存中，应用重启后需要重新发起删除预览。审计日志已持久化到本地文件。
- 真实 EventKit 日程数据的端到端读取需要用户在系统设置中授予日历和提醒事项权限，并避免与现有 Calendar Pro 实例冲突。
