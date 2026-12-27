import SwiftUI

struct PomodoroStripView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.calendar) private var calendar
    @Environment(\.hideCalendarTitles) private var hideTitles
    @ObservedObject var timer: PomodoroTimerController
    let preferences: PomodoroPreferences
    @ObservedObject var stats: PomodoroStatsStore
    let isStatisticsPresented: Bool
    let onOpenStatistics: () -> Void
    let onShowEvent: (EventAlertID) -> Void

    @State private var editingDuration = false
    @State private var draftMinutes = 25

    private var state: PomodoroTimerController.State { timer.state }
    private var isBreak: Bool { state.phase == .shortBreak || state.phase == .longBreak }
    private var expired: Bool {
        guard state.endsAfterFocus, state.isPaused, let plan = timer.plan else { return false }
        return plan.end <= plan.date
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header
            if let title = timer.reminderTitle, !hideTitles {
                Label(title, systemImage: "checklist")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .help(title)
            }
            if state.isActive {
                GeometryReader { proxy in
                    Capsule()
                        .fill(accentColor.opacity(0.14))
                        .overlay(alignment: .leading) {
                            Capsule().fill(accentColor.opacity(0.82)).frame(width: proxy.size.width * state.progress)
                        }
                }
                .frame(height: 4)
                .accessibilityHidden(true)
            }
            if let limit = timer.changedLimit {
                changedSchedule(limit)
            }
            HStack(spacing: 7) {
                actions
            }
            .controlSize(.small)
            .labelStyle(.titleAndIcon)
            .buttonStyle(.bordered)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pomodoro-strip")
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: phaseIcon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accentColor)
                .frame(width: 30, height: 30)
                .background(accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                    if !state.isActive {
                        Spacer(minLength: 4)
                        statisticsButton
                    }
                }
                Text(detail)
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if state.isActive {
                Spacer(minLength: 0)
                let seconds = state.needsSleepReview ? state.elapsed : state.remainingSeconds
                Text(PomodoroMenuBarFormatter.timeText(seconds: seconds))
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accentColor)
                    .fixedSize()
                    .accessibilityLabel(state.needsSleepReview
                        ? LF("Focused for %d min %d sec", seconds / 60, seconds % 60)
                        : PomodoroMenuBarFormatter.accessibilityText(for: state) ?? "")
            }
        }
    }

    private var statisticsButton: some View {
        let today = stats.summary(forRecentDays: 1)
        let label = today.completedFocusCount == 0 ? L("View statistics") : LF("Today · %d min", today.completedFocusMinutes)
        return Button(action: onOpenStatistics) {
            HStack(spacing: 3) {
                Text(label)
                Image(systemName: "chevron.right").imageScale(.small)
            }
            .font(.system(size: 11.5, weight: .medium))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .help(L("Statistics"))
        .accessibilityLabel(L("Statistics") + " · " + label)
        .accessibilityValue(isStatisticsPresented ? L("Expanded") : L("Collapsed"))
        .accessibilityIdentifier("pomodoro-statistics-toggle")
    }

    @ViewBuilder
    private var actions: some View {
        if state.needsSleepReview {
            Button(L("Save focus time"), action: timer.confirmBeforeSleep)
                .buttonStyle(.borderedProminent)
                .disabled(state.elapsed == 0)
            Button(L("Mark interrupted"), action: timer.end)
        } else if expired {
            Button(L("End session"), action: timer.end)
        } else if case .completed(let event) = state.idleStatus {
            if let event {
                showEventButton(event)
                Button(L("Dismiss"), action: timer.end).buttonStyle(.borderless)
            } else {
                Button(L("Done"), action: timer.end).buttonStyle(.borderedProminent)
            }
        } else if isBreak {
            Button(L("Start next focus"), action: timer.skip)
                .buttonStyle(.borderedProminent)
            Button(state.isPaused ? L("Resume") : L("Pause")) {
                if state.isPaused { timer.resume() } else { timer.pause() }
            }
            moreMenu
        } else if state.phase == .focus && !state.isPaused {
            Button(action: timer.pause) {
                Label(L("Pause"), systemImage: "pause.fill")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("pomodoro-pause")
            moreMenu
        } else if let plan = timer.plan {
            launchActions(plan)
        } else {
            ProgressView().controlSize(.small)
        }
    }

    @ViewBuilder
    private func launchActions(_ plan: PomodoroTimerController.Plan) -> some View {
        let resuming = state.isPaused
        if let limit = plan.limit, !plan.canShorten {
            showEventButton(limit.event)
        } else {
            let label = plan.limit.map {
                LF(resuming ? "Resume until %@" : "Focus until %@", clock($0.deadline))
            } ?? (resuming ? L("Resume") : LF("Focus for %d min", timer.focusMinutes))
            Button {
                timer.startFocus(accepting: plan)
            } label: {
                Label(label, systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier(resuming ? "pomodoro-resume" : "pomodoro-start")
        }
        if plan.limit != nil {
            let minutes = resuming ? Int(ceil(Double(state.remainingSeconds) / 60)) : timer.focusMinutes
            let choice = state.endsAfterFocus ? LF("Keep %@ end", clock(plan.end)) : LF("Keep %d min", minutes)
            Button(choice) {
                timer.startFocus(accepting: plan, override: true)
            }
            .help(L("Ignore this conflict for this session only"))
            .accessibilityIdentifier("pomodoro-override")
        }
        if resuming {
            moreMenu
        } else {
            Spacer(minLength: 0)
            if timer.reminderTitle != nil || state.idleStatus == .waiting {
                Menu {
                    Button(L("Change duration for this session"), action: editDuration)
                    if timer.reminderTitle != nil {
                        Button(L("Cancel"), action: timer.clearReminder)
                    }
                    if state.idleStatus == .waiting {
                        Button(L("End cycle"), action: timer.end)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 15)).frame(width: 24, height: 22)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(L("More actions"))
                .popover(isPresented: $editingDuration) { durationEditor }
            } else {
                Button(action: editDuration) {
                    Image(systemName: "timer").font(.system(size: 14)).frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .help(L("Change duration for this session"))
                .accessibilityLabel(L("Change duration for this session"))
                .accessibilityIdentifier("pomodoro-duration")
                .popover(isPresented: $editingDuration) { durationEditor }
            }
        }
    }

    private func showEventButton(_ event: EventAlertID) -> some View {
        Button(L("View event")) { onShowEvent(event) }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("pomodoro-view-event")
    }

    private var moreMenu: some View {
        let phase = state.phase
        let deadline = state.endDate
        return Group {
            Spacer(minLength: 0)
            Menu {
                Button(L("View statistics"), action: onOpenStatistics)
                Divider()
                if state.phase == .focus && !state.endsAfterFocus {
                    Button(L("Take a break now (skip this focus)")) {
                        if state.phase == phase && state.endDate == deadline { timer.skip() }
                    }
                }
                Button(isBreak ? L("End cycle") : L("End session (mark interrupted)")) {
                    if state.phase == phase && state.endDate == deadline { timer.end() }
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 15)).frame(width: 24, height: 22)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(L("More actions"))
            .accessibilityIdentifier("pomodoro-more")
        }
    }

    private func editDuration() {
        draftMinutes = timer.focusMinutes
        editingDuration = true
    }

    private var durationEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Duration for this session")).font(.headline)
            HStack {
                ForEach([15, 25, 45], id: \.self) { minutes in
                    Button(LF("%d min", minutes)) { applyDuration(minutes) }
                        .accessibilityIdentifier("pomodoro-duration-\(minutes)")
                }
            }
            Stepper(LF("%d min", draftMinutes), value: $draftMinutes, in: 1...120)
                .monospacedDigit()
            HStack {
                Button(L("Use default")) { applyDuration(nil) }
                Spacer()
                Button(L("Apply")) { applyDuration(draftMinutes) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(width: 210)
        .padding(14)
    }

    private func applyDuration(_ minutes: Int?) {
        timer.selectDuration(minutes)
        editingDuration = false
    }

    private func changedSchedule(_ limit: PomodoroSchedule.Limit) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(LF("Schedule changed · Event at %@", clock(limit.event.start)))
                .font(.system(size: 12, weight: .medium))
            HStack {
                if timer.plan?.canShorten == true {
                    Button(LF("Finish at %@", clock(limit.deadline))) { timer.shortenRunningFocus(to: limit) }
                } else {
                    showEventButton(limit.event)
                }
                Button(L("Keep current timer"), action: timer.keepCurrentEnd)
            }
            .controlSize(.small)
        }
    }

    private func clock(_ date: Date) -> String {
        String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
    }

    private var title: String {
        if state.needsSleepReview { return L("Timer ended during sleep") }
        if expired { return L("Time to prepare") }
        if state.isPaused {
            switch state.phase {
            case .shortBreak: return L("Short break paused")
            case .longBreak: return L("Long break paused")
            default: return L("Focus paused")
            }
        }
        switch state.phase {
        case .idle:
            switch state.idleStatus {
            case .waiting: return L("Break finished")
            case .completed: return L("Focus complete")
            case .ready: return L("Pomodoro")
            }
        case .focus: return L("Focusing")
        case .shortBreak: return L("Short Break")
        case .longBreak: return L("Long Break")
        }
    }

    private var detail: String {
        if state.needsSleepReview { return L("Confirm time before sleep") }
        if expired { return L("Paused past the scheduled end") }
        if case .completed(let event) = state.idleStatus {
            return event.map { LF("Event at %@ · Timer stopped", clock($0.start)) } ?? L("The timer has stopped.")
        }
        if isBreak {
            return preferences.autoStartNextFocus
                ? L("Next focus starts if time permits") : L("Confirm to start after the break")
        }
        if state.phase == .focus, !state.isPaused, let end = state.endDate {
            return state.endsAfterFocus
                ? LF("Stops at %@ · No repeat", clock(end))
                : LF("Round %d of 4", state.completedFocusCount + 1) + " · " + LF("Ends at %@", clock(end))
        }
        guard let plan = timer.plan else { return L("Pomodoro") }
        if let limit = plan.limit {
            if limit.event.start <= plan.date { return L("An event is already in progress.") }
            let event = clock(limit.event.start)
            if state.isPaused && plan.canShorten {
                let minutes = Int(limit.deadline.timeIntervalSince(plan.date) / 60)
                return LF("%@ event · %d min available", event, minutes)
            }
            if !plan.canShorten { return LF("Event at %@ · Time to prepare", event) }
            return LF("Event at %@ · %d min to prepare", event, preferences.preparationMinutes)
        }
        let end = clock(plan.end)
        if state.endsAfterFocus { return LF("Stops at %@ · No repeat", end) }
        if !plan.checked { return LF("Ends at %@ · Calendar not checked", end) }
        let long = state.completedFocusCount + 1 == PomodoroTimerController.focusesBeforeLongBreak
        return LF("Ends at %@ · %d min break", end, long ? preferences.longBreakMinutes : preferences.shortBreakMinutes)
    }

    private var phaseIcon: String {
        if state.isPaused { return "pause.fill" }
        if case .completed = state.idleStatus { return "checkmark" }
        if isBreak || state.idleStatus == .waiting { return "leaf.fill" }
        return state.phase == .focus ? "flame.fill" : "timer"
    }

    private var accentColor: Color {
        if state.isPaused { return .secondary }
        if isBreak || state.idleStatus == .waiting { return Color(red: 0.06, green: 0.52, blue: 0.40) }
        return Color(red: 0.86, green: 0.31, blue: 0.22)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: PopoverSurfaceMetrics.cornerRadius, style: .continuous)
            .fill(PopoverSurfaceMetrics.floatingPanelBaseFill(for: colorScheme))
            .overlay {
                RoundedRectangle(cornerRadius: PopoverSurfaceMetrics.cornerRadius, style: .continuous)
                    .fill(PopoverSurfaceMetrics.floatingPanelTintOverlay(accent: accentColor, for: colorScheme))
            }
            .overlay {
                RoundedRectangle(cornerRadius: PopoverSurfaceMetrics.cornerRadius, style: .continuous)
                    .stroke(PopoverSurfaceMetrics.floatingPanelBorderColor(for: colorScheme), lineWidth: 1)
            }
    }
}

struct PomodoroStatisticsPanelView: View {
    @Environment(\.colorScheme) private var colorScheme

    let todaySummary: PomodoroStatsSummary
    let sevenDaySummary: PomodoroStatsSummary
    let onClose: () -> Void

    private let accentColor = Color(red: 0.86, green: 0.31, blue: 0.22)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            todaySection
            rhythmSection
            Spacer(minLength: 0)
        }
        .padding(16)
        .themePanelBackground { panelBackground }
        .accessibilityIdentifier("pomodoro-statistics-panel")
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "chart.bar.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accentColor)
                .frame(width: 28, height: 28)
                .background(accentColor.opacity(colorScheme == .dark ? 0.2 : 0.12), in: Circle())

            VStack(alignment: .leading, spacing: 1) {
                Text(L("Statistics"))
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                Text(L("Pomodoro"))
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                    .themeControlGlass(interactive: true, in: Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(L("Close"))
            .accessibilityLabel(L("Close"))
        }
    }

    private var todaySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L("Today"))

            HStack(spacing: 8) {
                metricCard(
                    title: L("Focus Minutes"),
                    value: "\(todaySummary.completedFocusMinutes)",
                    icon: "clock.fill"
                )
                metricCard(
                    title: L("Completed Pomodoros"),
                    value: "\(todaySummary.completedFocusCount)",
                    icon: "checkmark.circle.fill"
                )
            }
        }
    }

    private var rhythmSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L("Focus minutes · Last 7 days"))

            VStack(alignment: .leading, spacing: 10) {
                PomodoroBarChart(summary: sevenDaySummary, compact: true, barColor: accentColor)

                Divider()

                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(sevenDaySummary.completedFocusCount)")
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text(L("Completed Pomodoros"))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(sevenDaySummary.completionRate.map { "\(Int(round($0 * 100)))%" } ?? "—")
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text(L("Completion Rate"))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(10)
            .background(cardBackground)
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary)
    }

    private func metricCard(title: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(accentColor)
            Text(value)
                .font(.system(size: 24, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Text(title)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(9)
        .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
        .background(cardBackground)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.04))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(PopoverSurfaceMetrics.floatingPanelBorderColor(for: colorScheme), lineWidth: 1)
            }
    }

    private var panelBackground: some View {
        Rectangle()
            .fill(PopoverSurfaceMetrics.floatingPanelBaseFill(for: colorScheme))
            .overlay {
                LinearGradient(
                    colors: [accentColor.opacity(colorScheme == .dark ? 0.08 : 0.04), .clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
    }
}

struct PomodoroBarChart: View {
    let summary: PomodoroStatsSummary
    var compact = false
    var barColor = Color.accentColor

    var body: some View {
        let maxSeconds = max(1, summary.days.map(\.completedFocusSeconds).max() ?? 1)
        let height: CGFloat = compact ? 38 : 72
        HStack(alignment: .bottom, spacing: compact ? 5 : 8) {
            ForEach(summary.days) { day in
                let date = String(day.dayKey.suffix(compact ? 2 : 5)).replacingOccurrences(of: "-", with: "/")
                VStack(spacing: compact ? 4 : 6) {
                    Text(String(day.completedFocusMinutes))
                        .font(.system(size: compact ? 10 : 12).monospacedDigit())
                    ZStack(alignment: .bottom) {
                        Capsule().fill(Color.secondary.opacity(0.14))
                        Capsule()
                            .fill(barColor)
                            .frame(height: CGFloat(day.completedFocusSeconds) / CGFloat(maxSeconds) * height)
                    }
                    .frame(width: compact ? 9 : 18, height: height)
                    Text(date)
                        .font(.system(size: compact ? 10 : 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(LF("%@ · %d min of focus", day.dayKey, day.completedFocusMinutes))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(LF("Last 7 days · %d min of focus · %d sessions", summary.completedFocusMinutes, summary.completedFocusCount))
    }
}
