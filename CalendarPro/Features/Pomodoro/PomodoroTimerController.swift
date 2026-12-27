import Combine
import EventKit
import Foundation

/// nil means the selected calendars couldn't be checked. An empty list means
/// that the query succeeded and there are no busy occurrences in the window.
struct PomodoroSchedule {
    let busy: [EventAlertID]?

    @MainActor
    static func events(
        at now: Date, through end: Date, service: EventService, settings: SettingsStore
    ) -> [EKEvent]? {
        service.checkAuthorizationStatus()
        guard service.isAuthorized,
              let sources = MenuBarEventSources(settings.menuBarPreferences, requireIndicator: false),
              let ids = sources.calendarIDs,
              service.calendars.contains(where: { ids.isEmpty || ids.contains($0.calendarIdentifier) })
        else { return nil }
        let calendar = CalendarItemDateResolver.snapshot(settings.displayCalendar)
        let minutes = max(0, Int(ceil(end.timeIntervalSince(now) / 60)))
        let days = MenuBarEventSources.queryDays(at: now, minutes: minutes, calendar: calendar)
        return sources.events(on: days, calendar: calendar, service: service).filter { event in
            blocks(event, at: now, through: end, calendar: calendar)
        }
    }

    static func blocks(_ event: EKEvent, at now: Date, through end: Date, calendar: Calendar) -> Bool {
        guard event.blocksTime, let start = event.startDate, let finish = event.endDate, finish > start else {
            return false
        }
        return CalendarItemDateResolver.eventDate(finish, event: event, calendar: calendar) > now
            && CalendarItemDateResolver.eventDate(start, event: event, calendar: calendar) <= end
    }

    @MainActor
    static func read(at now: Date, through end: Date, service: EventService, settings: SettingsStore) -> Self {
        let events = events(at: now, through: end, service: service, settings: settings)
        return Self(busy: events?.map { EventAlertID(event: $0, calendar: settings.displayCalendar) })
    }

    struct Limit: Equatable {
        let event: EventAlertID
        let deadline: Date
    }

    func limit(before end: Date, preparation: Int) -> Limit? {
        guard let event = busy?.min(by: { $0.start < $1.start }) else { return nil }
        let deadline = event.start.addingTimeInterval(-TimeInterval(preparation * 60))
        return deadline < end ? Limit(event: event, deadline: deadline) : nil
    }
}

@MainActor
final class PomodoroTimerController: ObservableObject {
    enum Phase: Equatable {
        case idle, focus, shortBreak, longBreak
    }

    enum IdleStatus: Equatable {
        case ready, waiting, completed(EventAlertID?)
    }

    enum BreakActionResult {
        case ignored, applied, needsReview
    }

    struct State: Equatable {
        var phase: Phase
        var remainingSeconds: Int
        var totalSeconds: Int
        var completedFocusCount: Int
        var isPaused: Bool
        var endDate: Date?
        var boundEvent: EventAlertID?
        var idleStatus: IdleStatus = .ready
        var needsSleepReview = false

        var isActive: Bool { phase != .idle }
        var endsAfterFocus: Bool { boundEvent != nil }
        var elapsed: Int { max(0, totalSeconds - remainingSeconds) }
        var progress: Double {
            guard totalSeconds > 0 else { return 0 }
            return min(1, Double(elapsed) / Double(totalSeconds))
        }

        static let idle = State(
            phase: .idle, remainingSeconds: 0, totalSeconds: 0, completedFocusCount: 0, isPaused: false
        )
    }

    /// The displayed decision is checked again on click. A stale suggestion
    /// must never become permission to start a different session.
    struct Plan: Equatable {
        let date: Date
        let end: Date
        let checked: Bool
        let limit: PomodoroSchedule.Limit?

        var canShorten: Bool {
            guard let limit else { return false }
            return limit.deadline.timeIntervalSince(date) >= 60
        }
    }

    nonisolated static let focusDuration = 25 * 60
    nonisolated static let shortBreakDuration = 5 * 60
    nonisolated static let longBreakDuration = 15 * 60
    nonisolated static let focusesBeforeLongBreak = 4

    @Published private(set) var state: State = .idle
    @Published private(set) var plan: Plan?
    @Published private(set) var temporaryMinutes: Int?
    @Published private(set) var reminderTitle: String?

