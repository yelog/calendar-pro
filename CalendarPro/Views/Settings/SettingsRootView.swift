import SwiftUI

enum SettingsSidebarItem: String, CaseIterable, Identifiable {
    case general
    case menuBar
    case pomodoro
    case events
    case reminders
    case upcoming
    case region
    case about

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .menuBar: return "menubar.rectangle"
        case .pomodoro: return "timer"
        case .events: return "calendar.badge.clock"
        case .reminders: return "checklist"
        case .upcoming: return "clock"
        case .region: return "globe"
        case .about: return "info.circle.fill"
        }
    }

    var title: String {
        switch self {
        case .general: return L("General")
        case .menuBar: return L("Menu Bar")
        case .pomodoro: return L("Pomodoro")
        case .events: return L("Single Day Events")
        case .reminders: return L("Reminders")
        case .upcoming: return L("Event Overview")
        case .region: return L("Regions and Holidays")
        case .about: return L("About")
        }
    }

    var sidebarDescription: String {
        switch self {
        case .general:
            return L("Panel and shortcuts")
        case .menuBar:
            return L("Adjust Menu Bar Text")
        case .pomodoro:
            return L("Focus rhythm and statistics")
        case .events:
            return L("Configure Single Day View")
        case .reminders:
            return L("Manage Reminders Board")
        case .upcoming:
            return L("Configure Overview View")
        case .region:
            return L("Configure Holiday Data")
        case .about:
            return L("Version and Updates")
        }
    }

    var detailDescription: String {
        switch self {
        case .general:
            return L("Set your language, time zone, panel layout, and global shortcuts.")
        case .menuBar:
            return L("Menu Bar Detail Description")
        case .pomodoro:
            return L("Pomodoro Detail Description")
        case .events:
            return L("Single Day Settings Description")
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
    @StateObject private var regionViewModel: RegionSettingsViewModel
    @State private var selectedItem: SettingsSidebarItem = .general
    @FocusState private var focusedSidebarItem: SettingsSidebarItem?

    init(
        store: SettingsStore,
        eventService: EventService,
        pomodoroStatsStore: PomodoroStatsStore,
        shortcutController: GlobalShortcutController,
        holidayRefreshScheduler: HolidayFeedRefreshScheduler? = nil
    ) {
        self.store = store
        self.eventService = eventService
        self.pomodoroStatsStore = pomodoroStatsStore
        self.shortcutController = shortcutController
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

            detailPanel
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SettingsWindowPalette.windowBackground)
        .appTimeContext(store)
        .onAppear {
            eventService.checkAuthorizationStatus()
            eventService.fetchCalendars()
            if eventService.remindersAuthorized {
                eventService.fetchReminderCalendars()
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Settings"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                Text("Calendar Pro")
                    .font(.system(size: 24, weight: .semibold))

                Text(L("Native macOS menu bar calendar"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 8) {
                ForEach(SettingsSidebarItem.allCases) { item in
                    Button {
                        selectedItem = item
                        focusedSidebarItem = item
                    } label: {
                        SettingsSidebarButton(item: item, isSelected: item == selectedItem)
                    }
                    .buttonStyle(.plain)
                    .focused($focusedSidebarItem, equals: item)
                    .accessibilityAddTraits(item == selectedItem ? .isSelected : [])
                }
            }

            Spacer()

            Text(L("Settings autosave"))
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 22)
        .frame(width: 248)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(SettingsWindowPalette.windowBackground)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(SettingsWindowPalette.separator)
                .frame(width: 1)
        }
    }

    private var detailPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text(selectedItem.title)
                    .font(.system(size: 28, weight: .semibold))

                Text(selectedItem.detailDescription)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 30)
            .padding(.top, 28)
            .padding(.bottom, 18)

            Rectangle()
                .fill(SettingsWindowPalette.separator)
                .frame(height: 1)

            detailView
                .id(selectedItem)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .animation(.easeInOut(duration: 0.16), value: selectedItem)
    }

    @ViewBuilder
    private var detailView: some View {
        switch selectedItem {
        case .general:
            GeneralSettingsView(store: store, shortcutController: shortcutController)
        case .menuBar:
            MenuBarSettingsView(store: store)
        case .pomodoro:
            PomodoroSettingsView(store: store, statsStore: pomodoroStatsStore)
        case .events:
            EventsSettingsView(store: store, eventService: eventService)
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

private enum SettingsWindowPalette {
    static var windowBackground: Color { Color(nsColor: .windowBackgroundColor) }
    static var separator: Color { Color(nsColor: .separatorColor).opacity(0.18) }
    static var selectedFill: Color { Color.accentColor.opacity(0.10) }
    static var iconSelectedFill: Color { Color.accentColor.opacity(0.13) }
    static var iconUnselectedFill: Color { Color.primary.opacity(0.045) }
}

private struct SettingsSidebarButton: View {
    let item: SettingsSidebarItem
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .frame(width: 30, height: 30)
                .background(
                    Circle()
                        .fill(
                            isSelected
                                ? SettingsWindowPalette.iconSelectedFill
                                : SettingsWindowPalette.iconUnselectedFill
                        )
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)

                Text(item.sidebarDescription)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    isSelected
                        ? SettingsWindowPalette.selectedFill
                        : Color.clear
                )
        )
        .overlay(alignment: .leading) {
            if isSelected {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 3, height: 18)
                    .padding(.leading, 4)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
