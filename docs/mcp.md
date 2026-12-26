# Calendar Pro MCP

在 macOS 14 或更新版本上，你可以让支持本地 MCP（STDIO）的 AI 客户端查询日历和提醒事项。建议先用默认的只读模式验证连接。

## 1. 启用本机服务

将 Calendar Pro 放入「应用程序」并启动，打开「设置 → MCP 服务」，开启「启用本机 MCP」。在页面顶部核对服务状态和写入模式。看到「本机服务已启动」后，使用期间请保持 Calendar Pro 运行。客户端通过应用自带的 `CalendarProMCPBridge` 连接，无需填写端口或 HTTP 地址。

## 2. 选择访问范围

在「选择访问范围」中按需点击「连接日历」或「连接提醒事项」，在 macOS 弹窗中允许完全访问。只用一种数据时，连接对应的一项即可。MCP 的访问范围与月历的日程视图分别设置。

日历和提醒清单各有两种选择。默认的「全部」包括以后新增的来源。切换到「指定来源」时，应用先选中当前所有来源，再由你逐项取消。每类至少保留一个已选来源，如需更换最后一项，请先勾选其他来源。

## 3. 核对写入与审计

系统授权和 AI 的写入权限分开控制。首次连接建议在「写入与审计」中保留「只读」。需要创建或修改内容时，再选择「允许受控写入」，并确认目标来源可写。删除权限需单独开启并确认，每次删除还要预览并确认。切回「只读」会关闭删除权限，再次开启受控写入时需单独授权删除。

可在同一区域选择是否保留本机审计日志。只连接你信任的客户端，客户端可能把工具返回的内容发送给模型服务商。

## 4. 配置 AI 客户端

在「配置 AI 客户端」中找到 Codex、Claude Desktop 或 Cursor，核对名称下方的**用户级配置文件**位置，再点「添加配置」。Calendar Pro 会向该文件加入 `calendar-pro`。要移除它，点对应行的「移除…」，核对客户端名称后点「移除配置」。最近一次更改可在当前页面内撤销（10 秒内有效，文件被其他程序改动后不可撤销）。

- **已配置**表示文件中的 `command` 指向当前应用的 Bridge，未在该文件中明确停用。它不表示客户端已加载、已联网或已取得权限。客户端内部的其他开关、项目级配置和策略不在检测范围内。
- **配置已停用**表示条目仍在文件中。点「开启」恢复使用，或选该行的「… → 移除配置」并确认移除。
- **路径失效 / 其他版本**：点击「修复…」或「切换…」，核对原路径与新路径后确认。只更新启动路径，不会把已禁用的服务自动开启。不要把日常使用的配置指向临时 Debug 构建。
- **配置冲突 / 配置错误 / 访问受限**：使用「查看文件」检查同名服务、文件格式和权限。应用不会覆盖其他服务、跟随配置文件符号链接写入或强行重写不支持的格式。
- 如果客户端使用了自定义目录，可在「… → 选择配置目录…」中选择该客户端实际使用的目录。选择目录不会迁移文件，也不会改变客户端本身的设置。Codex 优先使用手选目录、其次是 Calendar Pro 进程可见的 `CODEX_HOME`，否则使用 `~/.codex`。从访达启动的应用不一定能看到终端里的环境变量。

进入设置页、切回应用或配置文件发生变化时会重新检测，也可点击「重新检测」。更改后请重新加载配置或重启对应客户端。关闭第 1 步的本机服务可停止所有客户端对主应用的访问，不会移除任何客户端配置。仅移除某一项不会立即终止已加载的客户端进程。

### Codex 旧版 Python 代理

新版 Bridge 已兼容 Codex 初始化时发来的 `codex/auth-change` 对象，不再需要为此额外启动 Python。检测本身不会修改配置或运行脚本。

- **已配置（自定义）**：识别到了旧版 `calendar-pro-mcp.py` 代理。可以保留现状，也可以点击「迁移…」，核对目标路径后选择「确认迁移」。应用只替换 `calendar-pro` 的 `command`，移除它的启动参数 `args`，保留停用状态、超时、环境变量、其他服务和原脚本。迁移后可在当前页面撤销，或重新加载 Codex 使配置生效。
- **自定义启动**：检测到了脚本启动器，但无法确认它属于 Calendar Pro。先从「…」打开配置文件核对。仅在确定要替换这个启动器时使用「接管…」；否则保持不变。其他同名程序或远程服务仍显示「配置冲突」。

日常使用请安装包含此修复的新版 Calendar Pro，再从「应用程序」打开并迁移。用 Xcode 启动时，迁移目标是当前构建的 Bridge，清理 `DerivedData` 后路径可能失效。

### 手动配置

如需自行合并配置，点击「手动配置与其他客户端…」，选择格式并点击「复制配置」。应用会使用当前安装路径。下面的示例假设应用安装在 `/Applications/CalendarPro.app`。保留其他服务的配置，如果已有 `calendar-pro`，请先确认归属，再更新 `command`。

