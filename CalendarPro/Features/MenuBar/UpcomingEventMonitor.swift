import AppKit
import Combine
import EventKit
import Foundation

enum MenuBarIndicatorStatus: Equatable {
    case ongoing
    case upcoming
}

struct MenuBarEventIndicatorDot: Equatable {
    let colorHex: String
    let status: MenuBarIndicatorStatus
}

/// Snapshot for the menu, quick actions and notification picker. It carries no mutable EventKit objects.
struct UpcomingEvent: Equatable, Identifiable {
    let id: EventAlertID
    let selectionIdentifier: String
    let title: String
    let location: String?
    let timeText: String
    let dayText: String
    let endText: String
    let colorHex: String
    let minutesUntilStart: Int
    let elapsedMinutes: Int
    let action: MeetingAction?
    let allowsStartReminder: Bool

    var justStarted: Bool { minutesUntilStart == 0 && elapsedMinutes < 3 }

    var statusText: String {
        if minutesUntilStart > 0 { return LF("In %d min", minutesUntilStart) }
        guard justStarted else { return L("Ongoing") }
        return elapsedMinutes == 0 ? L("Just started") : LF("Started %d min ago", elapsedMinutes)
    }

    func countdownText(preferences: MenuBarPreferences, simultaneousCount: Int) -> String? {
        let emphasize = justStarted && preferences.emphasizeEventStart
        switch preferences.upcomingDisplayStyle {
        case .dots:
            return nil
        case .compact:
            if emphasize { return L("Just started") }
            return (1...5).contains(minutesUntilStart) ? LF("In %dm", minutesUntilStart) : nil
        case .title:
            let shortTitle = title.count > 10 ? String(title.prefix(10)) + "…" : title
            let summary = simultaneousCount > 1 ? LF("%d events", simultaneousCount) : shortTitle
            let status = minutesUntilStart > 0 ? statusText : L(emphasize ? "Just started" : "Ongoing")
            return "\(summary) · \(status)"
        }
    }
}

struct MenuBarEventIndicator: Equatable {
    let dots: [MenuBarEventIndicatorDot]
    let tooltipText: String
    let count: Int
    var events: [UpcomingEvent] = []
    var countdownText: String?

    var primaryDot: MenuBarEventIndicatorDot? { dots.first }
    var meetings: [UpcomingEvent] { events.filter { $0.action != nil } }

