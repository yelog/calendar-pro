# Calendar Pro 自定义 AI 配置 · 实施计划

2026 年 12 月 19 日 · 对应[交互设计](./2026-12-19-smart-entry-custom-ai-design.md)

## 目标与验收

修复自定义 AI 中密钥无法输入的问题，并把配置升级为支持 OpenAI 兼容与 Anthropic 两种接口格式的显式保存流程。完成后，用户应能用截图中的 `http://127.0.0.1:3425/v1` 和 `group/smart-split` 输入密钥、加载模型或直接测试；更改地址不丢失草稿；列表接口不可用时仍可手填模型并测试；保存前不覆盖当前生效配置。

成功标准：

- 地址无效或正在编辑时，密钥框仍可输入、粘贴、显示与隐藏。
- 两个协议的请求地址、鉴权头、请求体和响应提取分别正确，且不会互用鉴权头。
- 远端 HTTP、凭据、查询参数、不一致协议路径均被拒绝；仅回环 HTTP 可保存和测试。
- 新密钥按协议和完整前缀隔离；旧版 HTTPS 配置与旧钥匙串条目可迁移；升级不自动把旧密钥用于其他服务。
- 模型加载可取消、可分页、无重复，失败和空列表可手填继续；过期结果不污染新配置。
- 测试连接使用未保存草稿且不落盘；保存配置后内容、模型与密钥一次性生效。
- 所有新增与变更文案有中英文资源；相关单测、构建及隔离 UI 回归通过。

## 架构与改动

### `SmartEntrySettingsStore.swift`

- `SmartEntryAPIStyle`：接口格式、标题、生成路径、鉴权与模型列表格式。
- `SmartEntryEndpointError`：可定位的地址错误，不把远端明文 HTTP、协议冲突等问题都归为「无效链接」。
- `SmartEntryCustomEndpoint`：保存规范化前缀、协议、origin、请求 URL 与凭据范围。解析规则覆盖根路径默认 `/v1`、完整接口提取、末尾斜杠、回环判定和端口范围。
- `SmartEntryCustomAIDraft`：表单草稿、解析状态、待输入密钥的绑定范围、未保存判断。
- `SmartEntrySettingsStore`：
  - 持久化接口格式、规范前缀和模型；保持 `provider` 既有行为。
  - 新增带草稿的凭据解析、配置校验、保存、移除与显式复制旧密钥接口。
  - 启动时迁移旧版完整地址和旧 origin 钥匙串条目；迁移失败不删除旧条目。
- `SmartEntryCustomAISettingsModel`：管理草稿、异步模型列表与连接测试、请求代号、取消、内联提示与保存状态。把异步状态从 SwiftUI 视图移出，便于在无真实网络和钥匙串的条件下验证竞态。

### `SmartEntryAI.swift`

- 抽取通用请求头、取消与超时、响应大小上限及状态码映射。
- OpenAI 兼容继续使用现有 Chat Completions 合同，但按规范化前缀拼接路径；空密钥省略 Authorization。
- Anthropic 使用 Messages 合同、`x-api-key`、固定 `anthropic-version: 2023-06-01` 与 `max_tokens: 1600`，系统提示留在顶层 `system`。
- 新增模型列表客户端：OpenAI 兼容读取 `data[].id`；Anthropic 用 `after_id` / `has_more` / `last_id` 分页、去重并限制页数。
- 分析服务增加使用草稿配置的模型列表和测试入口；实际识别仍只读取已保存配置。
- 保留文本-only、无重定向、上限 512 KB、超时分类与隐私约束。

### 设置与周边界面

- `SmartEntrySettingsView.swift` 重写自定义配置区：
  - 分段识别方式不变；接口格式下拉、API 前缀、密钥、模型按顺序排列。
  - 密钥输入始终启用，使用眼睛按钮显示/隐藏；移除使用原生确认。
  - 有效地址显示 HTTPS/本机 HTTP 状态与可折叠的实际请求地址；错误就地说明。
  - 模型可编辑，加载/取消/刷新按钮独立；列表可筛选、勾选，支持方向键、回车、Esc。
  - 测试和保存显示进度、禁用原因与内联结果；未保存草稿不会覆盖已保存配置。
