import SwiftUI

enum SettingsSidebarItem: String, CaseIterable, Identifiable {
    case general
    case mcp
    case theme
    case calendar
    case menuBar
    case pomodoro
    case events
    case eventAlerts
    case reminders
    case upcoming
    case region
    case about

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .mcp: return "cpu"
        case .theme: return "paintpalette"
        case .calendar: return "calendar"
        case .menuBar: return "menubar.rectangle"
        case .pomodoro: return "timer"
        case .events: return "calendar.badge.clock"
        case .eventAlerts: return "bell"
        case .reminders: return "checklist"
        case .upcoming: return "clock"
        case .region: return "globe"
        case .about: return "info.circle.fill"
        }
    }

    var title: String {
        switch self {
        case .general: return L("General")
        case .mcp: return "AI Agent / MCP"
        case .theme: return L("Theme Style")
        case .calendar: return L("Calendar Display")
        case .menuBar: return L("Menu Bar")
        case .pomodoro: return L("Pomodoro")
        case .events: return L("Single Day Events")
        case .eventAlerts: return L("Event Alerts")
        case .reminders: return L("提醒清单")
        case .upcoming: return L("Event Overview")
        case .region: return L("Regions and Holidays")
        case .about: return L("About")
        }
    }

    var detailDescription: String {
        switch self {
        case .general:
            return L("Set your language, time zone, privacy, panel layout, and shortcuts.")
        case .mcp:
            return L("MCP Detail Description")
        case .theme:
            return L("Theme Style Description")
        case .calendar:
            return L("Events appear on the left and incomplete reminders on the right. Longer bars mean more items. Click each count in the calendar panel to toggle its markers. Preview uses sample data.")
        case .menuBar:
            return L("Menu Bar Detail Description")
        case .pomodoro:
            return L("Pomodoro Detail Description")
        case .events:
            return L("Single Day Settings Description")
        case .eventAlerts:
            return L("Choose when events appear in the menu bar and whether macOS sends a notification.")
        case .reminders:
            return L("Reminders Detail Description")
        case .upcoming:
            return L("Overview Settings Description")
        case .region:
            return L("Regions Detail Description")
        case .about:
            return L("About Detail Description")
        }
    }
}

struct SettingsRootView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var eventService: EventService
    @ObservedObject var pomodoroStatsStore: PomodoroStatsStore
    let shortcutController: GlobalShortcutController
    @ObservedObject var mcpController: MCPController
    @StateObject private var regionViewModel: RegionSettingsViewModel
    @State private var selectedItem: SettingsSidebarItem = .general

    init(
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
        _regionViewModel = StateObject(
            wrappedValue: RegionSettingsViewModel(
                store: store,
                registry: .live,
                feedClient: HolidayFeedClient.configuredClient(),
                refreshScheduler: holidayRefreshScheduler
            )
        )
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().opacity(usesLiquidGlass ? 0 : 1)

            ScrollViewReader { proxy in
                detailPanel
                    .onReceive(NotificationCenter.default.publisher(for: .openSmartEntrySettings)) { _ in
                        selectedItem = .general
                        DispatchQueue.main.async {
                            proxy.scrollTo("smart-entry-settings", anchor: .top)
                        }
                    }
                    .onReceive(store.smartEntry.$provider.dropFirst()) { _ in
                        guard selectedItem == .general else { return }
                        DispatchQueue.main.async {
                            proxy.scrollTo("smart-entry-settings", anchor: .top)
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .appTimeContext(store)
        .calendarTheme(store)
        .onAppear {
            eventService.checkAuthorizationStatus()
            eventService.fetchCalendars()
            if eventService.remindersAuthorized {
                eventService.fetchReminderCalendars()
            }
        }
    }

    private var usesLiquidGlass: Bool {
        store.themeStyle.effectiveStyle == .liquidGlass
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            List(selection: Binding<SettingsSidebarItem?>(
                get: { selectedItem },
                set: { if let item = $0 { selectedItem = item } }
            )) {
                sidebarRows([.general, .mcp])
                Section(L("Appearance")) {
                    sidebarRows([.theme, .calendar, .menuBar, .region])
                }
                Section(L("Schedule")) {
                    sidebarRows([.events, .upcoming, .eventAlerts, .reminders, .pomodoro])
                }
                sidebarRows([.about])
            }
            .listStyle(.sidebar)
            .scrollContentBackground(usesLiquidGlass ? .hidden : .automatic)
            .environment(\.defaultMinListRowHeight, 30)

            Text(L("Most settings autosave. Custom AI configuration is saved with Save Configuration."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(14)
        }
        .themeControlGlass(in: .rect(cornerRadius: 18))
        .padding([.leading, .vertical], usesLiquidGlass ? 8 : 0)
        .frame(width: 190)
    }

    private func sidebarRows(_ items: [SettingsSidebarItem]) -> some View {
        ForEach(items) { item in
            Label(item.title, systemImage: item.icon)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .help(item.title)
                .tag(item)
                .accessibilityIdentifier("settings-\(item.rawValue)")
        }
    }

    private var detailPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(selectedItem.title)
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    if selectedItem == .mcp, let guide = MCPSettingsView.guideURL {
                        Spacer()
                        Link(destination: guide) {
                            Label(L("MCP Setup Guide"), systemImage: "book")
                        }
                        .accessibilityIdentifier("settings-mcp-header-guide")
                    }
                }
                Text(selectedItem.detailDescription)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)

            Divider()

            detailView
                .id(selectedItem)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private var detailView: some View {
        switch selectedItem {
        case .general:
            GeneralSettingsView(store: store, shortcutController: shortcutController)
        case .mcp:
            MCPSettingsView(store: store, eventService: eventService, controller: mcpController)
        case .theme:
            ThemeSettingsView(store: store)
        case .calendar:
            CalendarDisplaySettingsView(store: store)
        case .menuBar:
            MenuBarSettingsView(store: store, openEventAlerts: { selectedItem = .eventAlerts })
        case .pomodoro:
            PomodoroSettingsView(store: store, statsStore: pomodoroStatsStore)
        case .events:
            EventsSettingsView(store: store, eventService: eventService)
        case .eventAlerts:
            EventAlertSettingsView(store: store, eventService: eventService)
        case .reminders:
            RemindersSettingsView(store: store, eventService: eventService)
        case .upcoming:
            UpcomingEventsSettingsView(store: store, eventService: eventService)
        case .region:
            RegionSettingsView(viewModel: regionViewModel)
        case .about:
            AboutSettingsView()
        }
    }
}