    private let now: () -> Date
    private let startsTimer: Bool
    private let statsStore: PomodoroStatsStore?
    private let reminderService: PomodoroReminderServicing?
    private let reminderPreferences: () -> PomodoroReminderPreferences
    private let preferences: () -> PomodoroPreferences
    private let schedule: (Date, Date) -> PomodoroSchedule
    private var timerCancellable: AnyCancellable?
    @Published private var acceptedLimit: PomodoroSchedule.Limit?
    private var previouslyChecked = false
    private var pendingBreak: (id: UUID, phase: Phase, delivery: Task<Void, Never>)?
    private var sleeping = false

    init(
        now: @escaping () -> Date = Date.init,
        startsTimer: Bool = true,
        statsStore: PomodoroStatsStore? = nil,
        reminderService: PomodoroReminderServicing? = nil,
        reminderPreferences: @escaping () -> PomodoroReminderPreferences = { .default },
        preferences: @escaping () -> PomodoroPreferences = { .default },
        schedule: @escaping (Date, Date) -> PomodoroSchedule = { _, _ in .init(busy: nil) }
    ) {
        self.now = now
        self.startsTimer = startsTimer
        self.statsStore = statsStore
        self.reminderService = reminderService
        self.reminderPreferences = reminderPreferences
        self.preferences = preferences
        self.schedule = schedule
    }

    var focusMinutes: Int { temporaryMinutes ?? preferences().focusMinutes }

    func selectDuration(_ minutes: Int?) {
        guard state.phase == .idle else { return }
        temporaryMinutes = minutes.map { min(120, max(1, $0)) }
        refreshPlan()
    }

    private func makePlan(at date: Date) -> Plan {
        let end: Date
        if state.phase == .focus {
            let remainingEnd = date.addingTimeInterval(TimeInterval(state.remainingSeconds))
            end = state.isPaused && !state.endsAfterFocus ? remainingEnd : state.endDate ?? remainingEnd
        } else {
            end = date.addingTimeInterval(TimeInterval(focusMinutes * 60))
        }
        let preparation = preferences().preparationMinutes
        let events = schedule(date, end.addingTimeInterval(TimeInterval(preparation * 60)))
        let limit = events.limit(before: end, preparation: preparation)
        return Plan(date: date, end: end, checked: events.busy != nil, limit: limit)
    }

    func refreshPlan() {
        guard !sleeping, !state.needsSleepReview else { return }
        let date = now()
        if case .completed(let event) = state.idleStatus {
            if let event, schedule(date, event.start).busy?.contains(event) != true {
                state.idleStatus = .completed(nil)
            }
            return
        }
        let next = makePlan(at: date)
        if next.checked && (state.isActive || state.idleStatus == .waiting) { previouslyChecked = true }
        if let acceptedLimit, acceptedLimit != next.limit { self.acceptedLimit = nil }
        plan = next
    }

    var changedLimit: PomodoroSchedule.Limit? {
        guard state.phase == .focus, !state.isPaused, plan?.limit != acceptedLimit else { return nil }
        return plan?.limit
    }

    func keepCurrentEnd() { acceptedLimit = plan?.limit }

    func shortenRunningFocus(to limit: PomodoroSchedule.Limit) {
        guard state.phase == .focus, !state.isPaused, !sleeping else { return }
        refresh()
        guard state.phase == .focus else { return }
        refreshPlan()
        guard changedLimit == limit, let plan, plan.canShorten else { return }
        beginFocus(using: plan, shortened: true, resuming: true)
    }

    func startFromReminder(_ title: String) {
        guard !state.isActive else { return }
        dismissBreakReminder()
        if case .completed = state.idleStatus { state.idleStatus = .ready }
        reminderTitle = title
        temporaryMinutes = nil
        startFocus()
    }

    func clearReminder() {
        reminderTitle = nil
    }