- `SmartEntryModels.swift`：更新密钥缺失等错误文案，不改变识别草稿模型。
- `SmartEntryPanelView.swift` / 设置侧栏脚注：把「必须 HTTPS Chat Completions」和「所有设置立即生效」的旧表述同步为新配置语义。
- `Localizable.xcstrings`：为新增和修改的提示补齐英文、简体中文；保持其他任务已写入的翻译不动。
- `tools/generate_xcodeproj.rb` 与应用工程：只为本地网络设置 `NSAllowsLocalNetworking`，不放开任意 HTTP；不新增第三方依赖。

## 实施阶段

1. **配置与规范**：实现接口格式、前缀解析、地址错误、凭据范围、草稿与旧配置迁移。
2. **协议适配**：实现双协议生成请求、响应提取、模型列表及分页，保持客户端可注入测试替身。
3. **设置模型**：实现加载/取消/过期响应隔离、测试未保存配置、保存/移除/显式复用密钥。
4. **原生界面**：完成字段、请求路径预览、密钥显示与状态、可编辑模型列表、动作和错误反馈。
5. **工程配置与文案**：加入本地网络 ATS 声明，更新界面说明及中英资源。
6. **测试与验证**：用假网络与内存钥匙串覆盖规范、协议、存储、迁移、竞态及 UI 回归；记录真实执行结果和未覆盖的真机验证。

## 测试设计

| 范围 | 自动验证 |
| --- | --- |
| 前缀规范 | 根路径、尾斜杠、完整接口、网关路径、IPv4/IPv6/localhost、默认与非默认端口、远端 HTTP、凭据/查询、协议冲突、`/responses` |
| 配置与安全 | 草稿测试不落盘、显式保存、远端缺密钥、本机免密、明文不入 UserDefaults、协议/路径隔离、待输入密钥不匹配时无法发请求、显式确认与旧密钥复制 |
| 迁移 | 旧完整地址规范化、旧 origin 钥匙串迁移、迁移写失败保留旧条目、新条目不被旧值覆盖 |
| 生成协议 | OpenAI 与 Anthropic 的 URL、方法、头、请求体、系统提示位置、文本提取、空密钥无鉴权头、虚构测试样例 |
| 模型列表 | 两协议解析、去重、空列表、Anthropic 多页游标、重复/缺失游标、404/405 分类、格式错误、大小上限 |
| 设置状态 | 加载中可修改模型不覆盖、取消、切换地址/协议/密钥忽略旧响应、空列表/404 后手填测试、测试草稿不保存、保存清空明文、移除密钥 |
| UI 回归 | 自定义 AI 中填写本机 HTTP 前缀后密钥框可聚焦输入；既有设置跳转和返回流程不发送请求 |

测试全部使用内存钥匙串与注入传输；不调用真实模型、不读取用户真实密钥、不写入真实日历。涉及真实服务的协议兼容性和计费只记录为后续人工验证项。

## 回滚与兼容

- 修改集中在智能新建设置、配置存储和 AI 客户端；日程生成、冲突检查、写入、撤销不变。
- 新 UserDefaults 键读取不到时按旧 OpenAI 兼容格式解释。迁移先写新钥匙串条目，再移除旧条目；如果迁移失败，旧条目留在原处，界面不把其当作新范围密钥。
- 回退到旧版会读取规范后的前缀；旧版会把 `/v1` 当完整地址发送，因此回退后需改回旧的完整接口地址。该限制记录在实施结果中。

## 实施结果

### 交付内容

