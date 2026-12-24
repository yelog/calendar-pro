# Calendar Pro Release Checklist

- 验证菜单栏在默认模式下按分钟刷新，启用秒后按秒刷新。
- 验证点击菜单栏后可以展开和收起当前月日历面板。
- 校对中国大陆当年法定节假日和调休日期，至少覆盖春节、劳动节、国庆节。
- 每年第四季度核对下一年度是否已进入 `feed/holidays/manifest.json`，并运行 `python3 tools/sync_holidays.py --dry-run`。
- 确认仓库允许 GitHub Actions 创建 Pull Request，且 `sync-holidays` 工作流已成功创建或更新数据 PR；PR 合并后检查线上 `manifest.json` 包含目标年份。
- 验证线上 `manifest.json` 使用带时间的版本号，并确认 `mainland-cn-2027.json` 为 29 个放假日和 5 个调休上班日。
- 在 2027 年 2 月日历中确认 2 月 6 日显示春节、2 月 14 日显示调休上班。
- 校对香港当年公众假期数据，并确认缓存优先级高于内置数据。
- 在中文和英文系统语言下检查菜单栏星期、日期顺序和月历标题显示。
- 在时区切换后检查菜单栏文案和“今天”高亮是否同步刷新。
- 断网状态下执行一次远程节假日刷新，确认会回退到缓存或内置数据。
- 在设置页检查后台刷新成功、使用缓存和失败三种状态都有准确文案，不会把未联网说成“远程数据未更新”。
- 检查缺失年份会显示“尚未同步”提示，而不是“尚未发布”，且农历与周末仍正常显示。
- 检查设置页中的地区勾选和节假日集合勾选在重启后仍然生效。
- 推送标签后，如果 GitHub 报告未分配托管构建机且 `build` 没有执行任何步骤，`retry-release-runner` 最多自动重试两次。
- 如果重试后仍未分配构建机，确认该版本尚未发布且没有正在运行的发布任务，再从 `main` 手动运行 `release-app`，在 `tag` 中填写原标签。
- 发布后验证 `https://raw.githubusercontent.com/yelog/calendar-pro/main/docs/appcast.xml` 与 `https://raw.githubusercontent.com/yelog/calendar-pro/main/docs/appcast-beta.xml` 可访问，且包含当前版本条目。
- 如果历史版本使用过其他 Sparkle feed 地址，发布后确认旧地址不会返回 `404`；否则需要明确安排一次手动下载安装迁移。

## MCP Bridge 发布验收

- 以 macOS 14.0 为最低部署目标构建 `CalendarPro` 和 `CalendarProMCPBridge`。
- 检查 `dist/CalendarPro.app/Contents/Helpers/CalendarProMCPBridge` 存在且可执行。
- 运行 `CalendarProMCPBridge` 的 MCP `initialize` 和 `tools/list`，确认返回 11 个工具，且不依赖 EventKit 权限才能完成握手。
- 使用 `codesign --verify --deep --strict --verbose=2 dist/CalendarPro.app` 检查主 App、Sparkle.framework 和 Bridge 的嵌套签名。
- 使用 `codesign -dv --verbose=4 dist/CalendarPro.app/Contents/Helpers/CalendarProMCPBridge` 确认 Bridge 使用 Developer ID Application 和 hardened runtime。
- 在系统设置中分别授予日历和提醒事项权限，验证来源白名单、写入模式和“允许删除”开关。
- 验证删除工具先返回预览与确认令牌，过期令牌、重复令牌和版本冲突均不会执行删除。
- 检查 `~/Library/Application Support/CalendarPro/mcp/audit.jsonl` 权限为 0600，确认日志不含原始备注、链接或参数。
- 正式发布前使用 `CODESIGN_ENABLED=1`、`APPLE_TEAM_ID`、`APPLE_ID` 和 `APPLE_APP_PASSWORD` 执行签名、公证和 `stapler validate`。没有这些凭据时只执行本地 ad-hoc 验收，不把未公证构建标记为正式发布。
