import AppKit
import EventKit
import SwiftUI

/// An example meeting at 14:00 keeps the two independent lead times easy to compare.
enum EventAlertPreview {
    struct Step: Equatable {
        enum Kind {
            case indicator, notification, start, startAndNotify

            var title: String {
                switch self {
                case .indicator: L("Menu bar appears")
                case .notification: L("System notification")
                case .start: L("Event starts")
                case .startAndNotify: L("Start and notify")
                }
            }
        }

        let minutesBefore: Int
        let kind: Kind

        var time: String {
            let minutes = 14 * 60 - minutesBefore
            return String(format: "%02d:%02d", minutes / 60, minutes % 60)
        }
    }

    static func steps(preferences: MenuBarPreferences, canNotify: Bool) -> [Step] {
        let alerts = preferences.eventAlerts
        let notified = alerts.enabled && canNotify
        guard preferences.showUpcomingIndicator || notified else { return [] }
        var steps: [Step] = []
        if preferences.showUpcomingIndicator {
            steps.append(Step(minutesBefore: preferences.upcomingReminderMinutes, kind: .indicator))
        }
        if notified && alerts.minutesBefore > 0 {
            steps.append(Step(minutesBefore: alerts.minutesBefore, kind: .notification))
        }
        let atStart = notified && (alerts.minutesBefore == 0 || alerts.alsoAtStart)
        steps.append(Step(minutesBefore: 0, kind: atStart ? .startAndNotify : .start))
        return steps.sorted { $0.minutesBefore > $1.minutesBefore }
    }
}

