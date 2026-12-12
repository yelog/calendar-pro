import Combine
import EventKit
import Foundation

struct PomodoroScheduleConflict: Equatable {
    let minutesUntilStart: Int
    let suggestedMinutes: Int?

    static func find(
        in events: [EKEvent],
        at now: Date,
        calendar: Calendar,
        focusMinutes: Int
    ) -> Self? {
        let end = now.addingTimeInterval(TimeInterval(focusMinutes) * 60)
        let starts = events.compactMap { event -> Date? in
            guard !event.isAllDay, !event.isCanceled, event.availability != .free,
                  event.attendees?.contains(where: {
                      $0.isCurrentUser && $0.participantStatus == .declined
                  }) != true else { return nil }
            let start = CalendarItemDateResolver.eventDate(event.startDate, event: event, calendar: calendar)
            let finish = CalendarItemDateResolver.eventDate(event.endDate, event: event, calendar: calendar)
            return start < end && finish > now ? start : nil
        }
        guard let first = starts.min() else { return nil }
        let minutes = max(0, first.timeIntervalSince(now) / 60)
        let available = Int(minutes) - 5
        return Self(minutesUntilStart: Int(ceil(minutes)), suggestedMinutes: available > 0 ? available : nil)
    }
}

@MainActor
final class PomodoroTimerController: ObservableObject {
    enum Phase: Equatable {
        case idle
        case focus
        case shortBreak
        case longBreak
    }

    struct State: Equatable {
        var phase: Phase
        var remainingSeconds: Int
        var totalSeconds: Int
        var completedFocusCount: Int
        var isPaused: Bool
        var endsAfterFocus = false

        var isActive: Bool {
            phase != .idle
        }

        var progress: Double {
            guard totalSeconds > 0 else { return 0 }
            let elapsed = max(0, totalSeconds - remainingSeconds)
            return min(1, Double(elapsed) / Double(totalSeconds))
        }

        static let idle = State(
            phase: .idle,
            remainingSeconds: 0,
            totalSeconds: 0,
            completedFocusCount: 0,
            isPaused: false
        )
    }

    nonisolated static let focusDuration = 25 * 60
    nonisolated static let shortBreakDuration = 5 * 60
    nonisolated static let longBreakDuration = 15 * 60
    nonisolated static let focusesBeforeLongBreak = 4

    @Published private(set) var state: State = .idle

    private enum TransitionReason {
        case naturalCompletion
        case skip
    }

    private let now: () -> Date
    private let startsTimer: Bool
    private let statsStore: PomodoroStatsStore?
    private let reminderService: PomodoroReminderServicing?
    private let reminderPreferences: () -> PomodoroReminderPreferences
    private let preferences: () -> PomodoroPreferences
    private var endDate: Date?
    private var timerCancellable: AnyCancellable?

    init(
        now: @escaping () -> Date = Date.init,
        startsTimer: Bool = true,
        statsStore: PomodoroStatsStore? = nil,
        reminderService: PomodoroReminderServicing? = nil,
        reminderPreferences: @escaping () -> PomodoroReminderPreferences = { .default },
        preferences: @escaping () -> PomodoroPreferences = { .default }
    ) {
        self.now = now
        self.startsTimer = startsTimer
        self.statsStore = statsStore
        self.reminderService = reminderService
        self.reminderPreferences = reminderPreferences
        self.preferences = preferences
    }

    func startCheckingSchedule(
        confirmedMinutes: Int?,
        eventService: EventService,
        settings: SettingsStore
    ) -> PomodoroScheduleConflict? {
        guard state.phase == .idle else { return nil }
        let focusMinutes = preferences().focusMinutes
        let date = now()
        if confirmedMinutes != focusMinutes, eventService.isAuthorized,
           let sources = MenuBarEventSources(settings.menuBarPreferences, requireIndicator: false) {
            let calendar = CalendarItemDateResolver.snapshot(settings.displayCalendar)
            let days = MenuBarEventSources.queryDays(at: date, minutes: focusMinutes, calendar: calendar)
            let events = sources.events(on: days, calendar: calendar, service: eventService)
            if let conflict = PomodoroScheduleConflict.find(
                in: events, at: date, calendar: calendar, focusMinutes: focusMinutes
            ) {
                // A prompt left open may no longer leave time for the proposed session.
                guard let confirmedMinutes, let available = conflict.suggestedMinutes,
                      confirmedMinutes <= available else { return conflict }
            }
        }
        startFocus(untilMeetingMinutes: confirmedMinutes == focusMinutes ? nil : confirmedMinutes)
        return nil
    }

