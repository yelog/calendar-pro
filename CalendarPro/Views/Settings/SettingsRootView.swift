import Combine
import SwiftUI

enum SettingsSidebarItem: String, CaseIterable, Identifiable {
    case general, panel, calendar, menuBar, weather, region
    case events, eventAlerts, reminders, pomodoro
    case smart, mcp, about

    var id: String { rawValue }

    var label: (key: String, icon: String, color: Color) {
        switch self {
        case .general: ("General", "gearshape", .gray)
        case .panel: ("Panel Layout", "rectangle.split.2x1", .indigo)
        case .calendar: ("Calendar Appearance", "calendar", .red)
        case .menuBar: ("Menu Bar", "menubar.rectangle", .secondary)
        case .weather: ("Weather", "cloud.sun", .blue)
        case .region: ("Regions and Holidays", "globe", .teal)
        case .events: ("Schedule Views", "list.bullet", .blue)
        case .eventAlerts: ("Event Alerts", "bell", .red)
        case .reminders: ("提醒清单", "checklist", .orange)
        case .pomodoro: ("Pomodoro", "timer", .red)
        case .smart: ("Smart Entry", "sparkles", .purple)
        case .mcp: ("MCP Service", "cpu", .gray)
        case .about: ("About and Updates", "info.circle", .gray)
        }
    }

    var title: String { L(label.key) }
}

struct SettingsSearchResult: Identifiable {
    let page: SettingsSidebarItem
    let target: String
    let key: String
    let aliases: String
    var id: String { target }

    init(_ page: SettingsSidebarItem, _ target: String, _ key: String, _ aliases: String) {
        self.page = page
        self.target = target
        self.key = key
        self.aliases = aliases
    }