- `SmartEntrySettingsStore.swift`：支持 OpenAI 兼容与 Anthropic 两种接口格式、API 前缀规范化、回环 HTTP 判定、按「格式 + 规范前缀」隔离凭据、旧配置与旧钥匙串迁移、显式保存/移除/复用密钥，以及可取消和防过期响应的模型加载状态机。
- `SmartEntryAI.swift`：实现两套生成协议、鉴权头差异、响应文本提取、OpenAI `/models` 与 Anthropic 游标分页模型列表，保留 512 KB 响应上限、超时、无重定向和文本-only 隐私边界。
- `SmartEntrySettingsView.swift`：实现「接口格式 → API 前缀 → API 密钥 → 模型」表单；密钥框始终可编辑并支持本次显示/隐藏；有效地址显示网络状态和可折叠请求路径；模型支持手填、加载/刷新/取消、筛选、点击与键盘选择；测试和保存使用当前草稿并显示内联结果。
- `SmartEntryPanelView.swift`、`SmartEntryPanelModel.swift`、`SettingsRootView.swift`：同步「保存配置后生效」、本机 HTTP 未加密提示和配置完整性判断，修正旧的「所有设置立即生效 / 必须 HTTPS」表述。
- `CalendarPro/Info.plist` 与 `tools/generate_xcodeproj.rb`：只为应用声明 `NSAppTransportSecurity.NSAllowsLocalNetworking = true`，没有全局关闭 ATS。生成的 Info.plist 已确认同时保留 `LSUIElement` 与系统权限说明。
- `CalendarPro/Resources/Localizable.xcstrings`：本次补充 74 个新增文案的双语条目；扫描智能新建相关 16 个源文件中的 253 个文案键，均有英文与简体中文资源。
- 测试：新增 `SmartEntrySettingsTests.swift`，重写并扩展 `SmartEntryServiceTests.swift`，扩展智能新建设置页 UI 回归；全程使用注入传输与内存钥匙串，不访问真实模型或用户密钥。

### 验证记录

- `xcodebuild build -project CalendarPro.xcodeproj -scheme CalendarPro -destination 'platform=macOS'`：构建通过。
- 定向测试共 56 项，全部通过，跳过 0 项：

```bash
python3 tools/affected_tests.py \
  --only CalendarProTests/SmartEntryTests \
  --only CalendarProTests/SmartEntryServiceTests \
  --only CalendarProTests/SmartEntrySettingsTests \
  --only CalendarProTests/SmartEntryPanelTests \
  --only CalendarProUITests/CalendarPopoverUITests/testSmartEntryReviewsPastedMessageWithoutSaving \
  --only CalendarProUITests/CalendarPopoverUITests/testSmartEntryOpensProviderSettingsAndReturnsWithoutSending \
  --run
```

- 其中 54 项单测覆盖前缀、错误分类、双协议请求、模型列表分页、草稿与保存边界、密钥隔离与迁移、异步取消/过期响应、模型筛选与手填保留，以及原有智能新建行为；2 项 UI 测试覆盖粘贴核对流程不自动发送请求，以及输入 `http://127.0.0.1:3425/v1` 后密钥框可输入、可显示、可重新隐藏并启用「加载模型」。
- `plutil -lint CalendarPro/Info.plist`、生成产物的 `NSAppTransportSecurity` 检查、`xcrun xcstringstool compile --dry-run` 与 `git diff --check` 均通过。
- 隔离 UI 测试截图复核了表单状态层级、标签对齐、请求路径展示和本地 HTTP 未加密提示。

### 仍需人工验收

- 用真实的 OpenAI 兼容服务、Anthropic 服务及用户本机 `http://127.0.0.1:3425/v1` 各完成一次模型列表与连接测试，确认具体服务商字段兼容性和计费行为。
- 使用临时测试密钥在真实 macOS 钥匙串中验证首次保存、重启读取、旧版本迁移和移除；自动测试只使用内存替身，避免读写用户凭据。
- 用真实本机 HTTP 服务发一次请求确认 ATS 放行，并补做浅色外观、窄窗口与 VoiceOver 的人工检查。本次已验证产物 Info.plist 仅包含本地网络例外，未在自动测试中发起真实网络请求。
