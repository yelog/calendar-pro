import SwiftUI

/// The overview half of EventsSettingsView shares its scroll container.
struct UpcomingEventsSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var eventService: EventService

    private var preferences: MenuBarPreferences { store.menuBarPreferences }

    var body: some View {
        GeneralSettingsSection(L("View settings")) {
            GeneralSettingsRow(
                title: L("Show Overview View"),
                description: preferences.showUpcomingSection
                    ? L("Overview View Description") : L("Your layout and sources will be kept.")
            ) {
                Toggle(L("Show Overview View"), isOn: Binding(
                    get: { preferences.showUpcomingSection }, set: store.setShowUpcomingSection
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityIdentifier("settings-overview-enabled")
            }

            if preferences.showUpcomingSection {
                Divider()
                GeneralSettingsRow(title: L("Overview Future Range")) {
                    Picker(L("Overview Future Range"), selection: Binding(
                        get: { preferences.upcomingDayLimit }, set: store.setUpcomingDayLimit
                    )) {
                        ForEach([30, 90, 180], id: \.self) { days in
                            Text(LF("%d days", days)).tag(days)
                        }
                        Text(L("No Limit")).tag(0)
                    }
                    .frame(width: 160, alignment: .trailing)
                    .labelsHidden()
                    .accessibilityIdentifier("settings-overview-limit")
                }
            }
        }
        .settingsTarget("overviewView")

        if preferences.showUpcomingSection {
            GeneralSettingsSection(L("Overview sources")) {
                ScheduleSourceRow(
                    store: store, service: eventService, kind: .event,
                    selection: \.upcomingEnabledCalendarIDs,
                    setSource: store.setUpcomingCalendarEnabled
                )
                Divider()
                ScheduleSourceRow(
                    store: store, service: eventService, kind: .reminder,
                    selection: \.upcomingEnabledReminderCalendarIDs,
                    setSource: store.setUpcomingReminderCalendarEnabled,
                    enabled: Binding(
                        get: { preferences.upcomingIncludeReminders }, set: store.setUpcomingIncludeReminders
                    )
                )
            }
            .settingsTarget("overviewSources")
        }
    }
}