    // Only static names are indexed. A search never reads calendar data or credentials.
    static let entries: [Self] = [
        .init(.general, "startup", "Launch at Login", "通用 开机启动 开机自启动 login"),
        .init(.general, "language", "App Language", "语言 简体中文 英文"),
        .init(.general, "zone", "Time Zone", "时区 UTC timezone"),
        .init(.general, "privacy", "Hide event and reminder titles", "privacy 隐私 隐藏标题"),
        .init(.general, "shortcuts", "Global Shortcuts", "快捷键 显示月历 新建日程 新建提醒 加入会议 入会 hotkey join meeting"),
        .init(.panel, "presets", "Presets", "面板布局 极简 办公 生活 minimal office personal"),
        .init(.panel, "modules", "Panel Layout", "面板 模块排序 order"),
        .init(.panel, "panelFooter", "在底栏显示提醒清单", "footer"),
        .init(.calendar, "theme", "Theme Style", "月历外观 主题样式 经典 液态玻璃 classic liquid glass"),
        .init(.calendar, "width", "Panel Width", "日历显示 calendar display 标准 紧凑 宽度 compact"),
        .init(.calendar, "week", "Week Starts On", "周起始日 周一 周日"),
        .init(.calendar, "sixWeeks", "Always show six weeks", "固定六周 六行"),
        .init(.calendar, "weekend", "Highlight Weekends", "高亮周末"),
        .init(.calendar, "markers", "Show event and reminder markers", "日程与提醒标记 数量"),
        .init(.calendar, "lunar", "Show lunar dates", "农历日期"),
        .init(.menuBar, "menuItems", "Display Items", "菜单栏 日期 时间 星期 天气 格式 排序 date time weather"),
        .init(.menuBar, "separator", "Separator", "分隔符"),
        .init(.menuBar, "menuExtras", "Additional Indicators", "补班 假期 节假日倒计时 番茄样式 holiday pomodoro"),
        .init(.menuBar, "fontStyle", "Font Style", "字体样式 加粗 文字颜色 填充背景 color bold"),
        .init(.weather, "weather", "Weather", "天气 月历天气 预报 forecast"),
        .init(.weather, "location", "Location Source", "定位 位置 城市 city"),
        .init(.weather, "service", "Weather Provider", "天气平台 和风天气 密钥 QWeather API Key Open-Meteo wttr.in 7Timer"),
        .init(.region, "workRegion", "My work region", "工作地区 班休"),
        .init(.region, "regions", "Regions and Holidays", "地区与节假日 大陆 香港 美国 英国 调休 纪念节日"),
        .init(.region, "holidayData", "Holiday Data", "节假日数据 刷新 refresh"),
        .init(.events, "dayView", "Single Day Events", "单日日程 日程视图 列表 时间轴 timeline"),
        .init(.events, "daySources", "Single Day Sources", "单日来源 日历权限 提醒事项 calendar access"),
        .init(.events, "overviewView", "Event Overview", "日程总览 未来时间范围 range"),
        .init(.events, "overviewSources", "Overview Sources", "总览来源 日历权限 提醒事项"),
        .init(.eventAlerts, "alertSources", "Alert Sources", "日程提醒 来源"),
        .init(.eventAlerts, "indicator", "Show Upcoming Indicator", "菜单栏提示 圆点 提前 倒计时 countdown"),
        .init(.eventAlerts, "notifications", "System Notifications", "系统通知 测试通知 线上会议 提示音 permission"),
        .init(.reminders, "boardSources", "提醒清单", "底栏入口 reminder list"),
        .init(.reminders, "boardDisplay", "分组模式", "完成后保留 显示已完成 分组 grouping completed"),
        .init(.reminders, "boardColors", "配色方案", "颜色模式 逾期 colors palette"),
        .init(.pomodoro, "timer", "Enable Pomodoro Timer", "番茄时钟 番茄钟 专注"),
        .init(.pomodoro, "durations", "Timer Durations", "时长 长休息 短休息 自动续轮 休息后自动开始下一轮专注 会前准备时间 日程前准备时间 focus break auto start auto-start preparation"),
        .init(.pomodoro, "phaseAlerts", "Phase End Reminders", "阶段结束提醒 番茄通知 提示音 sound"),
        .init(.pomodoro, "statistics", "Statistics", "专注统计"),
        .init(.smart, "smartProvider", "Recognition method", "智能新建 智能录入 本机 AI 基础识别 截图 OCR"),
        .init(.smart, "smartConfig", "Custom AI", "自定义 AI API Key 密钥 前缀 模型 测试连接 model endpoint"),
        .init(.mcp, "mcpAccess", "MCP Step Access Title", "AI Agent MCP 服务 访问范围 access permissions"),
        .init(.mcp, "mcpWrite", "MCP Write and Audit", "受控写入 只读 删除 审计 日志 delete"),
        .init(.mcp, "mcpClients", "MCP Step Agent Title", "客户端配置 Codex Claude Cursor client"),
        .init(.about, "updates", "Updates", "关于与更新 版本 检查更新 自动检查更新 自动下载并安装更新 更新通道 稳定版 测试版 about version check automatic download install channel stable beta")
    ]

    static func matching(_ text: String) -> [Self] {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return [] }
        let matches = entries.filter { entry in
            if entry.target == "lunar", !LocaleFeatureAvailability.showLunarFeatures { return false }
            var index = [entry.page.label.key, entry.page.title, entry.key, L(entry.key), entry.aliases].joined(separator: " ")
            if entry.target == "modules", LocaleFeatureAvailability.showAlmanacFeatures { index += " 黄历 almanac" }
            if entry.target == "menuItems", LocaleFeatureAvailability.showLunarFeatures { index += " 农历 lunar" }
            return words.allSatisfy { index.localizedStandardContains(String($0)) }
        }
        let query = words.joined(separator: " ")
        let exact = matches.filter {
            $0.key.localizedCaseInsensitiveCompare(query) == .orderedSame ||
            L($0.key).localizedCaseInsensitiveCompare(query) == .orderedSame
        }
        return exact + matches.filter { match in !exact.contains { $0.target == match.target } }
    }
}