    static func make(
        items: [CalendarItem],
        now: Date,
        calendar: Calendar,
        preferences: MenuBarPreferences
    ) -> MenuBarEventIndicator? {
        let end = now.addingTimeInterval(TimeInterval(preferences.upcomingReminderMinutes) * 60)
        let active = items.compactMap { item -> (item: CalendarItem, start: Date, priority: Int)? in
            guard !item.isCanceled, !item.isCompleted,
                  let start = item.timelineDate(using: calendar),
                  start <= end else { return nil }
            if case .event(let event) = item {
                guard let finish = item.endDate(using: calendar), finish > now,
                      event.attendees?.contains(where: {
                          $0.isCurrentUser && $0.participantStatus == .declined
                      }) != true else { return nil }
            } else if item.timelineStatus(at: now, calendar: calendar) == .past {
                return nil
            }
            let elapsed = now.timeIntervalSince(start)
            return (item, start, elapsed < 0 ? 1 : (elapsed < 180 ? 0 : 2))
        }.sorted { left, right in
            // A fresh start outranks the next appointment, then longer-running events.
            if left.priority != right.priority { return left.priority < right.priority }
            if left.start != right.start {
                return left.priority == 1 ? left.start < right.start : left.start > right.start
            }
            return left.item.selectionIdentifier < right.item.selectionIdentifier
        }
        guard !active.isEmpty else { return nil }

        let formatter = DateFormatter()
        formatter.locale = AppLocalization.locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "HH:mm"

        func dayLabel(_ date: Date) -> String {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day
            switch days {
            case 0: return L("All Today")
            case 1: return L("All Tomorrow")
            case -1: return L("All Yesterday")
            default: return CalendarDayDisplayMetadata.selectedDaySummaryTitle(for: date, calendar: calendar, locale: AppLocalization.locale)
            }
        }

        var dots: [MenuBarEventIndicatorDot] = []
        var summaries: [String] = []
        var events: [UpcomingEvent] = []
        for (item, start, _) in active {
            let time = formatter.string(from: start)
            let ongoing = item.timelineStatus(at: now, calendar: calendar) == .ongoing
            let colorHex = item.color.menuBarHexString() ?? "#007AFF"
            var title = item.displayTitle(hidingTitles: preferences.hideMeetingTitles)
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            var status = ongoing ? L("Due") : time
            if case .event(let event) = item, let finish = item.endDate(using: calendar) {
                let action = MeetingActionResolver.resolve(for: event).first
                if preferences.hideMeetingTitles && action != nil { title = L("Meeting") }
                let location = preferences.hideMeetingTitles || action != nil ? nil : event.location?
                    .split(whereSeparator: \.isWhitespace).joined(separator: " ")
                let endDay = calendar.isDate(start, inSameDayAs: finish) ? "" : dayLabel(finish) + " "
                let snapshot = UpcomingEvent(
                    id: EventAlertID(event: event, calendar: calendar),
                    selectionIdentifier: event.selectionIdentifier,
                    title: title.isEmpty ? L("Untitled") : title,
                    location: location,
                    timeText: time,
                    dayText: dayLabel(start),
                    endText: endDay + formatter.string(from: finish),
                    colorHex: colorHex,
                    minutesUntilStart: max(0, Int(ceil(start.timeIntervalSince(now) / 60))),
                    elapsedMinutes: max(0, Int(now.timeIntervalSince(start) / 60)),
                    action: action,
                    allowsStartReminder: start > now && EventAlertPlan.eligible(
                        event, now: now, calendar: calendar, preferences: preferences
                    )
                )
                events.append(snapshot)
                status = ongoing ? snapshot.statusText : "\(snapshot.dayText) \(time)"
            }
            if dots.count < 3 {
                summaries.append("\(title) (\(status))")
                dots.append(MenuBarEventIndicatorDot(colorHex: colorHex, status: ongoing ? .ongoing : .upcoming))
            }
        }

        let overflow = active.count > dots.count ? " +\(active.count - dots.count)" : ""
        let simultaneous = events.prefix { $0.id.start == events.first?.id.start }
        return MenuBarEventIndicator(
            dots: dots,
            tooltipText: "\(L("Upcoming")): \(summaries.joined(separator: ", "))\(overflow)",
            count: active.count,
            events: events,
            countdownText: events.first?.countdownText(preferences: preferences, simultaneousCount: simultaneous.count)
        )
    }
}

struct MenuBarEventSources: Equatable {
    // nil disables that source, [] includes all calendars of that type.
    let calendarIDs: [String]?
    let reminderIDs: [String]?

    init?(_ preferences: MenuBarPreferences, requireIndicator: Bool = true) {
        guard !requireIndicator || preferences.showUpcomingIndicator else { return nil }
        // Changing tabs must not silently change which calendars drive the indicator.
        if preferences.showEvents {
            calendarIDs = preferences.showCalendarEvents ? preferences.enabledCalendarIDs : nil
            reminderIDs = preferences.showReminders ? preferences.enabledReminderCalendarIDs : nil
        } else if preferences.showUpcomingSection {
            calendarIDs = preferences.upcomingEnabledCalendarIDs
            reminderIDs = preferences.upcomingIncludeReminders ? preferences.upcomingEnabledReminderCalendarIDs : nil
        } else {
            return nil
        }
    }

    static func queryDays(at now: Date, minutes: Int, calendar: Calendar) -> [Date] {
        let today = calendar.startOfDay(for: now)
        let lastDay = calendar.startOfDay(for: now.addingTimeInterval(TimeInterval(minutes) * 60))
        return lastDay > today ? [today, lastDay] : [today]
    }

    @MainActor
    func events(on days: [Date], calendar: Calendar, service: EventService) -> [EKEvent] {
        guard let ids = calendarIDs, service.isAuthorized else { return [] }
        return days.flatMap { day in
            service.fetchEvents(for: day, calendar: calendar).filter { event in
                // The first query already contains meetings spanning midnight.
                let start = CalendarItemDateResolver.eventDate(event.startDate, event: event, calendar: calendar)
                return (day == days.first || start >= day)
                    && (ids.isEmpty || ids.contains(event.calendar.calendarIdentifier))
            }
        }
    }
}