    /// With no displayed plan (a reminder shortcut), a conflict requires a
    /// decision on the strip. Only an explicit override may cross the event.
    func startFocus(accepting shown: Plan? = nil, override: Bool = false) {
        guard !sleeping, !state.needsSleepReview else { return }
        let resuming = state.phase == .focus && state.isPaused
        guard resuming || state.phase == .idle else { return }
        let fresh = makePlan(at: now())
        plan = fresh
        if resuming && fresh.end <= fresh.date { return }
        if let shown {
            guard fresh.limit == shown.limit, fresh.checked == shown.checked else { return }
            if !resuming && abs(fresh.end.timeIntervalSince(fresh.date) - shown.end.timeIntervalSince(shown.date)) > 0.5 {
                return
            }
        } else if fresh.limit != nil || override {
            return
        }
        guard override || fresh.limit == nil || fresh.canShorten else { return }
        beginFocus(using: fresh, shortened: !override && fresh.limit != nil, resuming: resuming)
    }

    private func beginFocus(using plan: Plan, shortened: Bool, resuming: Bool) {
        let limit = shortened ? plan.limit : nil
        let end = limit?.deadline ?? plan.end
        let seconds = Int(ceil(end.timeIntervalSince(plan.date)))
        guard seconds > 0 else { return }
        dismissBreakReminder()
        let elapsed = resuming ? state.elapsed : 0
        let event = limit?.event ?? (resuming ? state.boundEvent : nil)
        previouslyChecked = plan.checked || (resuming && previouslyChecked)
        acceptedLimit = shortened ? nil : plan.limit
        state = State(
            phase: .focus, remainingSeconds: seconds, totalSeconds: elapsed + seconds,
            completedFocusCount: state.completedFocusCount, isPaused: false, endDate: end, boundEvent: event
        )
        self.plan = shortened ? nil : plan
        temporaryMinutes = nil
        if !resuming { statsStore?.recordFocusStarted() }
        startTimerIfNeeded()
    }

    func pause() {
        guard state.isActive, !state.isPaused, !sleeping else { return }
        let phase = state.phase
        refresh()
        guard state.phase == phase else { return }
        state.isPaused = true
        timerCancellable = nil
        refreshPlan()
    }

    func resume(accepting shown: Plan? = nil, override: Bool = false) {
        guard state.isActive, state.isPaused, !state.needsSleepReview else { return }
        if state.phase == .focus {
            startFocus(accepting: shown, override: override)
        } else {
            state.endDate = now().addingTimeInterval(TimeInterval(state.remainingSeconds))
            state.isPaused = false
            startTimerIfNeeded()
        }
    }

    func skip() {
        guard state.isActive, !state.needsSleepReview, !sleeping else { return }
        if state.phase == .focus {
            guard !state.endsAfterFocus else { return }
            statsStore?.recordFocusSkipped()
            startBreak(completed: false)
        } else {
            finishBreak(manual: true)
        }
    }

    func end() {
        if state.phase == .focus { statsStore?.recordFocusInterrupted() }
        stop()
        if preferences().isEnabled { refreshPlan() }
    }

    private func stop() {
        timerCancellable = nil
        dismissBreakReminder()
        state = .idle
        plan = nil
        acceptedLimit = nil
        previouslyChecked = false
        reminderTitle = nil
        temporaryMinutes = nil
    }

    func refresh() {
        guard !sleeping, state.isActive, !state.isPaused, let end = state.endDate else { return }
        let remaining = Int(ceil(end.timeIntervalSince(now())))
        if remaining > 0 {
            state.remainingSeconds = min(remaining, state.totalSeconds)
        } else if state.phase == .focus {
            completeFocus()
        } else {
            finishBreak(manual: false)
        }
    }

    private func completeFocus() {
        statsStore?.recordFocusCompleted(seconds: state.totalSeconds)
        if let event = state.boundEvent {
            let exists = schedule(now(), event.start).busy?.contains(event) == true
            stop()
            state.idleStatus = .completed(exists ? event : nil)
            notify(exists ? .shortFocusCompleted(event) : .focusStopped)
        } else {
            startBreak(completed: true)
        }
    }

    private func startBreak(completed: Bool) {
        let count = state.completedFocusCount + (completed ? 1 : 0)
        let long = count >= Self.focusesBeforeLongBreak
        let minutes = long ? preferences().longBreakMinutes : preferences().shortBreakMinutes
        beginBreak(phase: long ? .longBreak : .shortBreak, minutes: minutes, completedCount: long ? 0 : count)
        if completed { notify(.focusCompleted(nextPhase: state.phase, minutes: minutes)) }
    }

