# MCP 客户端配置管理 Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** 从用户级配置文件识别 Codex、Claude Desktop、Cursor 的 calendar-pro 条目，并支持安全增删、修复和撤销。

**Architecture:** 以磁盘内容为准，SwiftUI 只展示当前检查结果。独立 actor 串行管理配置文件，格式编辑器只生成候选内容，校验通过才原子落盘。Bridge 在 STDIO 收包时兼容 Codex 的初始化能力，全局服务、权限及工具处理逻辑不变。

**Tech Stack:** Swift 6、macOS 14、SwiftUI、Foundation、swift-toml、XCTest。

---

### Task 1: 配置编辑与文件安全

- 在 `CalendarProTests/MCP/MCPClientConfigStoreTests.swift` 用临时主目录及模拟 Bridge 建立读写、旧路径、同名冲突、外部编辑、撤销和只读文件用例。先用 `python3 tools/affected_tests.py CalendarProTests/MCP/MCPClientConfigStoreTests.swift` 核对候选。
- 将 `MCPClientConfiguration` 从 `CalendarPro/Views/Settings/MCPSettingsView.swift` 移到 `CalendarPro/Features/MCP/MCPClientConfiguration.swift`。以 `MCPClientConfigStore.inspect` 返回的快照作为 `apply` 的前置条件，写入时重读，不能对变化后的数据执行旧操作。
- 实现 `CalendarPro/Features/MCP/MCPJSONConfigEditor.swift` 与 `CalendarPro/Features/MCP/MCPCodexConfigEditor.swift`。精确修改目标成员，拒绝重复键、无效内容、同名第三方服务和无法安全定位的写入。使用 `CalendarPro/Features/MCP/MCPClientConfigStore.swift` 管理文件、权限、并发检查和限时撤销。
- 在临时目录运行 `tools/generate_xcodeproj.rb`，对 `CalendarPro.xcodeproj/project.pbxproj` 增量注册源文件、测试和仅供主应用使用的 TOML 解析依赖。保留原有 Bridge 目标、签名、嵌入阶段和共享 Scheme。
- 执行 `python3 tools/affected_tests.py --only CalendarProTests/MCPClientConfigStoreTests --only CalendarProTests/MCPModelsTests --run`，预期读写及手动片段兼容测试全部通过。

### Task 2: 设置界面

- 改写 `CalendarProUITests/MCPSettingsUITests.swift`，注入临时目录，验证单个客户端开关不会改变全局开关，验证手动复制及外部变更重新检测。
- 用 `CalendarPro/Views/Settings/MCPClientSetupView.swift` 替换原第 3 步，保留手动配置。行内展示路径、状态、对应操作；修复或删除自定义条目时明确确认；用 `CalendarPro/Resources/Localizable.xcstrings` 提供中英文。
- 更新 `docs/mcp.md`，按 `python3 tools/affected_tests.py CalendarProUITests/MCPSettingsUITests.swift` 给出的 UI 方法单独运行。用 `python3 -B -m unittest tools.tests.test_release_scripts` 核对现有 Bridge 嵌入与文档检查。手工检查最小窗口、中英文、客户端重启及权限边界。仅在隔离的客户端配置目录内验证修改。

### Task 3: Codex 握手兼容与旧代理迁移

- 在 `CalendarProTests/MCP/MCPModelsTests.swift` 通过 `Process` 和管道对嵌入的 Bridge 发送 `initialize`、`notifications/initialized`、`tools/list`。先对比普通请求与携带 `experimental["codex/auth-change"] = {}` 的请求，确认后者在 SDK 0.12.1 返回 -32603。
- 在 `CalendarProMCPBridge/BridgeMain.swift` 的 STDIO 收包边界兼容上述对象，不改请求 ID、工具调用、其他有效能力和 Swift SDK 的 macOS 14 部署要求。
- 在 `MCPCodexConfigEditor.swift`、`MCPClientConfigStore.swift`、`MCPClientConfiguration.swift` 识别旧启动方式，显式确认后只替换 command 并移除代理 args。保留 enabled、嵌套表与其他服务，撤销恢复原始文件；不执行、修改或删除 Python 脚本。
- 在 `MCPClientSetupView.swift` 和 `Localizable.xcstrings` 添加旧代理与未知启动器的区分、确认和撤销交互。通过 `MCPClientConfigStoreTests`、`MCPModelsTests` 以及 `MCPSettingsUITests` 中对应方法验证。所有写入只用测试临时目录。

### 实施与验证记录

- 已完成[设计中的配置管理](2026-12-25-mcp-client-management-design.md)。主应用使用 swift-toml 2.3.1，原手动配置 SwiftUI 视图保留在 `MCPSettingsView.swift`。仅管理用户级配置，不判断客户端是否在线。
- 原工程生成脚本不会创建 MCP Bridge，在临时目录生成后增量加入文件引用和依赖。保留既有工程目标、嵌入脚本和其他工作区修改。
- 2026-12-25 初版在独立 Derived Data 和测试应用标识下执行 19 项单元测试及 2 项设置页 UI 测试，21 项通过，无失败或跳过。UI 测试覆盖主动增删、撤销、重新检测、外部原子替换后自动检测、路径修复、取消自定义条目移除和手动配置。
- 2026-12-25 Codex 兼容：实际启动嵌入的 Bridge，修复前复现对象型能力导致的 `-32603`，修复后标准、仅对象、对象与其他能力混合三种请求均可完成握手并取得完整工具列表。代理识别仅使用固定位置和静态特征，确认时重新校验配置与已识别脚本的内容摘要。
- 最终按范围分批通过 18 项配置存储测试、8 项模型与 Bridge 测试、3 项设置页 UI 测试，无跳过。新增 UI 用例覆盖旧代理识别、取消、确认、撤销，以及脚本被替换后的接管提示。5 项发布脚本检查通过，68 个 MCP 文案键的中英文和占位符校验通过。未在日常配置执行迁移，未做真实外部客户端连接和不同窗口尺寸的手工验收。