struct EventAlertSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var eventService: EventService
    @ObservedObject var notifications = EventNotificationService.shared
    @EnvironmentObject private var navigation: SettingsNavigation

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
            VStack(alignment: .leading, spacing: 20) {
                sourceSection.settingsTarget("alertSources")
                menuBarSection.settingsTarget("indicator")
                notificationSection.settingsTarget("notifications")
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .task { await refreshPermission() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshPermission() }
        }
    }

    private var sourceSection: some View {
        let sources = MenuBarEventSources(preferences, requireIndicator: false)
        let calendars = selectedCalendars(eventService.calendars, ids: sources?.calendarIDs)
        let reminders = selectedCalendars(eventService.reminderCalendars, ids: sources?.reminderIDs)
        let origin = preferences.showEvents ? EventListMode.day : .overview
        let title = calendars.isEmpty ? L("No Calendars Available")
            : LF("From %@ · %@", origin.title, LF("%d calendars", calendars.count))
        let missingPermission = sources?.calendarIDs != nil && !eventService.isAuthorized
        return GeneralSettingsSection(L("Alert sources")) {
            GeneralSettingsRow(
                title: title,
                description: sourceDescription(sources: sources, calendars: calendars, reminders: reminders)
            ) {
                Button(L("Change sources")) {
                    let target = preferences.showEvents || !preferences.showUpcomingSection
                        ? "daySources" : "overviewSources"
                    navigation.open(.events, target: target, from: "alertSources")
                }
                .buttonStyle(.link)
                .accessibilityIdentifier("settings-alert-sources")
            } detail: {
                if missingPermission {
                    CalendarAccessRow(service: eventService, kind: .event)
                }
                if !calendars.isEmpty {
                    let steps = EventAlertPreview.steps(
                        preferences: preferences, canNotify: permission.canSendNotifications
                    )
                    if !steps.isEmpty {
                        Divider()
                        timeline(steps)
                    }
                }
            }
        }
    }

    private func selectedCalendars(_ items: [EKCalendar], ids: [String]?) -> [EKCalendar] {
        guard let ids else { return [] }
        return items.filter { ids.isEmpty || ids.contains($0.calendarIdentifier) }
    }

    private func sourceDescription(
        sources: MenuBarEventSources?, calendars: [EKCalendar], reminders: [EKCalendar]
    ) -> String {
        var lines: [String] = []
        if sources == nil {
            lines.append(L("Both views are off. Turn on Day or Overview to receive alerts."))
        } else if sources?.calendarIDs == nil {
            lines.append(L("Day excludes calendar events. Alerts won’t use Overview calendars."))
        } else if eventService.isAuthorized {
            if calendars.isEmpty {
                lines.append(L("The selected sources are unavailable. Choose a new source."))
            } else {
                lines.append(calendars.map(\.title).joined(separator: " · "))
                if preferences.showEvents && preferences.showUpcomingSection {
                    lines.append(L("Alerts use Day sources even when viewing Overview."))
                }
            }
        }
        if preferences.showUpcomingIndicator && !reminders.isEmpty {
            lines.append(LF("Menu bar also includes %d reminder lists.", reminders.count))
        }
        return lines.joined(separator: "\n")
    }

    private func timeline(_ steps: [EventAlertPreview.Step]) -> some View {
        HStack(spacing: 10) {
            Text(L("Example · Online meeting"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            ForEach(steps.indices, id: \.self) { index in
                if index > 0 {
                    Image(systemName: "arrow.right")
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                VStack(spacing: 3) {
                    Text(steps[index].time)
                        .font(.system(size: 14, weight: .semibold))
                        .monospacedDigit()
                    Text(steps[index].kind.title)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var menuBarSection: some View {
        GeneralSettingsSection(L("Menu bar indicator")) {
            GeneralSettingsRow(
                title: L("Show upcoming items"),
                description: L("Hollow dots mark upcoming items. Filled dots mark events in progress and reminders due now.")
            ) {
                Toggle(L("Show Upcoming Indicator"), isOn: Binding(
                    get: { preferences.showUpcomingIndicator }, set: store.setShowUpcomingIndicator
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityIdentifier("settings-alert-indicator")
            }
            if preferences.showUpcomingIndicator {
                Divider()
                GeneralSettingsRow(title: L("Show in advance")) {
                    Picker(L("Show in advance"), selection: Binding(
                        get: { preferences.upcomingReminderMinutes }, set: store.setUpcomingReminderMinutes
                    )) {
                        ForEach(EventAlertPreferences.leadTimes.filter { $0 > 0 }, id: \.self) { minutes in
                            Text("\(minutes) \(L("minutes"))").tag(minutes)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180, alignment: .trailing)
                    .accessibilityIdentifier("settings-alert-display-time")
                }
                Divider()
                GeneralSettingsRow(title: L("Display Style"), description: styleDescription) {
                    Picker(L("Display Style"), selection: Binding(
                        get: { preferences.upcomingDisplayStyle }, set: store.setUpcomingDisplayStyle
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
                    Divider()
                    switchRow(L("Highlight the first 3 minutes of an event"), isOn: Binding(
                        get: { preferences.emphasizeEventStart }, set: store.setEmphasizeEventStart
                    ), id: "settings-alert-emphasis")
                }
            }
        }
    }

    private var styleDescription: String {
        switch preferences.upcomingDisplayStyle {
        case .compact: L("The countdown appears in the last 5 minutes before an event.")
        case .title where preferences.hideMeetingTitles: L("Your privacy settings hide titles.")
        default: ""
        }
    }

    private var notificationSection: some View {
        GeneralSettingsSection(L("System Notifications")) {
            GeneralSettingsRow(
                title: L("Send event notifications"),
                description: L("Only timed events are included. Free, declined, and canceled events are skipped.")
            ) {
                Toggle(L("Send event notifications"), isOn: Binding(
                    get: { preferences.eventAlerts.enabled }, set: setNotificationsEnabled
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(requestingPermission || (permission == .denied && !preferences.eventAlerts.enabled))
                .accessibilityIdentifier("settings-alert-notifications")
            } detail: {
                if permission == .denied || permission == .unknown
                    || (preferences.eventAlerts.enabled && !permission.canSendNotifications) {
                    NotificationPermissionAction(
                        status: permission, requesting: requestingPermission,
                        request: { setNotificationsEnabled(true) }
                    )
                }
                if preferences.eventAlerts.enabled && permission.canSendNotifications && notifications.schedulingFailed {
                    Text(L("Some event notifications could not be scheduled. Calendar Pro will retry automatically."))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if preferences.eventAlerts.enabled {
                notificationOptions

                if permission.canSendNotifications {
                    Divider()
                    GeneralSettingsRow(
                        title: L("Test notifications"),
                        description: testResult ?? L("A test checks notification delivery only.")
                    ) {
                        Button(L("Send test notification"), action: sendTest)
                            .disabled(sendingTest)
                            .accessibilityIdentifier("settings-alert-test")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var notificationOptions: some View {
        Divider()
        GeneralSettingsRow(title: L("Notification time")) {
            Picker(L("Notification time"), selection: alerts.minutesBefore) {
                ForEach(EventAlertPreferences.leadTimes, id: \.self) { minutes in
                    Text(minutes == 0 ? L("At start time") : LF("%d minutes before", minutes)).tag(minutes)
                }
            }
            .labelsHidden()
            .frame(width: 180, alignment: .trailing)
            .accessibilityIdentifier("settings-alert-notification-time")
        }
        Divider()
        GeneralSettingsRow(title: L("Notify me about")) {
            Picker(L("Notify me about"), selection: alerts.meetingsOnly) {
                Text(L("All timed events")).tag(false)
                Text(L("Online meetings only")).tag(true)
            }
            .labelsHidden()
            .frame(width: 180, alignment: .trailing)
            .accessibilityIdentifier("settings-alert-scope")
        }
        if preferences.eventAlerts.minutesBefore > 0 {
            Divider()
            switchRow(L("Also notify at start time"), isOn: alerts.alsoAtStart, id: "settings-alert-at-start")
        }
        Divider()
        switchRow(L("Play Reminder Sound"), isOn: alerts.soundEnabled, id: "settings-alert-sound")
        Divider()
        switchRow(
            L("Skip notifications that match an existing calendar alarm"),
            isOn: alerts.skipExistingAlarms, id: "settings-alert-skip-duplicates"
        )
    }

    private func switchRow(_ title: String, isOn: Binding<Bool>, id: String) -> some View {
        GeneralSettingsRow(title: title) {
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityIdentifier(id)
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

/// Both alert types use the same system permission, but their preferences remain independent.
struct NotificationPermissionAction: View {
    let status: PomodoroNotificationAuthorizationStatus
    let requesting: Bool
    let request: () -> Void

    var body: some View {
        HStack {
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            if status == .denied {
                Button(L("Open System Settings")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            } else {
                Button(L("Request Notification Permission"), action: request)
                    .disabled(requesting)
            }
        }
    }

    private var message: String {
        switch status {
        case .denied: L("Notification Permission Denied")
        case .unknown: L("Notification Permission Unknown")
        default: L("Notification Permission Not Determined")
        }
    }
}
