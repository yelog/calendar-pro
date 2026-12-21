# CalendarPro 天气加载流程与 Apple Weather 接入可行性报告

2026 年 12 月 18 日 · 基于 `main` 的 `9a2889a` · 评估范围包括城市添加、菜单栏、月历天气条、详情窗口及 DMG 分发。

## 结论

**Apple Weather 适合作为可选的日常天气来源。建议保留 Open-Meteo 默认值，先修复选日和来源显示，再决定是否投入 Apple 接入。** 本次在现有代码中复现了跨时区选错预报日、两处独立请求和本地改写天气现象。单独更换供应商无法解决这些问题。

| 方案 | 对当前产品的可行性 | 决策依据 |
| --- | --- | --- |
| 读取 Mac 自带「天气」的缓存、窗口或私有接口 | 排除 | [开发者协议附件 8][agreement] 第 1.4 至 1.6 条限定通过 WeatherKit 获取 Apple 天气数据，限制抓取、存储和批量提取。不能依赖系统 App 的城市列表、授权或缓存。 |
| 当前 DMG 直接调用 Swift WeatherKit | 暂不采用 | [Apple 的 macOS 能力表][capabilities] 中，WeatherKit 只在 ADP 栏勾选，Developer ID 栏为空。现有正式包使用 Developer ID 签名。 |
| 保持 DMG，通过自有服务接入 WeatherKit REST API | 有条件可行，优先试验 | 服务端保管密钥、鉴权和限流。需要承担服务可用性、调用额度和位置隐私成本。若不准备运营服务，建议维持现有来源。 |
| 后续发布 Mac App Store 版本，使用 Swift WeatherKit | 有条件可行 | 原生接口符合项目系统版本要求。需要配置 App ID、授权和签名，并单独评估沙盒、权限及更新流程。仅为天气改变分发方式收益有限。 |

**可信的边界。** [Apple 说明][app-sources]，系统「天气」的十日预报通常来自 Apple Weather，中国大陆的空气质量和极端天气信息来自和风天气。[WeatherKit][weatherkit] 使用 Apple Weather 服务，但[当前天气][current]也可能来自观测驱动的模型。来源可追溯，适合日历出行参考。不能据此保证与系统 App 逐项一致、比其他来源更准确，或把它当作判断另一家预报对错的实测标准。

如果需求只是方便用户核对，成本最低的做法是在详情窗口提供“打开系统天气”入口，保留 CalendarPro 内的现有数据和真实署名。该方案只启动系统 App，不承诺自动定位到同一城市或日期。

## 现有加载流程

### 开关、城市和定位