@MainActor
final class UpcomingEventMonitor: ObservableObject {
    @Published private(set) var activeIndicator: MenuBarEventIndicator?
    @Published private(set) var joinFailure: MeetingAction?
    @Published private(set) var noMeetingMessage: String?
    @Published private(set) var notificationEvents: [UpcomingEvent] = []
    @Published private(set) var pendingDetailID: EventAlertID?
    @Published var showsEventList = false
    @Published var canScheduleAlerts = false
    @Published var startReminderIDs: Set<EventAlertID> = []
    @Published var suppressedAlertIDs: Set<EventAlertID> = []

    var cards: [UpcomingEvent] {
        notificationEvents.isEmpty ? (activeIndicator?.events ?? []) : notificationEvents
    }

    var onJoined: (() -> Void)?
    var onEventJoined: ((EventAlertID) -> Void)?
    var onChangeStartReminder: ((EventAlertID, Bool) -> Void)?

    private let eventService: EventService
    private let settingsStore: SettingsStore
    private let timeRefreshCoordinator: TimeRefreshCoordinator
    private let calendar: () -> Calendar
    private var cancellables = Set<AnyCancellable>()
    private var fetchTask: Task<Void, Never>?

    init(
        eventService: EventService,
        settingsStore: SettingsStore,
        timeRefreshCoordinator: TimeRefreshCoordinator,
        calendar: @escaping () -> Calendar = { .autoupdatingCurrent }
    ) {
        self.eventService = eventService
        self.settingsStore = settingsStore
        self.timeRefreshCoordinator = timeRefreshCoordinator
        self.calendar = calendar
    }

