import AppKit
import EventKit
import SwiftUI

struct EventAlertSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var eventService: EventService
    @ObservedObject var notifications = EventNotificationService.shared

    @State private var permission: PomodoroNotificationAuthorizationStatus = .notDetermined
    @State private var requestingPermission = false
    @State private var sendingTest = false
    @State private var testResult: String?

    private var preferences: MenuBarPreferences { store.menuBarPreferences }
    private var alerts: Binding<EventAlertPreferences> {
        Binding(get: { store.menuBarPreferences.eventAlerts }, set: store.setEventAlerts)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                menuBarSection
                notificationSection
                sourceSection
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 24)
        }
        .task { await refreshPermission() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshPermission() }
        }
    }

    private var menuBarSection: some View {
        GeneralSettingsSection(L("Menu Bar")) {
            GeneralSettingsRow(
                title: L("Show Upcoming Indicator"),
                description: L("Hollow dots mark upcoming items. Filled dots mark events in progress and reminders due now.")
            ) {
                Toggle(L("Show Upcoming Indicator"), isOn: Binding(
                    get: { preferences.showUpcomingIndicator },
                    set: store.setShowUpcomingIndicator
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityIdentifier("settings-alert-indicator")
            } detail: {
                if preferences.showUpcomingIndicator {
                    Divider()
                    HStack {
                        Text(L("Show in advance"))
                        Spacer()
                        Picker(L("Show in advance"), selection: Binding(
                            get: { preferences.upcomingReminderMinutes },
                            set: store.setUpcomingReminderMinutes
                        )) {
                            ForEach([5, 10, 15, 30, 60], id: \.self) { minutes in
                                Text("\(minutes) \(L("minutes"))").tag(minutes)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 180, alignment: .trailing)
                        .accessibilityIdentifier("settings-alert-display-time")
                    }
                    HStack {
                        Text(L("Display Style"))
                        Spacer()
                        Picker(L("Display Style"), selection: Binding(
                            get: { preferences.upcomingDisplayStyle },
                            set: store.setUpcomingDisplayStyle
                        )) {
                            Text(L("Dots only")).tag(UpcomingDisplayStyle.dots)
                            Text(L("Compact countdown")).tag(UpcomingDisplayStyle.compact)
                            Text(L("Title and countdown")).tag(UpcomingDisplayStyle.title)
                        }
                        .labelsHidden()
                        .frame(width: 180, alignment: .trailing)
                        .accessibilityIdentifier("settings-alert-style")
                    }
                    if preferences.upcomingDisplayStyle != .dots {
                        if preferences.upcomingDisplayStyle == .compact {
                            Text(L("The countdown appears in the last 5 minutes before an event."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Toggle(L("Highlight the first 3 minutes of an event"), isOn: Binding(
                            get: { preferences.emphasizeEventStart },
                            set: store.setEmphasizeEventStart
                        ))
                        .toggleStyle(.checkbox)
                        .accessibilityIdentifier("settings-alert-emphasis")
                    }
                }
            }
        }
    }

    private var notificationSection: some View {
        GeneralSettingsSection(L("System Notifications")) {
            GeneralSettingsRow(
                title: L("Send event notifications"),
                description: L("Only timed events are included. Free, declined, and canceled events are skipped.")
            ) {
                Toggle(L("Send event notifications"), isOn: Binding(
                    get: { preferences.eventAlerts.enabled },
                    set: setNotificationsEnabled
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(requestingPermission || (permission == .denied && !preferences.eventAlerts.enabled))
                .accessibilityIdentifier("settings-alert-notifications")
            } detail: {
                if permission == .denied {
                    HStack {
                        Text(L("Notification Permission Denied"))
                            .foregroundStyle(.orange)
                        Spacer()
                        Button(L("Open System Settings")) {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                } else if permission == .unknown || (preferences.eventAlerts.enabled && !permission.canSendNotifications) {
                    HStack {
                        Text(permission == .unknown ? L("Notification Permission Unknown") : L("Notification Permission Not Determined"))
                        Spacer()
                        Button(L("Request Notification Permission")) { setNotificationsEnabled(true) }
                            .disabled(requestingPermission)
                    }
                }
                if preferences.eventAlerts.enabled {
                    Divider()
                    notificationOptions
                    if permission.canSendNotifications {
                        if notifications.schedulingFailed {
                            Text(L("Some event notifications could not be scheduled. Calendar Pro will retry automatically."))
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack {
                            Button(L("Send test notification"), action: sendTest)
                                .disabled(sendingTest)
                                .accessibilityIdentifier("settings-alert-test")
                            if let testResult {
                                Text(testResult)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var notificationOptions: some View {
        HStack {
            Text(L("Notification time"))
            Spacer()
            Picker(L("Notification time"), selection: alerts.minutesBefore) {
                ForEach(EventAlertPreferences.leadTimes, id: \.self) { minutes in
                    Text(minutes == 0 ? L("At start time") : LF("%d minutes before", minutes)).tag(minutes)
                }
            }
            .labelsHidden()
            .frame(width: 180, alignment: .trailing)
            .accessibilityIdentifier("settings-alert-notification-time")
        }
        HStack {
            Text(L("Notify me about"))
            Spacer()
            Picker(L("Notify me about"), selection: alerts.meetingsOnly) {
                Text(L("All timed events")).tag(false)
                Text(L("Online meetings only")).tag(true)
            }
            .labelsHidden()
            .frame(width: 180, alignment: .trailing)
            .accessibilityIdentifier("settings-alert-scope")
        }
        Group {
            if preferences.eventAlerts.minutesBefore > 0 {
                Toggle(L("Also notify at start time"), isOn: alerts.alsoAtStart)
                    .accessibilityIdentifier("settings-alert-at-start")
            }
            Toggle(L("Play Reminder Sound"), isOn: alerts.soundEnabled)
            Toggle(L("Skip notifications that match an existing calendar alarm"), isOn: alerts.skipExistingAlarms)
        }
        .toggleStyle(.checkbox)
    }

    private var sourceSection: some View {
        let sources = MenuBarEventSources(preferences, requireIndicator: false)
        return GeneralSettingsSection(L("Data Sources")) {
            VStack(alignment: .leading, spacing: 8) {
                if let ids = sources?.calendarIDs {
                    Text(preferences.showEvents
                        ? L("Uses calendars selected in Single Day Events.")
                        : L("Single Day Events is off. Using calendars selected in Event Overview."))
                    if !eventService.isAuthorized {
                        CalendarAccessRow(service: eventService, kind: .event)
                    } else if !eventService.calendars.contains(where: { ids.isEmpty || ids.contains($0.calendarIdentifier) }) {
                        Text(L("No Calendars Available"))
                            .foregroundStyle(.orange)
                    }
                } else {
                    Text(preferences.showEvents
                        ? L("Turn on Include Calendar Events in Single Day Events to receive event alerts.")
                        : L("Turn on Single Day Events or Event Overview to receive event alerts."))
                    .foregroundStyle(.orange)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
    }

    private func refreshPermission() async {
        permission = await notifications.authorizationStatus()
    }

    private func setNotificationsEnabled(_ enabled: Bool) {
        testResult = nil
        guard enabled else {
            alerts.enabled.wrappedValue = false
            return
        }
        requestingPermission = true
        Task {
            defer { requestingPermission = false }
            if !permission.canSendNotifications {
                _ = await notifications.requestAuthorization()
            }
            await refreshPermission()
            if permission.canSendNotifications {
                alerts.enabled.wrappedValue = true
            }
        }
    }

    private func sendTest() {
        sendingTest = true
        testResult = nil
        Task {
            defer { sendingTest = false }
            do {
                try await notifications.sendTest(sound: preferences.eventAlerts.soundEnabled)
                testResult = L("Test notification sent.")
            } catch {
                testResult = L("Could not send a test notification.")
                await refreshPermission()
            }
        }
    }
}