@MainActor
final class SettingsNavigation: ObservableObject {
    struct Destination: Equatable {
        let page: SettingsSidebarItem
        let target: String?
        let id = UUID()
    }

    @Published private(set) var destination = Destination(page: .general, target: nil)
    @Published var agendaMode: EventListMode = .day
    @Published var menuBarScene = MenuBarSettingsView.PreviewScene.normal
    @Published private(set) var pomodoroPhase: PomodoroTimerController.Phase = .idle
    private var history: [Destination] = []
    private let store: SettingsStore
    let smartEntry: SmartEntrySettingsSession

    var canGoBack: Bool { !history.isEmpty }

    init(store: SettingsStore, smartEntry: SmartEntrySettingsSession, timer: PomodoroTimerController) {
        self.store = store
        self.smartEntry = smartEntry
        timer.$state.map(\.phase).removeDuplicates().assign(to: &$pomodoroPhase)
    }

    func select(_ page: SettingsSidebarItem, target: String? = nil) {
        let navigate: @MainActor () -> Void = { [self] in
            history.removeAll()
            show(page, target: target)
        }
        if destination.page == .smart && page != .smart {
            smartEntry.tryLeave(navigate)
        } else {
            navigate()
        }
    }

    func open(_ page: SettingsSidebarItem, target: String? = nil, from: String? = nil) {
        history.append(Destination(page: destination.page, target: from))
        show(page, target: target)
    }

    func back() {
        guard let previous = history.popLast() else { return }
        show(previous.page, target: previous.target)
    }

    private func show(_ page: SettingsSidebarItem, target: String?) {
        let prefs = store.menuBarPreferences
        var anchor = target
        switch target {
        case "daySources", "dayView":
            agendaMode = .day
            if !prefs.showEvents { anchor = "dayView" }
        case "overviewSources", "overviewView":
            agendaMode = .overview
            if !prefs.showUpcomingSection { anchor = "overviewView" }
        case "smartConfig" where store.smartEntry.provider != .customAI:
            anchor = "smartProvider"
        default:
            break
        }
        destination = Destination(page: page, target: anchor)
    }
}

private struct SettingsTarget: ViewModifier {
    let name: String
    @EnvironmentObject private var navigation: SettingsNavigation
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @FocusState private var focused: Bool
    @State private var highlighted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if highlighted {
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.accentColor.opacity(0.7), lineWidth: 2)
                        .padding(-3)
                        .allowsHitTesting(false)
                }
            }
            .focusable(highlighted)
            .focused($focused)
            .task(id: navigation.destination.id) {
                guard navigation.destination.target == name else { return }
                highlighted = true
                await Task.yield()
                focused = true
                try? await Task.sleep(for: .seconds(1.6))
                withAnimation(reducedMotion ? nil : .easeOut(duration: 0.25)) { highlighted = false }
            }
            .id(name)
    }
}

extension View {
    func settingsTarget(_ name: String) -> some View {
        modifier(SettingsTarget(name: name))
    }
}