### Codex

在访达中按 `⇧⌘G`，输入 `~/.codex`，用文本编辑器打开 `config.toml`，将下面的内容添加到文件末尾。若设置过 `CODEX_HOME`，请编辑该目录中的 `config.toml`。

```toml
[mcp_servers.calendar-pro]
command = "/Applications/CalendarPro.app/Contents/Helpers/CalendarProMCPBridge"
```

已安装 Codex CLI 的用户也可在终端运行以下命令，任选一种配置方式即可。

```bash
codex mcp add calendar-pro -- '/Applications/CalendarPro.app/Contents/Helpers/CalendarProMCPBridge'
```

### Claude Desktop 和 Cursor

- **Claude Desktop** 打开「设置 → 开发者 → 编辑配置」，对应文件为 `~/Library/Application Support/Claude/claude_desktop_config.json`。
- **Cursor** 打开或创建用户配置文件 `~/.cursor/mcp.json`。

空文件可以粘贴完整 JSON。已有 `mcpServers` 时，只将 `calendar-pro` 这一项合并到其中，注意与其他条目之间用逗号分隔。

```json
{
  "mcpServers": {
    "calendar-pro": {
      "command": "/Applications/CalendarPro.app/Contents/Helpers/CalendarProMCPBridge"
    }
  }
}
```

### 其他 STDIO 客户端

新建一个本地 MCP 服务，名称填 `calendar-pro`，传输方式选 `STDIO`。在 Calendar Pro 中选择「其他 (STDIO)」，点击「复制路径」，粘贴到命令（Command）字段，参数（Arguments）留空。

## 验证连接

保存配置，完全退出并重启 AI 客户端。在新对话中输入下面这句话。

> 请用 calendar-pro 调用 list_schedule_sources，列出我可以访问的日历和提醒事项列表。

收到来源或权限状态说明客户端已连通。这个查询不会创建、修改或删除数据。若列表为空，检查第 2 步的授权与来源选择。若已经返回来源，可以继续问「我今天有哪些安排？」

| 遇到的问题 | 处理方式 |
| --- | --- |
| 找不到 `calendar-pro` | 检查配置文件位置和格式，确认客户端已启用该服务，再重启客户端。 |
| 找不到命令或无法启动 Bridge | 应用可能已移动。打开安装好的 Calendar Pro，重新检测并确认修复路径；其他 STDIO 客户端需手动更新 `command`。 |
| `app_not_running` 或 `mcp_disabled` | 确认 Calendar Pro 正在运行，本机 MCP 已启动。 |
| `permission_required` 或连接按钮变为「打开系统设置」 | 在「系统设置 → 隐私与安全性 → 日历 / 提醒事项」中为 Calendar Pro 允许完全访问，然后返回应用。 |
| 能查询但不能修改 | 确需修改时，在「写入与审计」中允许受控写入，并确认目标来源可写。 |

## 工具

只读工具包括 `list_schedule_sources`、`get_today_schedule`、`search_schedule` 和 `get_schedule_item`。受控写入工具包括 `create_event`、`update_event`、`create_reminder`、`update_reminder` 和 `set_reminder_completed`。删除工具 `delete_event` 与 `delete_reminder` 默认关闭，并要求先预览再提交确认令牌。

更新和完成操作要携带读取时返回的 `expectedVersion`。创建操作可以携带 `clientRequestId` 做幂等重试。删除确认令牌只在当前应用进程内有效，过期或使用过一次后即失效。

## 权限和数据边界

- 关闭 MCP 会停止本机服务。Bridge 无法连接主应用时会返回 `app_not_running`，已关闭的访问策略会返回 `mcp_disabled`。
- 写入模式、日历权限、提醒事项权限和来源白名单分别控制写入范围。
- 删除还需要单独打开“允许删除”开关，并且只能删除白名单来源中的对象。
- 每次调用可写入本地 JSON Lines 审计文件 `~/Library/Application Support/CalendarPro/mcp/audit.jsonl`。日志不保存原始参数、备注或完整链接，文件权限为 0600。
- Bridge 通过 STDIO 与客户端通信。主应用 IPC 仅绑定 `127.0.0.1`，连接请求携带本次服务启动时生成的 nonce。请保留与主应用配套的 Bridge。

## 发布验收

构建后确认 Bridge 已嵌入并具备可执行权限：

```bash
test -x dist/CalendarPro.app/Contents/Helpers/CalendarProMCPBridge
codesign --verify --deep --strict --verbose=2 dist/CalendarPro.app
```

在不授予 EventKit 权限的环境中仍可运行 Bridge 的 `initialize` 和 `tools/list`。正式发布还需要使用 Developer ID Application 对 Sparkle、Bridge 和主 App 按由内到外的顺序签名，然后用 `xcrun notarytool` 提交 DMG，并用 `stapler validate` 验证票据。发布检查清单见 [`docs/release-checklist.md`](./release-checklist.md)。
