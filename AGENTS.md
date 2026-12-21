# Repository Guidelines

## Project Structure & Module Organization
`CalendarPro/` 是主应用源码，按职责拆分为 `App/`、`Features/`、`Infrastructure/Data/`、`Settings/`、`Views/` 与 `Resources/`。单元测试放在 `CalendarProTests/`，UI 测试放在 `CalendarProUITests/`，目录结构通常与生产代码一一对应。设计与实现记录集中在 `docs/plans/`，发布相关文件位于 `docs/`，节假日远程数据样例在 `feed/holidays/`，打包与签名脚本在 `scripts/build/`。

## Build, Test, and Development Commands
用 `open CalendarPro.xcodeproj` 打开工程，用 `xcodebuild build -project CalendarPro.xcodeproj -scheme CalendarPro -destination 'platform=macOS'` 构建。日常测试先用 `python3 tools/affected_tests.py <本次改动的文件...>` 预览范围。打包 DMG 使用 `bash scripts/build/package-app.sh`。新增或删除 Xcode 目标下的 Swift 源码或测试文件时，运行 `ruby tools/generate_xcodeproj.rb` 重建工程。

## Coding Style & Naming Conventions
项目使用 Swift 6、4 空格缩进，遵循现有 SwiftUI 与 AppKit 混合架构。类型名使用 `UpperCamelCase`，方法、属性和局部变量使用 `lowerCamelCase`，测试辅助方法常用 `makeDate`、`makePreview` 这类命名。将桌面壳层逻辑保留在 `App/`，业务逻辑放入对应 `Features/` 子目录，避免跨模块堆放文件。仓库未接入强制格式化工具，提交前按周边代码风格手动整理。

## Testing Guidelines
**默认按本次任务选测，先说明范围，再执行。** 共享 Scheme 下无筛选的 `xcodebuild test` 会运行单测和 UI，`-only-testing:CalendarProTests` 也会跑全部单测。日常改动和新计划都不要把它们作为固定收尾步骤。

1. 开始时用 `git status --short` 记录已有改动。验证前检查本次 diff、新增文件、调用方和对应测试。工作区混有其他任务时显式传入本次文件，同一文件有多处修改时按本次改动的行为判断。
2. 运行 `python3 tools/affected_tests.py [文件...]` 预览候选。脚本按名称和类型引用匹配，不能推断全部依赖。局部修改优先选具体方法或测试类，共享逻辑补受影响的调用方，跨模块取并集去重。未匹配时自行查找相关断言，缺少覆盖时补测试或采用构建、手动检查。纯文档跳过 XCTest，工具改动只验证对应工具。
3. **执行前**简述改动影响、拟跑的类或方法、选择理由及未覆盖范围，无需等待确认。候选合适时对相同文件加 `--run`，需要调整时用 `python3 tools/affected_tests.py --only Target/Class/testMethod --run`，可重复 `--only` 指定最终集合。仅在交互受影响时选相关 UI 方法，不整组跑 `CalendarPopoverUITests`。
4. 核对实际执行数、失败和跳过项。失败先单独复现，定向通过后结束，不例行追加构建或全量测试。用户明确要求、发布验收或影响确实无法限定的跨模块变更才考虑全量，先解释扩大的理由。具体命令见 README 的「运行测试」。

测试框架为 `XCTest`。新增功能时优先在对应目录补测试，例如 `CalendarPro/Features/Calendar/` 对应 `CalendarProTests/Calendar/`。测试名采用 `test<Behavior>` 形式，并尽量注入固定日期、时区和依赖，避免脆弱用例。涉及菜单栏、弹层、设置页、权限或更新通道的改动，除自动化测试外还应补充手动验证说明。

## Commit & Pull Request Guidelines
提交信息遵循 Conventional Commits，参考历史：`feat(updates): ...`、`fix(menu-bar): ...`、`chore: release v0.1.1-beta.1`。每个 PR 应聚焦单一主题，并同时包含相关测试与必要文档更新。PR 描述至少写清变更摘要、验证方式、关联 issue；涉及菜单栏、月历弹层、设置页或详情窗口的 UI 改动，请附截图或录屏。若修改节假日源、Sparkle 更新或发布流程，同步检查 `feed/holidays/`、`docs/appcast*.xml`、`CHANGELOG.md` 与相关脚本。

## Release & Configuration Notes
应用依赖日历、提醒事项和登录项权限，改动相关功能时请在说明中写清需要的系统授权与回归步骤。`scripts/build/package-app.sh` 可完成本地打包，正式签名与公证依赖 `CODESIGN_ENABLED`、`APPLE_TEAM_ID`、`APPLE_ID` 与 `APPLE_APP_PASSWORD`。Sparkle 更新源固定为 `docs/appcast.xml` 与 `docs/appcast-beta.xml`；调整发布通道、版本号或下载地址时，务必同时校对 appcast 内容与发布清单。

## Documentation & Planning
较大的交互或行为变更通常会在 `docs/plans/` 下维护成对文档：`YYYY-MM-DD-<topic>-design.md` 与实现记录。变更若影响现有设计假设，更新对应计划文档，而不是只改代码不留背景。