struct SettingsRootView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var eventService: EventService
    @ObservedObject var pomodoroStatsStore: PomodoroStatsStore
    let shortcutController: GlobalShortcutController
    @ObservedObject var mcpController: MCPController
    @ObservedObject private var updates = UpdateChecker.shared
    @StateObject private var regionViewModel: RegionSettingsViewModel
    @StateObject private var navigation: SettingsNavigation
    @State private var query = ""
    @State private var resultIndex = 0
    @FocusState private var searchFocused: Bool

    init(
        smartEntrySession: SmartEntrySettingsSession,
        pomodoroTimer: PomodoroTimerController,
        store: SettingsStore,
        eventService: EventService,
        pomodoroStatsStore: PomodoroStatsStore,
        shortcutController: GlobalShortcutController,
        mcpController: MCPController,
        holidayRefreshScheduler: HolidayFeedRefreshScheduler? = nil
    ) {
        self.store = store
        self.eventService = eventService
        self.pomodoroStatsStore = pomodoroStatsStore
        self.shortcutController = shortcutController
        self.mcpController = mcpController
        _navigation = StateObject(wrappedValue: SettingsNavigation(
            store: store, smartEntry: smartEntrySession, timer: pomodoroTimer
        ))
        _regionViewModel = StateObject(wrappedValue: RegionSettingsViewModel(
            store: store, registry: .live, feedClient: HolidayFeedClient.configuredClient(),
            refreshScheduler: holidayRefreshScheduler
        ))
    }

    private var selectedItem: SettingsSidebarItem { navigation.destination.page }
    private var results: [SettingsSearchResult] { SettingsSearchResult.matching(query) }
    private var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                sidebar(rowHeight: geometry.size.height < 600 ? 28 : 32)
                    .frame(width: geometry.size.width < 860 ? 176 : 200)
                Divider()
                ScrollViewReader { proxy in
                    detailPanel
                        .task(id: navigation.destination.id) {
                            guard let name = navigation.destination.target else { return }
                            await Task.yield()
                            guard !Task.isCancelled else { return }
                            proxy.scrollTo(name, anchor: .top)
                        }
                }
            }
        }
        .environmentObject(navigation)
        .background(Color(nsColor: .windowBackgroundColor))
        .appTimeContext(store)
        .calendarTheme(store)
        .onReceive(NotificationCenter.default.publisher(for: .openSmartEntrySettings)) { _ in
            query = ""
            searchFocused = false
            navigation.select(.smart, target: "smartProvider")
        }
        .onAppear {
            eventService.checkAuthorizationStatus()
            eventService.fetchCalendars()
            if eventService.remindersAuthorized { eventService.fetchReminderCalendars() }
        }
    }

    private func sidebar(rowHeight: CGFloat) -> some View {
        VStack(spacing: 10) {
            searchField
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if searching {
                            searchResults
                        } else {
                            sidebarRows([.general], height: rowHeight)
                            section("Appearance", [.panel, .calendar, .menuBar, .weather, .region], height: rowHeight)
                            section("Schedule", [.events, .eventAlerts, .reminders, .pomodoro], height: rowHeight)
                            section("Intelligence and Integrations", [.smart, .mcp], height: rowHeight)
                            Divider().padding(9)
                            sidebarRows([.about], height: rowHeight)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 12)
                }
                .onChange(of: resultIndex) {
                    if searching { proxy.scrollTo(resultIndex) }
                }
                .onChange(of: navigation.destination.id) {
                    DispatchQueue.main.async { proxy.scrollTo(selectedItem) }
                }
                .onChange(of: query) {
                    resultIndex = 0
                    if searching { proxy.scrollTo(0, anchor: .top) }
                }
            }
        }
        .padding(.top, 12)
        .background(.regularMaterial)
        .themeControlGlass(in: .rect(cornerRadius: 16))
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Button { searchFocused = true } label: {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            }
            .keyboardShortcut("f", modifiers: .command)
            .buttonStyle(.plain)
            .accessibilityLabel(L("Search Settings"))
            TextField(L("Search Settings"), text: $query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .accessibilityIdentifier("settings-search")
                .onSubmit {
                    if results.indices.contains(resultIndex) { choose(results[resultIndex]) }
                }
                .onExitCommand {
                    query = ""
                    searchFocused = false
                }
                .onKeyPress(keys: [.upArrow, .downArrow]) { event in
                    let count = results.count
                    guard count > 0 else { return .ignored }
                    resultIndex = (resultIndex + (event.key == .downArrow ? 1 : -1) + count) % count
                    return .handled
                }
            if query.isEmpty {
                Text("⌘F")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                    .onTapGesture { searchFocused = true }
                    .accessibilityHidden(true)
            } else {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(L("Clear Search"))
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(searchFocused ? Color.accentColor : .clear, lineWidth: 2)
        }
        .padding(.horizontal, 13)
    }

    private func choose(_ result: SettingsSearchResult) {
        searchFocused = false
        query = ""
        navigation.select(result.page, target: result.target)
    }

    @ViewBuilder
    private var searchResults: some View {
        let matches = results
        if matches.isEmpty {
            Text(L("No matching settings")).foregroundStyle(.secondary).padding(10)
        }
        ForEach(Array(matches.enumerated()), id: \.element.id) { index, result in
            Button { choose(result) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L(result.key)).lineLimit(2)
                    Text(result.page.title).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(index == resultIndex ? Color.accentColor.opacity(0.15) : .clear,
                            in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings-result-\(result.target)")
            .id(index)
        }
    }

    private func section(_ key: String, _ items: [SettingsSidebarItem], height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L(key))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 9)
                .padding(.top, height == 28 ? 8 : 12)
                .padding(.bottom, 4)
            sidebarRows(items, height: height)
        }
    }

    private func sidebarRows(_ items: [SettingsSidebarItem], height: CGFloat) -> some View {
        ForEach(items) { item in
            let selected = item == selectedItem
            let hasUpdate = item == .about && updates.hasUnreadUpdate
            let label = hasUpdate ? LF("%@, update available", item.title) : item.title
            Button {
                searchFocused = false
                navigation.select(item)
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: item.label.icon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background((selected ? Color.white.opacity(0.18) : item.label.color).gradient,
                                    in: RoundedRectangle(cornerRadius: 5))
                        .overlay(alignment: .topTrailing) {
                            if hasUpdate {
                                Circle()
                                    .fill(selected ? Color.white : .accentColor)
                                    .frame(width: 7, height: 7)
                                    .offset(x: 2, y: -2)
                            }
                        }
                        .accessibilityHidden(true)
                    Text(item.title)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                        .padding(.vertical, 4)
                }
                .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
                .padding(.horizontal, 9)
                .foregroundStyle(selected ? Color.white : .primary)
                .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("settings-\(item.rawValue)")
            .help(label)
            .id(item)
        }
    }

    private var detailPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if navigation.canGoBack {
                    Button(action: navigation.back) {
                        Label(L("Back"), systemImage: "chevron.left")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("settings-back")
                }
                Text(selectedItem.title)
                    .font(.system(size: 18, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if selectedItem == .mcp, let guide = MCPSettingsView.guideURL {
                    Link(destination: guide) {
                        Label(L("MCP Setup Guide"), systemImage: "book")
                    }
                    .accessibilityIdentifier("settings-mcp-header-guide")
                }
            }
            .padding(.horizontal, 24)
            .frame(height: 54)
            Divider()
            detailView
                .id(selectedItem)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private var detailView: some View {
        switch selectedItem {
        case .general: GeneralSettingsView(store: store, shortcutController: shortcutController)
        case .panel: PanelLayoutSettings(store: store)
        case .calendar: CalendarDisplaySettingsView(store: store)
        case .menuBar: MenuBarSettingsView(store: store)
        case .weather: WeatherSettingsView(store: store)
        case .region: RegionSettingsView(viewModel: regionViewModel)
        case .events: EventsSettingsView(store: store, eventService: eventService)
        case .eventAlerts: EventAlertSettingsView(store: store, eventService: eventService)
        case .reminders: RemindersSettingsView(store: store, eventService: eventService)
        case .pomodoro: PomodoroSettingsView(store: store, statsStore: pomodoroStatsStore)
        case .smart: SmartEntrySettingsView(store: store.smartEntry, session: navigation.smartEntry)
        case .mcp: MCPSettingsView(store: store, eventService: eventService, controller: mcpController)
        case .about: AboutSettingsView()
        }
    }
}