1. [面板布局](../../CalendarPro/Views/Settings/PanelLayoutSettings.swift#L65)控制 `showWeather`。[基础设置](../../CalendarPro/Settings/MenuBarPreferences.swift#L395)默认关闭天气和菜单栏天气项，位置为自动，来源为 Open-Meteo。应用[个人预设](../../CalendarPro/Settings/MenuBarPreferences.swift#L287)会打开天气模块。菜单栏还需单独启用天气项。
2. [通用设置](../../CalendarPro/Views/Settings/GeneralSettingsView.swift#L393)允许选平台和定位方式。手动搜索始终使用 [Open-Meteo 地理编码](../../CalendarPro/Features/Weather/CitySearchService.swift#L51)，中文优先限中国，空结果时按条件尝试补“市”、拼音和取消国家限制。点击结果后，[设置存储](../../CalendarPro/Settings/SettingsStore.swift#L438)保存单个城市的名称、行政区和坐标。换天气源不会同时换掉城市搜索服务。
3. [加载快照](../../CalendarPro/Features/Weather/WeatherService.swift#L339)优先取已选手动坐标，再取实例缓存的位置，否则请求 [Core Location](../../CalendarPro/Features/Weather/WeatherService.swift#L1970)，期望精度为 3 公里，设置了 8 秒超时。失败或拒绝时依次尝试 [IP 定位](../../CalendarPro/Features/Weather/WeatherService.swift#L861) `ipwho.is`、`ipinfo.io`、`ipapi.co`。手动模式尚未选城市时也可能走这条路径。自动位置没有独立过期时间，出差或切换网络后可能继续使用旧城市。
4. [平台配置](../../CalendarPro/Settings/SettingsStore.swift#L467)决定唯一的天气源。定位失败有候选服务，天气请求失败不会自动换平台。日程和提醒的[添加与保存](../../CalendarPro/Views/RootPopoverView.swift#L1319)另走日历服务，天气不会自动读取日程地点。

### 一次刷新取哪些数据

下表按缓存未命中、位置已知、正常成功时的代码路径统计，不含搜索及定位请求。

| 来源 | 请求和返回内容 | 对显示的影响 |
| --- | --- | --- |
| [Open-Meteo](../../CalendarPro/Features/Weather/WeatherService.swift#L384) | 先取当前、逐小时、逐日天气，再取空气质量。[请求参数](../../CalendarPro/Features/Weather/WeatherService.swift#L1032)为过去 31 天、含今天的 16 天预报，空气质量预报 7 天 | 支持较长范围选日。空气质量失败仍返回天气，但慢响应会推迟首屏。 |
| [和风天气](../../CalendarPro/Features/Weather/WeatherService.swift#L405) | 需 Host 和 Key。依次取当前、15 日预报和当前空气质量 | 前两项缺一会丢失整份快照，空气质量可缺省。当前实现没有逐小时数据。 |
| [wttr.in](../../CalendarPro/Features/Weather/WeatherService.swift#L445) | 一次请求取当前、逐日和时段数据 | 无空气质量，天数取决于返回内容。 |
| [7Timer](../../CalendarPro/Features/Weather/WeatherService.swift#L1608) | 一次请求取 `civillight` 逐日预报 | 首日最高温同时填入当前温度和体感，昼夜固定为白天。建议只显示逐日预报，避免误读为实况。 |

### 从快照到三个显示位置

[WeatherService](../../CalendarPro/Features/Weather/WeatherService.swift#L230) 把各平台数据转换成 `WeatherSnapshot`。同一实例内的[内存缓存和请求合并](../../CalendarPro/Features/Weather/WeatherService.swift#L312)对多个日期有效，默认 30 分钟。`WeatherDescriptor` 负责单条显示，`WeatherForecastOverview` 负责详情。

| 位置 | 触发、刷新与失败行为 |
| --- | --- |
| [菜单栏](../../CalendarPro/Features/MenuBar/MenuBarViewModel.swift#L203) | 时钟渲染时检查总开关、天气项、进行中的任务和下次刷新时间。成功后约 30 分钟再请求，失败后按 1、2、5 分钟重试，之后保持 5 分钟。缺失 AQI、PM2.5 或体感时[退回温度](../../CalendarPro/Features/MenuBar/MenuBarViewModel.swift#L282)。 |
| [月历天气条](../../CalendarPro/Views/RootPopoverView.swift#L216) | 首次出现、选日、偏好或显示时区变化、跨日均可触发刷新。[15 分钟检查](../../CalendarPro/Views/RootPopoverView.swift#L1411)仍受 30 分钟快照缓存约束。刷新先清空旧内容，按请求标识、地点、配置和日期校验新结果。[今天取当前，其他日期查逐日](../../CalendarPro/Features/Weather/WeatherService.swift#L287)，无法匹配或加载失败时[隐藏天气条](../../CalendarPro/Views/Popover/CalendarPopoverView.swift#L594)。 |
| [天气详情](../../CalendarPro/Views/RootPopoverView.swift#L699) | 点击有效天气条才加载，复用月历服务。[从今天起最多十天](../../CalendarPro/Features/Weather/WeatherService.swift#L262)，即使用户点击的是下周的日期。详情同时显示当前天气和逐日摘要，两者的图标可以不同。 |

## 在现有代码中复现的问题

使用真实 `WeatherService` 和仓库内的 [URLProtocol 模拟响应](../../CalendarProTests/Weather/WeatherServiceTests.swift#L769)，固定时钟并拦截网络。下列结果来自服务层实验，不代表线上请求量或气象准确率。

| 场景 | 实际结果 | 原因与建议 |
| --- | --- | --- |
| 系统时区上海，城市和显示时区洛杉矶。固定上海时间 2026 年 4 月 23 日 18 时，选洛杉矶 4 月 24 日中午 | [样本](../../CalendarProTests/Weather/WeatherServiceTests.swift#L886)中 24 日为 **27° / 20°**，实际返回 25 日的 **30° / 25°** | [解析器](../../CalendarPro/Features/Weather/WeatherService.swift#L1303)把无时区日期按系统零点构造，再按显示时区匹配。上海 25 日零点对应洛杉矶 24 日上午。应保留天气城市的当地年月日，按日历选中的年月日对应，小时数据按绝对时间处理。 |
| 两个新服务分别模拟[菜单栏](../../CalendarPro/Features/MenuBar/MenuBarViewModel.swift#L41)和[月历](../../CalendarPro/Views/RootPopoverView.swift#L86)，都走 IP 定位和 Open-Meteo | 定位、预报、空气质量各 2 次。再开详情和第 15 分钟重读均无新增。第 30 分钟仅月历重读，预报和空气质量各增 1 次，定位仍为 2 次 | 两个入口各有缓存。应按地点和平台共享快照与进行中的请求。需同时调整[取消逻辑](../../CalendarPro/Views/RootPopoverView.swift#L659)，避免关闭月历中断菜单栏仍需要的任务。 |
| 2026 年 6 月 22 日 10 时，使用[无降水雷暴样本](../../CalendarProTests/Weather/WeatherServiceTests.swift#L1012) | 当前原码 `95`，两天原码 `95, 96`，最终全部显示为 `3`（阴） | [本地规则](../../CalendarPro/Features/Weather/WeatherService.swift#L532)根据小时降水量和概率调整雷暴，未按平台隔离。Apple 分支应保留原始天气现象，避免因小时覆盖不足改掉未来预报。 |
| [7Timer 样本](../../CalendarProTests/Weather/WeatherServiceTests.swift#L1235)仅有最高 33°、最低 22° | 当前和体感均显示为 33° | 区分实况、逐日预报和缺失值，允许没有当前天气的来源只提供逐日数据。 |

另一个影响信任的细节是[详情页脚](../../CalendarPro/Views/Popover/WeatherDetailWindowView.swift#L146)始终使用[同一段来源文案](../../CalendarPro/Resources/Localizable.xcstrings#L9786)，只提到 Open-Meteo 和和风天气。快照只记录本机抓取时间，界面无法交代来源与观测时间。建议优先显示**实际来源、地点、数据时间**，并把网络异常和日期超出覆盖范围区分开。

## Apple Weather 如何接入

### 发布与鉴权

项目最低版本为 [macOS 14](../../tools/generate_xcodeproj.rb#L8)，WeatherKit 基础接口从 macOS 13 可用。已用 Swift 6 对 `arm64-apple-macosx14.0` 做独立类型检查，`WeatherKit.WeatherService.shared` 可避开项目同名类型，当前、逐日、逐小时和署名接口均可编译。

实际限制在分发环节。[CI](../../.github/workflows/release-app.yml#L71) 调用[打包脚本](../../scripts/build/package-app.sh#L55)，归档关闭签名，后续用 [Developer ID Application](../../scripts/build/codesign-and-notarize.sh#L9) 重签。[当前权限文件](../../CalendarPro/CalendarPro.entitlements#L4)没有 `com.apple.developer.weatherkit`，脚本也未嵌入相应描述文件。[Apple 的签名说明][profiles]要求受限权限得到描述文件授权。仅添加权限字段、通过本机编译或完成公证，都不足以证明正式包可访问原生 WeatherKit。若未来采用支持的分发方式，需在 [App ID 的两处开关][app-id]和 [Xcode target][entitlement] 启用 WeatherKit。

维持 DMG 时，建议先用受控服务验证 [REST API][rest]。Apple 的原生平台文档优先引导使用 Swift 框架，[WWDC 示例][wwdc]也说明 REST 可服务各平台。建议让服务端用 Services ID 和私钥签发 [ES256 令牌][auth]、代为请求天气，只向本应用返回显示所需数据。禁止在开源代码、安装包或用户偏好中分发团队私钥。当前和风 Key 会随[设置编码](../../CalendarPro/Settings/MenuBarPreferences.swift#L635)写入 [UserDefaults](../../CalendarPro/Settings/SettingsStore.swift#L733)，这条路径不适合 Apple 团队凭证。

服务端会接触位置。上线前应说明坐标用途、减少精度和保留时间、避免访问日志记录精确坐标，设置客户端鉴权、限流和预算告警。若选择仅签发短期令牌让客户端直连 Apple，可减少自有服务接触的位置数据，但需另行控制令牌被复用消耗额度的风险。

### 字段和产品行为

| 需求 | 建议实现 |
| --- | --- |
| 当前天气与十日详情 | 通过[天气查询][query]合并 `currentWeather,forecastDaily`，需要小时数据时再取 `forecastHourly`。默认日预报从今天开始共十天。[历史可按范围另查][history]，不能直接等同现有一次返回的 31 天历史和 16 天预报。日期无数据时明确提示，不自动拼接其他平台。 |
| 日期与位置 | REST 要求 `timezone`。现有 [CitySearchResult](../../CalendarPro/Features/Weather/CitySearchService.swift#L3) 未保留[地理编码可返回的时区][geocoding]。手动城市保留时区，旧记录与自动定位用坐标补查。菜单栏展示即时值，逐日行标明城市当地日期，两个时区跨日时避免把其他日期当作实况。 |
| 温度、风、降水、天气现象 | 按[字段说明][fields]保留摄氏度和 km/h，湿度、云量及 0 到 1 的概率转成百分比。即时降水强度为 mm/h，[现有详情](../../CalendarPro/Views/Popover/WeatherDetailWindowView.swift#L238)的累计量为 mm，应分开处理。为 Apple 天气现象单独映射图标和文案，未知值不默认显示阴天。 |
| AQI 和 PM2.5 | 公开 [REST 数据集][datasets]和 [Swift 查询][swift-query]均未列出这两项。第一版留空并沿用菜单栏温度回退。若补充和风天气，需单独标注来源及指数标准。当前[和风映射](../../CalendarPro/Features/Weather/WeatherService.swift#L1881)会把优先选择的中国指数放进名为 `usAQI` 的字段，不能直接与美标比较。 |
| 署名和更新 | 显示 Apple 数据需清晰展示 Apple Weather 官方标识及数据来源法律链接。天气条和详情使用[官方署名资源][attribution]与[元数据][metadata]。菜单栏是独立入口，纯温度文本如何提供清晰署名需先确认。只做临时、有限的性能缓存，按数据集 `expireTime` 和本地刷新上限中较早者失效。 |

发版前还应核对[协议附件 8][agreement]第 1.2、1.3 和 2.2 条。不能单独向用户收取原始 Apple 天气数据访问费，不能把功能宣传为应急或救生用途。若产品提供实时天气指导，最终用户许可协议需包含 Apple 规定的风险提示。

### 用量估算

[会员额度和价格][weatherkit]按开发者会员共享，每月包含 50 万次调用。下表假设每台设备一处地点、30 天、每 30 分钟一次，每次合并查询按一次调用估算，不含重试、署名、历史查询和其他产品用量。

| 使用场景 | 每台每月 | 1,000 台每月 | 50 万次约可覆盖 |
| --- | ---: | ---: | ---: |
| 每天活跃 8 小时，共享请求 | 480 次 | 48 万次 | 1,041 台 |
| 全天运行，共享请求 | 1,440 次 | 144 万次 | 347 台 |
| 两个入口均全天独立刷新，压力场景 | 2,880 次 | 288 万次 | 173 台 |

实际用量取决于活跃时长、缓存有效期和请求次数。按 144 万次估算，当前 200 万次档为每月 99.99 美元，另计服务成本。试验期应核对 Apple 用量面板，避免把设备数估算当作承诺。

## 建议的实施顺序与验收

1. **先修正现有显示。** 补跨时区回归用例，确保上文 4 月 24 日返回 27° / 20°。显示真实来源和数据时间，区分实况与日最高温。对同地点、同配置合并请求，验证关闭月历不影响菜单栏。
2. **再做小范围验证。** 在 `WeatherProvider`、`WeatherProviderConfiguration`、`SettingsStore` 和 `fetchSnapshotFromNetwork()` 增加可选分支。用真实发布方式验证鉴权、署名、限流、超时、断网和切换城市，不把错误结果归给其他平台。试验期间保持现有默认源。
3. **用两种标准分别验收。** 深圳、北京、洛杉矶等地按同坐标、同一时段、同单位和当地日期人工对照系统 App，排查展示差异。另与可信气象站实况比较温度绝对误差和降水判断，联同加载成功率、首屏耗时和实际账单评估是否值得改默认。仅保留必要的汇总指标，避免建立 Apple 天气历史库。

**本次验证范围。** 49 项相关 XCTest 全部通过，包括天气服务 25 项、城市搜索 9 项、菜单栏格式 3 项、设置与偏好 9 项、窗口尺寸 3 项。另完成上述模拟实验和原生接口类型检查。未修改业务代码、签名或开发者账号，未使用团队凭证请求 WeatherKit，未验证正式包在线鉴权、中国大陆网络表现或预报准确率。

[agreement]: https://developer.apple.com/support/terms/apple-developer-program-license-agreement/
[capabilities]: https://developer.apple.com/help/account/reference/supported-capabilities-macos/
[app-sources]: https://support.apple.com/zh-cn/105038
[weatherkit]: https://developer.apple.com/weatherkit/
[current]: https://developer.apple.com/documentation/weatherkit/currentweather
[profiles]: https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles
[app-id]: https://developer.apple.com/help/account/services/weatherkit
[entitlement]: https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.weatherkit
[rest]: https://developer.apple.com/documentation/weatherkitrestapi
[wwdc]: https://developer.apple.com/videos/play/wwdc2022/10003/
[auth]: https://developer.apple.com/documentation/weatherkitrestapi/request-authentication-for-weatherkit-rest-api
[query]: https://developer.apple.com/documentation/weatherkitrestapi/get-api-v1-weather-_language_-_latitude_-_longitude_
[history]: https://developer.apple.com/documentation/weatherkit/weatherquery/daily%28startdate%3Aenddate%3A%29
[geocoding]: https://open-meteo.com/en/docs/geocoding-api
[fields]: https://developer.apple.com/documentation/weatherkitrestapi/currentweather/currentweatherdata
[datasets]: https://developer.apple.com/documentation/weatherkitrestapi/dataset
[swift-query]: https://developer.apple.com/documentation/weatherkit/weatherquery
[attribution]: https://developer.apple.com/documentation/weatherkitrestapi/attribution
[metadata]: https://developer.apple.com/documentation/weatherkitrestapi/metadata
