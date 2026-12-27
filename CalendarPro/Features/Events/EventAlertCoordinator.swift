import AppKit
import Combine
import EventKit

/// Decisions belong to an occurrence, never to a whole recurring series. Store only
/// identifiers and start times so a relaunch can't restore a cancelled reminder.
struct EventAlertChoices: Codable, Equatable {
    private(set) var reminders = Set<EventAlertID>()
    private(set) var skippedStarts = Set<EventAlertID>()
    private(set) var joined = Set<EventAlertID>()

    mutating func setReminder(_ enabled: Bool, for id: EventAlertID) {
        guard !joined.contains(id) else { return }
        if enabled {
            skippedStarts.remove(id)
            reminders.insert(id)
        } else {
            reminders.remove(id)
            skippedStarts.insert(id)
        }
    }

    mutating func markJoined(_ id: EventAlertID) {
        reminders.remove(id)
        skippedStarts.remove(id)
        joined.insert(id)
    }

    mutating func prune(at now: Date, active: Set<EventAlertID> = []) {
        reminders = reminders.filter { $0.start > now }
        skippedStarts = skippedStarts.filter { $0.start > now }
        joined = joined.filter { $0.start > now || active.contains($0) }
    }
}

extension EventNotification {
    /// Recheck the actual occurrence after a Calendar edit, including when a
    /// notification outlives the original event or a series reuses its link.
    func currentEvents(
        from events: [EKEvent], at now: Date, calendar: Calendar,
        preferences: MenuBarPreferences, joined: Set<EventAlertID>
    ) -> [EKEvent] {
        let candidates = Set(eventIDs).subtracting(joined)
        return events.filter {
            candidates.contains(EventAlertID(event: $0, calendar: calendar))
                && EventAlertPlan.eligible($0, now: now, calendar: calendar, preferences: preferences)
        }
    }

    func meetingToJoin(from current: [EKEvent]) -> MeetingAction? {
        guard eventIDs.count == 1, current.count == 1, let event = current.first,
              event.lastModifiedDate == meetingRevision else { return nil }
        return MeetingActionResolver.resolve(for: event).first
    }
}

extension EventAlertPlan {
    func matchesShortFocus(for id: EventAlertID, at date: Date) -> Bool {
        // The timer uses the absolute cutoff. Allow one tick of delivery jitter,
        // but never match an adjacent minute or a different occurrence.
        eventIDs.contains(id) && abs(fireDate.timeIntervalSince(date)) < 2
    }
}

@MainActor
final class EventAlertCoordinator {
    private let service: EventService
    private let settings: SettingsStore
    private let monitor: UpcomingEventMonitor
    private let notifications = EventNotificationService.shared
    private let defaults: UserDefaults
    private static let choicesKey = "eventAlertChoices"
    private var choices: EventAlertChoices {
        didSet {
            guard choices != oldValue else { return }
            if choices == EventAlertChoices() {
                defaults.removeObject(forKey: Self.choicesKey)
            } else {
                defaults.set(try? JSONEncoder().encode(choices), forKey: Self.choicesKey)
            }
        }
    }
    private var subscriptions = Set<AnyCancellable>()
    private var scheduled: [EventAlertPlan] = []
    private var work: Task<Void, Never>?
    private var needsRefresh = false
    var presentEvents: (([EKEvent], Bool) -> Void)?

    init(service: EventService, settings: SettingsStore, monitor: UpcomingEventMonitor, defaults: UserDefaults = .standard) {
        self.service = service
        self.settings = settings
        self.monitor = monitor
        self.defaults = defaults
        choices = defaults.data(forKey: Self.choicesKey).flatMap {
            try? JSONDecoder().decode(EventAlertChoices.self, from: $0)
        } ?? EventAlertChoices()
    }