    func start() {
        guard cancellables.isEmpty else { return }
        timeRefreshCoordinator.$currentDate
            .removeDuplicates { floor($0.timeIntervalSince1970 / 60) == floor($1.timeIntervalSince1970 / 60) }
            .sink { [weak self] now in self?.refresh(at: now) }
            .store(in: &cancellables)

        Publishers.MergeMany([
            settingsStore.$menuBarPreferences.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settingsStore.$timeZoneIdentifier.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settingsStore.$appLanguage.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            eventService.$storeChangeRevision.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            eventService.$isAuthorized.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher(),
            eventService.$remindersAuthorized.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher()
        ])
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in
            guard let self else { return }
            self.refresh(at: self.timeRefreshCoordinator.currentDate, immediately: true)
        }
        .store(in: &cancellables)
    }

    func clearJoinFeedback() {
        joinFailure = nil
        noMeetingMessage = nil
    }

    /// Notifications may arrive before the menu window or when its indicator is off.
    /// Only the current presentation is scoped to the requested occurrences.
    func showNotificationEvents(_ events: [EKEvent], showDetail: Bool) {
        clearJoinFeedback()
        timeRefreshCoordinator.refreshNow()
        let cal = CalendarItemDateResolver.snapshot(calendar())
        notificationEvents = notificationCards(events, now: timeRefreshCoordinator.currentDate, calendar: cal)
        showsEventList = notificationEvents.count > 1
        pendingDetailID = showDetail && notificationEvents.count == 1 ? notificationEvents.first?.id : nil
    }

    func clearNotificationEvents() {
        pendingDetailID = nil
        notificationEvents = []
        showsEventList = false
    }

    private func notificationCards(_ events: [EKEvent], now: Date, calendar: Calendar) -> [UpcomingEvent] {
        var preferences = settingsStore.menuBarPreferences
        let eligible = events.filter {
            EventAlertPlan.eligible($0, now: now, calendar: calendar, preferences: preferences)
        }
        preferences.upcomingReminderMinutes = EventAlertPreferences.leadTimes.max() ?? 60
        return MenuBarEventIndicator.make(
            items: eligible.map(CalendarItem.event), now: now, calendar: calendar, preferences: preferences
        )?.events ?? []
    }

    func canChangeStartReminder(for event: UpcomingEvent) -> Bool {
        canScheduleAlerts && event.allowsStartReminder && !suppressedAlertIDs.contains(event.id)
    }

    func takePendingDetail() -> EKEvent? {
        guard let id = pendingDetailID else { return nil }
        pendingDetailID = nil
        return currentEvent(for: id)
    }

    /// Re-read the chosen occurrence, not just the link. Consecutive calls can share the same URL.
    func currentEvent(for id: EventAlertID) -> EKEvent? {
        eventService.checkAuthorizationStatus()
        let now = Date()
        let preferences = settingsStore.menuBarPreferences
        let cal = CalendarItemDateResolver.snapshot(calendar())
        let fromNotification = notificationEvents.contains { $0.id == id }
        guard let sources = MenuBarEventSources(preferences, requireIndicator: !fromNotification),
              let event = sources.events(on: [id.start], calendar: cal, service: eventService)
                .first(where: { EventAlertID(event: $0, calendar: cal) == id }) else { return nil }
        if fromNotification {
            return EventAlertPlan.eligible(event, now: now, calendar: cal, preferences: preferences) ? event : nil
        }
        let valid = MenuBarEventIndicator.make(items: [.event(event)], now: now, calendar: cal, preferences: preferences)
        return valid == nil ? nil : event
    }

    @discardableResult
    func joinNextMeeting(_ selected: UpcomingEvent? = nil) -> Bool {
        // Revalidate right before handling a shortcut or a choice from an open menu.
        clearJoinFeedback()
        let target: UpcomingEvent
        if let selected {
            guard let event = currentEvent(for: selected.id),
                  MeetingActionResolver.resolve(for: event).first == selected.action else {
                refresh(at: Date(), immediately: true)
                noMeetingMessage = L("No meeting to join right now.")
                return false
            }
            target = selected
        } else {
            clearNotificationEvents()
            eventService.checkAuthorizationStatus()
            refresh(at: Date(), immediately: true)
            let meetings = activeIndicator?.meetings ?? []
            guard meetings.count == 1, let only = meetings.first else {
                if meetings.count > 1 {
                    showsEventList = true
                } else if !eventService.isAuthorized {
                    noMeetingMessage = L("Calendar Access Required")
                } else if MenuBarEventSources(settingsStore.menuBarPreferences)?.calendarIDs == nil {
                    noMeetingMessage = L("Enable calendar events and the upcoming indicator to join.")
                } else {
                    noMeetingMessage = L("No meeting to join right now.")
                }
                return false
            }
            target = only
        }
        guard let action = target.action else { return false }
        guard MeetingActionOpener().open(action) else {
            joinFailure = action
            return false
        }
        onEventJoined?(target.id)
        onJoined?()
        return true
    }

    private func refresh(at now: Date, immediately: Bool = false) {
        fetchTask?.cancel()
        let preferences = settingsStore.menuBarPreferences
        guard let sources = MenuBarEventSources(preferences, requireIndicator: notificationEvents.isEmpty) else {
            if !notificationEvents.isEmpty { clearNotificationEvents() }
            publish(nil)
            return
        }
        let cal = CalendarItemDateResolver.snapshot(calendar())
        let ids = Set(notificationEvents.map(\.id))
        let minutes = ids.isEmpty ? preferences.upcomingReminderMinutes : max(
            preferences.upcomingReminderMinutes, EventAlertPreferences.leadTimes.max() ?? 60
        )
        let days = MenuBarEventSources.queryDays(at: now, minutes: minutes, calendar: cal)
        let visible = sources.events(on: days, calendar: cal, service: eventService)
        if !ids.isEmpty {
            let events = visible.filter { ids.contains(EventAlertID(event: $0, calendar: cal)) }
            notificationEvents = notificationCards(events, now: now, calendar: cal)
            if notificationEvents.isEmpty { clearNotificationEvents() }
        }
        guard preferences.showUpcomingIndicator else {
            publish(nil)
            return
        }
        let events = visible.map(CalendarItem.event)

        let includeReminders = sources.reminderIDs != nil && eventService.remindersAuthorized
        if immediately || !includeReminders {
            publish(.make(items: events, now: now, calendar: cal, preferences: preferences))
        }
        guard includeReminders, let reminderIDs = sources.reminderIDs else { return }

        fetchTask = Task { [weak self, eventService] in
            var items = events
            for day in days {
                let reminders = await eventService.fetchReminders(for: day, enabledCalendarIDs: reminderIDs, calendar: cal)
                guard !Task.isCancelled else { return }
                items.append(contentsOf: reminders.map(CalendarItem.reminder))
            }
            guard let self, self.calendar().timeZone.identifier == cal.timeZone.identifier else { return }
            self.publish(.make(items: items, now: now, calendar: cal, preferences: preferences))
        }
    }

    private func publish(_ indicator: MenuBarEventIndicator?) {
        guard activeIndicator != indicator else { return }
        activeIndicator = indicator
        if let joinFailure, !cards.contains(where: { $0.action == joinFailure }) {
            self.joinFailure = nil
        }
        if noMeetingMessage != nil, indicator?.meetings.isEmpty == false {
            noMeetingMessage = nil
        }
    }
}
