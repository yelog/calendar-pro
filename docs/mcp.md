# Calendar Pro MCP

Calendar Pro 提供一个随应用分发的 MCP STDIO Bridge，供其他 AI Agent 查询和受控管理系统日历与提醒事项。Bridge 位于以下应用包路径。

```text
/Applications/CalendarPro.app/Contents/Helpers/CalendarProMCPBridge
```

最低支持 macOS 14.0。Bridge 本身不直接访问 EventKit，而是通过本机回环 IPC 连接已经运行的 Calendar Pro 主应用。使用前请启动应用，在「设置 → MCP」打开 MCP，并按需授予日历和提醒事项权限。

## Agent 配置

支持 MCP STDIO 的客户端可将 `command` 指向 Bridge。配置示例如下。

```json
{
  "mcpServers": {
    "calendar-pro": {
      "command": "/Applications/CalendarPro.app/Contents/Helpers/CalendarProMCPBridge"
    }
  }
}
```

开发构建可将路径替换为 Xcode 产物中的 `CalendarProMCPBridge`。不要把 Bridge 直接复制到应用外单独分发，因为它需要与同版本主应用的 IPC 协议配套。

## 工具

只读工具包括 `list_schedule_sources`、`get_today_schedule`、`search_schedule` 和 `get_schedule_item`。受控写入工具包括 `create_event`、`update_event`、`create_reminder`、`update_reminder` 和 `set_reminder_completed`。删除工具 `delete_event` 与 `delete_reminder` 默认关闭，并要求先预览再提交确认令牌。

更新和完成操作要携带读取时返回的 `expectedVersion`。创建操作可以携带 `clientRequestId` 做幂等重试。删除确认令牌只在当前应用进程内有效，过期或使用过一次后即失效。

## 权限和数据边界

- MCP 总开关关闭时，Bridge 返回 `mcp_disabled`。
- 写入模式、日历权限、提醒事项权限和来源白名单分别控制写入范围。
- 删除还需要单独打开“允许删除”开关，并且只能删除白名单来源中的对象。
- 每次调用可写入本地 JSON Lines 审计文件 `~/Library/Application Support/CalendarPro/mcp/audit.jsonl`。日志不保存原始参数、备注或完整链接，文件权限为 0600。
- Bridge 只监听 MCP STDIO。主应用 IPC 仅绑定 `127.0.0.1`，连接请求带一次性 nonce。

## 发布验收

构建后确认 Bridge 已嵌入并具备可执行权限：

```bash
test -x dist/CalendarPro.app/Contents/Helpers/CalendarProMCPBridge
codesign --verify --deep --strict --verbose=2 dist/CalendarPro.app
```

在不授予 EventKit 权限的环境中仍可运行 Bridge 的 `initialize` 和 `tools/list`。正式发布还需要使用 Developer ID Application 对 Sparkle、Bridge 和主 App 按由内到外的顺序签名，然后用 `xcrun notarytool` 提交 DMG，并用 `stapler validate` 验证票据。发布检查清单见 [`docs/release-checklist.md`](./release-checklist.md)。