    private func beginBreak(phase: Phase, minutes: Int, completedCount: Int) {
        let seconds = minutes * 60
        state = State(
            phase: phase, remainingSeconds: seconds, totalSeconds: seconds, completedFocusCount: completedCount,
            isPaused: false, endDate: now().addingTimeInterval(TimeInterval(seconds))
        )
        reminderTitle = nil
        acceptedLimit = nil
        plan = nil
        startTimerIfNeeded()
    }

    private func finishBreak(manual: Bool, afterSleep: Bool = false) {
        timerCancellable = nil
        let next = makePlan(at: now())
        if !afterSleep && (manual || preferences().autoStartNextFocus) && startNextFocusIfAvailable(next) {
            if !manual { notify(.breakCompleted) }
            return
        }
        let phase = state.phase
        var waiting = State.idle
        waiting.completedFocusCount = state.completedFocusCount
        waiting.idleStatus = .waiting
        if next.checked { previouslyChecked = true }
        plan = next
        state = waiting
        if !manual {
            let id = UUID()
            if let delivery = notify(.breakWaiting(id)) {
                pendingBreak = (id, phase, delivery)
            }
        }
    }

    private func startNextFocusIfAvailable(_ next: Plan) -> Bool {
        guard next.limit == nil, !previouslyChecked || next.checked else { return false }
        beginFocus(using: next, shortened: false, resuming: false)
        return true
    }

    func handleBreakAction(_ action: PomodoroBreakAction, id: UUID) -> BreakActionResult {
        guard let pendingBreak, pendingBreak.id == id, state.idleStatus == .waiting,
              !sleeping, preferences().isEnabled, reminderPreferences().notificationsEnabled else { return .ignored }
        // Consume this specific notification once, even if a conflict needs review.
        dismissBreakReminder()
        switch action {
        case .startNextFocus:
            let next = makePlan(at: now())
            guard startNextFocusIfAvailable(next) else {
                plan = next
                return .needsReview
            }
        case .extendBreak:
            beginBreak(
                phase: pendingBreak.phase, minutes: PomodoroBreakAction.extensionMinutes,
                completedCount: state.completedFocusCount
            )
        }
        return .applied
    }

    func dismissBreakReminder() {
        guard let pendingBreak else { return }
        self.pendingBreak = nil
        pendingBreak.delivery.cancel()
        reminderService?.removeBreakReminder(pendingBreak.id)
    }

    func willSleep() {
        refresh()
        sleeping = true
        timerCancellable = nil
    }

    func didWake() {
        sleeping = false
        guard state.isActive, !state.isPaused, let end = state.endDate else {
            refreshPlan()
            return
        }
        let remaining = Int(ceil(end.timeIntervalSince(now())))
        if remaining <= 0 {
            if state.phase == .focus {
                state.isPaused = true
                state.needsSleepReview = true
            } else {
                finishBreak(manual: false, afterSleep: true)
            }
            return
        }
        // Sleep isn't focused work. Keep the deadline and credit only awake time.
        if state.phase == .focus { state.totalSeconds = state.elapsed + remaining }
        state.remainingSeconds = remaining
        refreshPlan()
        startTimerIfNeeded()
    }

    func confirmBeforeSleep() {
        guard state.needsSleepReview, state.elapsed > 0 else { return }
        statsStore?.recordFocusCompleted(seconds: state.elapsed)
        stop()
        state.idleStatus = .completed(nil)
    }

    @discardableResult
    private func notify(_ kind: PomodoroReminderKind) -> Task<Void, Never>? {
        guard let reminderService else { return nil }
        let preferences = reminderPreferences()
        return Task { @MainActor in
            guard !Task.isCancelled else { return }
            await reminderService.sendReminder(kind, preferences: preferences)
            // The system may finish adding a request after a manual start.
            if Task.isCancelled, case .breakWaiting(let id) = kind {
                reminderService.removeBreakReminder(id)
            }
        }
    }

    private func startTimerIfNeeded() {
        guard startsTimer, timerCancellable == nil else { return }
        timerCancellable = Timer.publish(every: 1, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
    }
}