    func startFocus(untilMeetingMinutes: Int? = nil) {
        let minutes = untilMeetingMinutes ?? preferences().focusMinutes
        begin(
            .focus, duration: minutes * 60, completedFocusCount: state.completedFocusCount,
            endsAfterFocus: untilMeetingMinutes != nil
        )
    }

    func pause() {
        guard state.isActive, !state.isPaused else { return }
        refresh(advancesStage: false)
        state.isPaused = true
        endDate = nil
        stopTimerIfNeeded()
    }

    func resume() {
        guard state.isActive, state.isPaused else { return }
        endDate = now().addingTimeInterval(TimeInterval(state.remainingSeconds))
        state.isPaused = false
        startTimerIfNeeded()
    }

    func skip() {
        guard state.isActive else { return }
        advanceFromCurrentPhase(reason: .skip)
    }

    func end() {
        if state.phase == .focus {
            statsStore?.recordFocusInterrupted()
        }
        state = .idle
        endDate = nil
        stopTimerIfNeeded()
    }

    func refresh() {
        refresh(advancesStage: true)
    }

    private func refresh(advancesStage: Bool) {
        guard state.isActive, !state.isPaused, let endDate else { return }
        let remaining = Int(ceil(endDate.timeIntervalSince(now())))

        if remaining > 0 {
            state.remainingSeconds = min(remaining, state.totalSeconds)
            return
        }

        state.remainingSeconds = 0
        if advancesStage {
            advanceFromCurrentPhase(reason: .naturalCompletion)
        }
    }

    private func advanceFromCurrentPhase(reason: TransitionReason) {
        switch state.phase {
        case .idle:
            end()
        case .focus:
            switch reason {
            case .naturalCompletion:
                statsStore?.recordFocusCompleted(minutes: state.totalSeconds / 60)
            case .skip:
                statsStore?.recordFocusSkipped()
            }

            if state.endsAfterFocus {
                // A normal automatic cycle would start another focus during the meeting.
                state = .idle
                endDate = nil
                stopTimerIfNeeded()
                sendReminderIfNeeded(.focusCompleted(nextPhase: .idle, minutes: 0), reason: reason)
                return
            }

            let completed = state.completedFocusCount + 1
            if completed >= Self.focusesBeforeLongBreak {
                let minutes = preferences().longBreakMinutes
                begin(.longBreak, duration: minutes * 60, completedFocusCount: 0)
                sendReminderIfNeeded(.focusCompleted(nextPhase: .longBreak, minutes: minutes), reason: reason)
            } else {
                let minutes = preferences().shortBreakMinutes
                begin(.shortBreak, duration: minutes * 60, completedFocusCount: completed)
                sendReminderIfNeeded(.focusCompleted(nextPhase: .shortBreak, minutes: minutes), reason: reason)
            }
        case .shortBreak, .longBreak:
            startFocus()
            sendReminderIfNeeded(.breakCompleted, reason: reason)
        }
    }

    private func sendReminderIfNeeded(_ kind: PomodoroReminderKind, reason: TransitionReason) {
        guard reason == .naturalCompletion, let reminderService else { return }
        let preferences = reminderPreferences()
        Task { @MainActor in
            await reminderService.sendReminder(kind, preferences: preferences)
        }
    }

    private func begin(_ phase: Phase, duration: Int, completedFocusCount: Int, endsAfterFocus: Bool = false) {
        state = State(
            phase: phase,
            remainingSeconds: duration,
            totalSeconds: duration,
            completedFocusCount: completedFocusCount,
            isPaused: false,
            endsAfterFocus: endsAfterFocus
        )
        if phase == .focus {
            statsStore?.recordFocusStarted()
        }
        endDate = now().addingTimeInterval(TimeInterval(duration))
        startTimerIfNeeded()
    }

    private func startTimerIfNeeded() {
        guard startsTimer else { return }
        guard timerCancellable == nil else { return }

        timerCancellable = Timer.publish(every: 1, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.refresh()
                }
            }
    }

    private func stopTimerIfNeeded() {
        timerCancellable?.cancel()
        timerCancellable = nil
    }
}