    func start() {
        notifications.register()
        notifications.onAction = { [weak self] action, payload in
            await self?.respond(to: action, payload: payload)
        }
        monitor.onEventJoined = { [weak self] id in self?.joined(id) }
        monitor.onChangeStartReminder = { [weak self] id, enabled in
            self?.choices.setReminder(enabled, for: id)
            self?.refresh()
        }

        let center = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        settings.$appLanguage.dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.notifications.register()
                self?.refresh()
            }
            .store(in: &subscriptions)
        Publishers.MergeMany([
            settings.$menuBarPreferences.removeDuplicates { lhs, rhs in
                lhs.eventAlerts == rhs.eventAlerts && lhs.hideMeetingTitles == rhs.hideMeetingTitles
                    && MenuBarEventSources(lhs, requireIndicator: false)?.calendarIDs
                        == MenuBarEventSources(rhs, requireIndicator: false)?.calendarIDs
            }.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$timeZoneIdentifier.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            service.$storeChangeRevision.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            service.$isAuthorized.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher(),
            center.publisher(for: .NSSystemTimeZoneDidChange).map { _ in () }.eraseToAnyPublisher(),
            center.publisher(for: .NSSystemClockDidChange).map { _ in () }.eraseToAnyPublisher(),
            center.publisher(for: NSApplication.didBecomeActiveNotification).map { _ in () }.eraseToAnyPublisher(),
            workspace.publisher(for: NSWorkspace.didWakeNotification).map { _ in () }.eraseToAnyPublisher(),
            Timer.publish(every: 900, tolerance: 30, on: .main, in: .common)
                .autoconnect().map { _ in () }.eraseToAnyPublisher()
        ])
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in
            guard let self else { return }
            if self.settings.menuBarPreferences.eventAlerts.enabled || self.monitor.canScheduleAlerts
                || self.notifications.schedulingFailed || self.work != nil {
                self.refresh()
            }
        }
        .store(in: &subscriptions)
        refresh()
    }

    // Serialize writes to the system queue. If the calendar changes while awaiting
    // a write, the next pass always reconciles against the latest state.
    private func refresh() {
        needsRefresh = true
        guard work == nil else { return }
        work = Task { [weak self] in
            guard let self else { return }
            while self.needsRefresh {
                self.needsRefresh = false
                await self.schedule()
            }
            self.work = nil
        }
    }

    private func schedule() async {
        let preferences = settings.menuBarPreferences
        let calendar = CalendarItemDateResolver.snapshot(settings.displayCalendar)
        let now = Date()
        service.checkAuthorizationStatus()
        let sources = MenuBarEventSources(preferences, requireIndicator: false)
        var events: [EKEvent] = []
        var enabled = false
        if preferences.eventAlerts.enabled, let ids = sources?.calendarIDs, service.isAuthorized,
           await notifications.authorizationStatus().canSendNotifications {
            enabled = true
            // One range query also covers ongoing occurrences for notification cleanup.
            let items = await service.fetchUpcomingCalendarItems(
                pastStart: calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) ?? now,
                futureEnd: now.addingTimeInterval(7 * 86400),
                enabledCalendarIDs: ids, includeReminders: false, enabledReminderCalendarIDs: [],
                calendar: calendar
            )
            events = items.compactMap { item in
                guard case .event(let event) = item else { return nil }
                return event
            }
        }
        guard !needsRefresh else { return }
        let active = Set(events.filter {
            EventAlertPlan.eligible($0, now: now, calendar: calendar, preferences: preferences)
        }.map { EventAlertID(event: $0, calendar: calendar) })
        choices.prune(at: now, active: active)
        let plans = EventAlertPlan.make(
            events: events, now: now, calendar: calendar, preferences: preferences,
            startReminders: choices.reminders, suppressed: choices.joined, skippedStarts: choices.skippedStarts
        )
        // Keep the nearest requests within a bounded rolling budget. Never reserve
        // the entire system queue, even on calendars with thousands of events.
        let accepted = await notifications.reconcile(
            Array(plans.prefix(48)), visibleIDs: active.subtracting(choices.joined), hidden: preferences.hideMeetingTitles
        )
        guard !needsRefresh else { return }
        scheduled = accepted
        monitor.canScheduleAlerts = enabled
        monitor.startReminderIDs = Set(accepted.flatMap { plan in plan.eventIDs.filter { $0.start == plan.fireDate } })
        monitor.suppressedAlertIDs = choices.joined
    }

    func shortFocusAlert(for id: EventAlertID, near date: Date) -> EventAlertPlan? {
        scheduled.first { $0.matchesShortFocus(for: id, at: date) }
    }

    private func joined(_ id: EventAlertID) {
        guard settings.menuBarPreferences.eventAlerts.enabled else { return }
        choices.markJoined(id)
        refresh()
    }

    private func respond(to action: EventNotificationAction, payload: EventNotification) async {
        let ids = payload.eventIDs
        service.checkAuthorizationStatus()
        let preferences = settings.menuBarPreferences
        let calendar = CalendarItemDateResolver.snapshot(settings.displayCalendar)
        let now = Date()
        guard service.isAuthorized, preferences.eventAlerts.enabled,
              let sources = MenuBarEventSources(preferences, requireIndicator: false) else { return }
        let days = Set(ids.map { calendar.startOfDay(for: $0.start) }).sorted()
        let events = payload.currentEvents(
            from: sources.events(on: days, calendar: calendar, service: service),
            at: now, calendar: calendar, preferences: preferences, joined: choices.joined
        )
        guard !events.isEmpty else { return }
        if action == .remindAtStart {
            for event in events {
                let id = EventAlertID(event: event, calendar: calendar)
                if id.start > now { choices.setReminder(true, for: id) }
            }
            refresh()
            await work?.value
            return
        }
        if action == .join, let meeting = payload.meetingToJoin(from: events), MeetingActionOpener().open(meeting) {
            joined(ids[0])
            monitor.onJoined?()
            await work?.value
            return
        }
        // Never guess a meeting on a grouped alert. Changed or unopenable links
        // fall back to the event so the user can inspect it and retry.
        presentEvents?(events, events.count == 1)
    }
}
