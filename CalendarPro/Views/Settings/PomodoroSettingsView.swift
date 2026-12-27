import AppKit
import SwiftUI

struct PomodoroSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var statsStore: PomodoroStatsStore
    @EnvironmentObject private var navigation: SettingsNavigation
    let reminderService: PomodoroReminderServicing

    @State private var notificationStatus: PomodoroNotificationAuthorizationStatus = .notDetermined
    @State private var requestingPermission = false
    @State private var confirmingStop = false
    @State private var showStatistics = false

    init(
        store: SettingsStore,
        statsStore: PomodoroStatsStore,
        reminderService: PomodoroReminderServicing = PomodoroReminderService()
    ) {
        self.store = store
        self.statsStore = statsStore
        self.reminderService = reminderService
    }

    private var preferences: PomodoroPreferences { store.pomodoroPreferences }
    private var todaySummary: PomodoroStatsSummary { statsStore.summary(forRecentDays: 1) }
    private var sevenDaySummary: PomodoroStatsSummary { statsStore.summary(forRecentDays: 7) }
    private var thirtyDaySummary: PomodoroStatsSummary { statsStore.summary(forRecentDays: 30) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                timerSection.settingsTarget("timer")
                durationSection.settingsTarget("durations")
                reminderSection.settingsTarget("phaseAlerts")
                statisticsSection.settingsTarget("statistics")
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .task { await refreshNotificationStatus() }
        .task(id: navigation.destination.id) {
            if navigation.destination.target == "statistics" { showStatistics = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshNotificationStatus() }
        }
        .onChange(of: navigation.pomodoroPhase) {
            // The original decision no longer applies once the timer advances to another phase.
            confirmingStop = false
        }
        .alert(L("End this timer and turn off Pomodoro?"), isPresented: $confirmingStop) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("End and turn off"), role: .destructive) { store.setPomodoroEnabled(false) }
        } message: {
            Text(navigation.pomodoroPhase == .focus
                 ? L("This focus session will count as interrupted. The panel and menu bar timers will stop.")
                 : L("This break will end. The panel and menu bar timers will stop."))
        }
    }

    private var timerSection: some View {
        GeneralSettingsSection(L("Timer")) {
            GeneralSettingsRow(
                title: L("Enable Pomodoro Timer"), description: L("Enable Pomodoro Timer Description")
            ) {
                Toggle(L("Enable Pomodoro Timer"), isOn: Binding(
                    get: { preferences.isEnabled },
                    set: { enabled in
                        if !enabled && navigation.pomodoroPhase != .idle {
                            confirmingStop = true
                        } else {
                            store.setPomodoroEnabled(enabled)
                        }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityIdentifier("settings-pomodoro-enabled")
            }
            Divider()
            GeneralSettingsRow(title: L("Menu Bar Style")) {
                Button {
                    navigation.open(.menuBar, target: "menuExtras", from: "timer")
                } label: {
                    HStack(spacing: 4) {
                        Text(menuBarStyle)
                        Image(systemName: "chevron.right").imageScale(.small)
                    }
                }
                .buttonStyle(.link)
                .accessibilityIdentifier("settings-pomodoro-menu-style")
            }
        }
    }

    private var menuBarStyle: String {
        switch preferences.menuBarStyle {
        case .countdown: L("Countdown")
        case .progress: L("Progress")
        case .pie: L("Pie")
        }
    }

    private var durationSection: some View {
        GeneralSettingsSection(L("Timer Durations")) {
            durationRow(
                .focus, title: L("Focus Duration"), minutes: \.focusMinutes,
                description: L("Changes apply to the next session. Starting or resuming checks your enabled calendars.")
            )
            Divider()
            durationRow(.shortBreak, title: L("Short Break"), minutes: \.shortBreakMinutes)
            Divider()
            durationRow(
                .longBreak, title: L("Long Break"), minutes: \.longBreakMinutes,
                description: L("A long break follows four completed regular sessions. Skipped sessions don't count.")
            )
            Divider()
            durationRow(
                .preparation, title: L("Preparation before events"), minutes: \.preparationMinutes,
                description: L("Leave this much time before the next busy event. Set to 0 to finish at its start.")
            )
            Divider()
            GeneralSettingsRow(
                title: L("Auto-start the next focus session"),
                description: L("After a break, wait for confirmation if the next session conflicts with an event.")
            ) {
                Toggle(L("Auto-start the next focus session"), isOn: Binding(
                    get: { preferences.autoStartNextFocus },
                    set: store.setPomodoroAutoStartNextFocus
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityIdentifier("settings-pomodoro-autostart")
            }
        }
    }

    private func durationRow(
        _ kind: PomodoroDuration,
        title: String,
        minutes: KeyPath<PomodoroPreferences, Int>,
        description: String = ""
    ) -> some View {
        let binding = Binding(
            get: { preferences[keyPath: minutes] },
            set: { store.setPomodoroDuration($0, for: kind) }
        )
        let range = LF("%d–%d minutes", kind.range.lowerBound, kind.range.upperBound)
        return GeneralSettingsRow(title: title, description: description) {
            HStack(spacing: 8) {
                TextField(title, value: binding, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 58)
                    .accessibilityHint(range)
                Text(L("minutes"))
                Stepper(title, value: binding, in: kind.range)
                    .labelsHidden()
                    .accessibilityValue("\(binding.wrappedValue) \(L("minutes"))")
            }
            .help(range)
        }
    }

    private var reminderSection: some View {
        GeneralSettingsSection(L("Phase End Reminders")) {
            GeneralSettingsRow(
                title: L("Send System Notifications"),
                description: preferences.isEnabled
                    ? L("Send System Notifications Description") : L("Turn on Pomodoro to edit phase reminders.")
            ) {
                Toggle(L("Send System Notifications"), isOn: notificationBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(!preferences.isEnabled || requestingPermission
                              || (notificationStatus == .denied && !preferences.reminders.notificationsEnabled))
            } detail: {
                if preferences.isEnabled && (notificationStatus == .denied
                    || (preferences.reminders.notificationsEnabled && !notificationStatus.canSendNotifications)) {
                    NotificationPermissionAction(
                        status: notificationStatus, requesting: requestingPermission,
                        request: requestNotificationPermission
                    )
                }
            }
            Divider()
            GeneralSettingsRow(
                title: L("Play Reminder Sound"), description: L("Play Reminder Sound Description")
            ) {
                Toggle(L("Play Reminder Sound"), isOn: Binding(
                    get: { preferences.reminders.soundEnabled }, set: store.setPomodoroSoundEnabled
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(!preferences.isEnabled)
            }
        }
    }

    private var notificationBinding: Binding<Bool> {
        Binding(
            get: { preferences.reminders.notificationsEnabled },
            set: { enabled in
                if enabled && !notificationStatus.canSendNotifications {
                    requestNotificationPermission()
                } else {
                    store.setPomodoroNotificationsEnabled(enabled)
                }
            }
        )
    }

    private func refreshNotificationStatus() async {
        notificationStatus = await reminderService.authorizationStatus()
    }

    private func requestNotificationPermission() {
        requestingPermission = true
        Task {
            defer { requestingPermission = false }
            _ = await reminderService.requestAuthorization()
            await refreshNotificationStatus()
            if notificationStatus.canSendNotifications {
                store.setPomodoroNotificationsEnabled(true)
            }
        }
    }

    private var statisticsSection: some View {
        GeneralSettingsSection(L("Statistics")) {
            GeneralSettingsRow(
                title: LF("Today · %d focus sessions completed", todaySummary.completedFocusCount),
                description: LF("Total focus time · %d min", todaySummary.completedFocusMinutes)
            ) {
                Button(showStatistics ? L("Collapse") : L("View statistics")) {
                    showStatistics.toggle()
                }
                .buttonStyle(.link)
                .accessibilityIdentifier("settings-pomodoro-stats")
            } detail: {
                if showStatistics {
                    Divider()
                    sevenDayRhythm
                    thirtyDayTrend
                    completionQuality
                }
            }
        }
    }

    private var sevenDayRhythm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Focus minutes · Last 7 days"))
                .font(.system(size: 13, weight: .semibold))

            PomodoroBarChart(summary: sevenDaySummary)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.primary.opacity(0.035))
                )
        }
    }

    private var thirtyDayTrend: some View {
        HStack(spacing: 12) {
            PomodoroStatCard(
                title: L("30-Day Focus"),
                value: "\(thirtyDaySummary.completedFocusMinutes)",
                detail: L("minutes")
            )
            PomodoroStatCard(
                title: L("Daily Average"),
                value: String(format: "%.0f", thirtyDaySummary.averageFocusMinutesPerDay),
                detail: L("minutes")
            )
            PomodoroStatCard(
                title: L("Best Day"),
                value: "\(thirtyDaySummary.bestDay?.completedFocusMinutes ?? 0)",
                detail: L("minutes")
            )
        }
    }

    private var completionQuality: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Completion · Last 30 days"))
                .font(.system(size: 13, weight: .semibold))

            HStack(spacing: 12) {
                PomodoroQualityMeter(
                    title: L("Completion Rate"),
                    value: thirtyDaySummary.completionRate,
                    color: .green
                )
                PomodoroQualityMeter(
                    title: L("Incomplete Rate"),
                    value: thirtyDaySummary.incompleteRate,
                    color: .red
                )
            }
            Text(L("Only finished sessions count. Skipped and interrupted sessions are incomplete."))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct PomodoroStatCard: View {
    let title: String
    let value: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 24, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Text(detail)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
    }
}

private struct PomodoroQualityMeter: View {
    let title: String
    let value: Double?
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(value.map { "\(Int(round($0 * 100)))%" } ?? "—")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.gray.opacity(0.16))
                    Capsule()
                        .fill(color.opacity(0.68))
                        .frame(width: proxy.size.width * min(1, max(0, value ?? 0)))
                }
            }
            .frame(height: 7)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
    }
}
