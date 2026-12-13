import AppKit
import SwiftUI
import EventKit

struct EventsSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var eventService: EventService

    struct CalendarGroup {
        let source: EKSource?
        let calendars: [EKCalendar]
    }

    private var calendarGroups: [CalendarGroup] {
        let calendars = eventService.calendars
        let grouped = Dictionary(grouping: calendars, by: { $0.source })
        let groups = grouped.map { CalendarGroup(source: $0.key, calendars: $0.value) }
        return groups.sorted { lhs, rhs in
            let lhsTitle = lhs.source?.title ?? ""
            let rhsTitle = rhs.source?.title ?? ""
            return lhsTitle < rhsTitle
        }
    }
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox(L("Single Day Events")) {
                    VStack(alignment: .leading, spacing: 14) {
                        Toggle(L("Show Single Day View"), isOn: showEventsBinding)
                            .toggleStyle(.checkbox)

                        Text(L("Single Day View Description"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        if store.menuBarPreferences.showEvents {
                            dayLayoutPicker

                            Divider()

                            Text(L("Data Sources"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)

                            calendarEventsSection

                            Divider()

                            remindersSection
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 24)
        }
    }

    private var dayLayoutPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("Display Style"))
                Spacer()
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
                .accessibilityIdentifier("settings-day-layout")
            }
            Text(L("Single Day Layout Description"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var showEventsBinding: Binding<Bool> {
        Binding(
            get: { store.menuBarPreferences.showEvents },
            set: { store.setShowEvents($0) }
        )
    }

    private var showCalendarEventsBinding: Binding<Bool> {
        Binding(
            get: { store.menuBarPreferences.showCalendarEvents },
            set: { store.setShowCalendarEvents($0) }
        )
    }

    private func calendarEnabledBinding(for calendarID: String) -> Binding<Bool> {
        Binding(
            get: {
                let enabledIDs = store.menuBarPreferences.enabledCalendarIDs
                return enabledIDs.isEmpty || enabledIDs.contains(calendarID)
            },
            set: {
                store.setCalendarEnabled(
                    $0,
                    calendarID: calendarID,
                    allCalendarIDs: eventService.calendars.map(\.calendarIdentifier)
                )
            }
        )
    }

    private var showRemindersBinding: Binding<Bool> {
        Binding(
            get: { store.menuBarPreferences.showReminders },
            set: { store.setShowReminders($0) }
        )
    }

    private func reminderCalendarEnabledBinding(for calendarID: String) -> Binding<Bool> {
        Binding(
            get: {
                let enabledIDs = store.menuBarPreferences.enabledReminderCalendarIDs
                return enabledIDs.isEmpty || enabledIDs.contains(calendarID)
            },
            set: {
                store.setReminderCalendarEnabled(
                    $0,
                    calendarID: calendarID,
                    allCalendarIDs: eventService.reminderCalendars.map(\.calendarIdentifier)
                )
            }
        )
    }

    private var calendarEventsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(L("Include Calendar Events"), isOn: showCalendarEventsBinding)
                .toggleStyle(.checkbox)

            if !eventService.isAuthorized {
                CalendarAccessRow(service: eventService, kind: .event)
            } else if store.menuBarPreferences.showCalendarEvents {
                Text(L("Choose Calendars"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)

                if eventService.calendars.isEmpty {
                    Text(L("No Calendars Available"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 12) {
                        ForEach(calendarGroups, id: \.source?.title) { group in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(group.source?.title ?? L("Unknown"))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.tertiary)

                                VStack(spacing: 4) {
                                    ForEach(group.calendars, id: \.calendarIdentifier) { calendar in
                                        HStack {
                                            Circle()
                                                .fill(Color(nsColor: calendar.color))
                                                .frame(width: 10, height: 10)
                                            Text(calendar.title)
                                                .font(.system(size: 12))
                                            Spacer()
                                            Toggle("", isOn: calendarEnabledBinding(for: calendar.calendarIdentifier))
                                                .toggleStyle(.checkbox)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var remindersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(L("Include Reminders"), isOn: showRemindersBinding)
                .toggleStyle(.checkbox)

            if !eventService.remindersAuthorized {
                CalendarAccessRow(service: eventService, kind: .reminder)
            } else if store.menuBarPreferences.showReminders {
                Text(L("Choose Reminder Lists"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)

                if eventService.reminderCalendars.isEmpty {
                    Text(L("No Reminder Lists Available"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 4) {
                        ForEach(eventService.reminderCalendars, id: \.calendarIdentifier) { calendar in
                            HStack {
                                Circle()
                                    .fill(Color(nsColor: calendar.color))
                                    .frame(width: 10, height: 10)
                                Text(calendar.title)
                                    .font(.system(size: 12))
                                Spacer()
                                Toggle("", isOn: reminderCalendarEnabledBinding(for: calendar.calendarIdentifier))
                                    .toggleStyle(.checkbox)
                            }
                        }
                    }
                }
            }
        }
    }
}
