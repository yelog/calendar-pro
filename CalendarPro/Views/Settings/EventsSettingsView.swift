import EventKit
import SwiftUI

struct EventsSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var eventService: EventService
    @EnvironmentObject private var navigation: SettingsNavigation

    private var preferences: MenuBarPreferences { store.menuBarPreferences }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    // This picker only changes the settings being edited, never the popover's saved tab.
                    Text(L("Edit view settings"))
                    Picker(L("Edit view settings"), selection: $navigation.agendaMode) {
                        ForEach(EventListMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                    .accessibilityIdentifier("settings-agenda-mode")
                    Spacer()
                    Text(enabledSummary)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }

                if navigation.agendaMode == .day {
                    daySettings
                } else {
                    UpcomingEventsSettingsView(store: store, eventService: eventService)
                }

                GeneralSettingsSection(L("Related settings")) {
                    GeneralSettingsRow(title: L("Event Alerts"), description: alertSourceSummary) {
                        Button(L("View alert settings")) {
                            let origin = navigation.agendaMode == .day ? "dayView" : "overviewView"
                            navigation.open(.eventAlerts, from: origin)
                        }
                        .buttonStyle(.link)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
    }

    private var enabledSummary: String {
        switch (preferences.showEvents, preferences.showUpcomingSection) {
        case (true, true): L("Both views are on")
        case (true, false): L("Day only")
        case (false, true): L("Overview only")
        case (false, false): L("Both views are off")
        }
    }

    private var alertSourceSummary: String {
        if preferences.showEvents {
            return preferences.showCalendarEvents
                ? L("Alerts use Day sources even when viewing Overview.")
                : L("Day excludes calendar events. Alerts won’t use Overview calendars.")
        }
        return preferences.showUpcomingSection
            ? L("Day is off. Alerts use Overview sources.")
            : L("Both views are off. Alerts have no sources.")
    }

    @ViewBuilder
    private var daySettings: some View {
        GeneralSettingsSection(L("View settings")) {
            GeneralSettingsRow(
                title: L("Show Single Day View"),
                description: preferences.showEvents
                    ? L("Single Day View Description") : L("Your layout and sources will be kept.")
            ) {
                Toggle(L("Show Single Day View"), isOn: Binding(
                    get: { preferences.showEvents }, set: store.setShowEvents
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityIdentifier("settings-day-enabled")
            }

            if preferences.showEvents {
                Divider()
                GeneralSettingsRow(
                    title: L("Display Style"),
                    description: L("Changes also apply to the selected day in the calendar panel.")
                ) {
                    Picker(L("Display Style"), selection: Binding(
                        get: { store.showDayTimeline },
                        set: { showTimeline in Task { @MainActor in store.setShowDayTimeline(showTimeline) } }
                    )) {
                        Text(L("Day View List")).tag(false)
                        Text(L("Day View Timeline")).tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .help(L("Single Day Layout Description"))
                    .accessibilityIdentifier("settings-day-layout")
                }
            }
        }
        .settingsTarget("dayView")

        if preferences.showEvents {
            GeneralSettingsSection(L("Day sources")) {
                ScheduleSourceRow(
                    store: store, service: eventService, kind: .event,
                    selection: \.enabledCalendarIDs,
                    setSource: store.setCalendarEnabled,
                    enabled: Binding(get: { preferences.showCalendarEvents }, set: store.setShowCalendarEvents)
                )
                Divider()
                ScheduleSourceRow(
                    store: store, service: eventService, kind: .reminder,
                    selection: \.enabledReminderCalendarIDs,
                    setSource: store.setReminderCalendarEnabled,
                    enabled: Binding(get: { preferences.showReminders }, set: store.setShowReminders)
                )
            }
            .settingsTarget("daySources")
        }
    }
}

/// The day view, overview and footer list have independent filters with the same selection rules.
struct ScheduleSourceRow: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var service: EventService
    @EnvironmentObject private var navigation: SettingsNavigation
    let kind: CalendarItemCreationKind
    let selection: WritableKeyPath<MenuBarPreferences, [String]>
    let setSource: (Bool, String, [String]) -> Void
    var enabled: Binding<Bool>? = nil

    @State private var expanded = false

    private var title: String { kind == .event ? L("Calendars") : L("Reminders") }
    private var active: Bool { enabled?.wrappedValue ?? true }
    private var authorized: Bool { kind == .event ? service.isAuthorized : service.remindersAuthorized }
    private var items: [EKCalendar] { kind == .event ? service.calendars : service.reminderCalendars }
    private var selected: [EKCalendar] {
        let ids = store.menuBarPreferences[keyPath: selection]
        return items.filter { ids.isEmpty || ids.contains($0.calendarIdentifier) }
    }

    private var subtitle: String {
        guard active else { return L("Off. Your selection is saved.") }
        guard authorized else { return "" }
        if items.isEmpty {
            return kind == .event ? L("No Calendars Available") : L("No Reminder Lists Available")
        }
        return selected.isEmpty ? L("The selected sources are unavailable. Choose a new source.") : ""
    }

    var body: some View {
        GeneralSettingsRow(title: title, description: subtitle) {
            HStack(spacing: 12) {
                if active && authorized && !items.isEmpty {
                    Button {
                        expanded.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Text(LF("%d of %d selected", selected.count, items.count))
                                .monospacedDigit()
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .imageScale(.small)
                                .accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(.link)
                    .accessibilityLabel(kind == .event ? L("Choose Calendars") : L("Choose Reminder Lists"))
                    .accessibilityValue(LF("%d of %d selected", selected.count, items.count))
                }
                if let enabled {
                    Toggle(kind == .event ? L("Include Calendar Events") : L("Include Reminders"), isOn: enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
        } detail: {
            if active {
                if !authorized {
                    CalendarAccessRow(service: service, kind: kind)
                } else if !items.isEmpty {
                    if expanded {
                        sourceList
                    } else if !selected.isEmpty {
                        sourceSummary
                    }
                }
            }
        }
        .task(id: navigation.destination.id) {
            let target = navigation.destination.target
            let sourceTarget = navigation.agendaMode == .day ? "daySources" : "overviewSources"
            if target == sourceTarget || target == "boardSources" {
                expanded = true
            }
        }
    }

    private var sourceSummary: some View {
        HStack(spacing: 14) {
            ForEach(selected.prefix(3), id: \.calendarIdentifier) { item in
                sourceLabel(item)
                    .lineLimit(1)
                    .help(item.title)
            }
            if selected.count > 3 {
                Text("+\(selected.count - 3)").fixedSize()
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
    }

    private var sourceList: some View {
        let groups = Dictionary(grouping: items, by: { $0.source?.sourceIdentifier ?? "" })
        let ordered = groups.keys.sorted {
            let first = groups[$0]?.first?.source?.title ?? ""
            let second = groups[$1]?.first?.source?.title ?? ""
            return first == second ? $0 < $1 : first.localizedStandardCompare(second) == .orderedAscending
        }
        let selectedIDs = Set(selected.map(\.calendarIdentifier))
        let allIDs = items.map(\.calendarIdentifier)
        return VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack(spacing: 12) {
                Text(enabled == nil
                     ? L("Keep at least one source selected. Select another source first to switch.")
                     : L("Keep at least one source selected. Use the switch above to hide all."))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(L("Select All")) { store.selectAllSources(selection) }
                    .buttonStyle(.link)
                    .disabled(selectedIDs.count == items.count)
            }
            .font(.system(size: 12))

            ForEach(ordered, id: \.self) { id in
                let calendars = groups[id] ?? []
                let account = calendars.first?.source?.title ?? L("Unknown")
                Text(account)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                ForEach(calendars, id: \.calendarIdentifier) { item in
                    let isSelected = selectedIDs.contains(item.calendarIdentifier)
                    let required = isSelected && selectedIDs.count == 1
                    Toggle(isOn: Binding(
                        get: { isSelected },
                        set: { setSource($0, item.calendarIdentifier, allIDs) }
                    )) {
                        sourceLabel(item)
                    }
                    .toggleStyle(.checkbox)
                    .disabled(required)
                    .accessibilityLabel("\(account) · \(item.title)")
                }
            }
        }
    }

    private func sourceLabel(_ item: EKCalendar) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Color(nsColor: item.color))
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)
            Text(item.title)
        }
    }
}
