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

struct UpcomingMeeting: Equatable {
    let title: String
    let timeText: String
    let dayText: String
    let minutesUntilStart: Int
    let action: MeetingAction

    var statusText: String {
        minutesUntilStart == 0 ? L("Ongoing") : LF("In %d min", minutesUntilStart)
    }

    var countdownText: String {
        let shortTitle = title.count > 10 ? String(title.prefix(10)) + "…" : title
        return "\(shortTitle) · \(statusText)"
    }
}

struct MenuBarEventIndicator: Equatable {
    let dots: [MenuBarEventIndicatorDot]
    let tooltipText: String
    let count: Int
    var meetings: [UpcomingMeeting] = []
    var countdownText: String?

    var primaryDot: MenuBarEventIndicatorDot? {
        dots.first
    }

    static func make(
        items: [CalendarItem],
        now: Date,
        calendar: Calendar,
        preferences: MenuBarPreferences
    ) -> MenuBarEventIndicator? {
        let end = now.addingTimeInterval(TimeInterval(preferences.upcomingReminderMinutes) * 60)
        let active = items.compactMap { item -> (item: CalendarItem, start: Date)? in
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
            return (item, start)
        }.sorted { $0.start < $1.start }
        guard !active.isEmpty else { return nil }

        let formatter = DateFormatter()
        formatter.locale = AppLocalization.locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "HH:mm"

        var dots: [MenuBarEventIndicatorDot] = []
        var summaries: [String] = []
        var meetings: [UpcomingMeeting] = []
        for (item, start) in active {
            let time = formatter.string(from: start)
            let ongoing = item.timelineStatus(at: now, calendar: calendar) == .ongoing
            if dots.count < 3 {
                let title = preferences.hideMeetingTitles ? L(item.isReminder ? "Reminder" : "Event") : item.title
                summaries.append("\(title) (\(ongoing ? L("Ongoing") : time))")
                dots.append(MenuBarEventIndicatorDot(
                    colorHex: item.color.menuBarHexString() ?? "#007AFF",
                    status: ongoing ? .ongoing : .upcoming
                ))
            }
            if case .event(let event) = item,
               let action = MeetingActionResolver.resolve(for: event).first {
                let title = preferences.hideMeetingTitles ? L("Meeting") : item.title
                meetings.append(UpcomingMeeting(
                    title: title.components(separatedBy: .newlines).joined(separator: " "),
                    timeText: time,
                    dayText: calendar.isDate(start, inSameDayAs: now)
                        ? L("Today Nav")
                        : CalendarDayDisplayMetadata.selectedDaySummaryTitle(for: start, calendar: calendar, locale: AppLocalization.locale),
                    minutesUntilStart: max(0, Int(ceil(start.timeIntervalSince(now) / 60))),
                    action: action
                ))
            }
        }

        let overflow = active.count > dots.count ? " +\(active.count - dots.count)" : ""
        // Prefer the next start over a call already in progress, keeping all calls selectable.
        let next = meetings.first { $0.minutesUntilStart > 0 } ?? meetings.first
        return MenuBarEventIndicator(
            dots: dots,
            tooltipText: "\(L("Upcoming")): \(summaries.joined(separator: ", "))\(overflow)",
            count: active.count,
            meetings: meetings,
            countdownText: preferences.showMeetingCountdown ? next?.countdownText : nil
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
    var onJoined: (() -> Void)?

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

    @discardableResult
    func joinNextMeeting(_ selected: UpcomingMeeting? = nil) -> Bool {
        // Revalidate right before handling a shortcut or a choice from an open menu.
        clearJoinFeedback()
        eventService.checkAuthorizationStatus()
        refresh(at: Date(), immediately: true)
        let meetings = activeIndicator?.meetings ?? []
        guard !meetings.isEmpty else {
            if !eventService.isAuthorized {
                noMeetingMessage = L("Calendar Access Required")
            } else if MenuBarEventSources(settingsStore.menuBarPreferences)?.calendarIDs == nil {
                noMeetingMessage = L("Enable calendar events and the upcoming indicator to join.")
            } else {
                noMeetingMessage = L("No meeting to join right now.")
            }
            return false
        }

        let target: UpcomingMeeting
        if let selected {
            guard let match = meetings.first(where: { $0.action == selected.action }) else { return false }
            target = match
        } else {
            guard meetings.count == 1, let only = meetings.first else { return false }
            target = only
        }
        guard MeetingActionOpener().open(target.action) else {
            joinFailure = target.action
            return false
        }
        onJoined?()
        return true
    }

    private func refresh(at now: Date, immediately: Bool = false) {
        fetchTask?.cancel()
        let preferences = settingsStore.menuBarPreferences
        guard let sources = MenuBarEventSources(preferences) else {
            publish(nil)
            return
        }
        let cal = CalendarItemDateResolver.snapshot(calendar())
        let days = MenuBarEventSources.queryDays(at: now, minutes: preferences.upcomingReminderMinutes, calendar: cal)
        let events = sources.events(on: days, calendar: cal, service: eventService).map(CalendarItem.event)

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
        if let joinFailure, indicator?.meetings.contains(where: { $0.action == joinFailure }) != true {
            self.joinFailure = nil
        }
        if noMeetingMessage != nil, indicator?.meetings.isEmpty == false {
            noMeetingMessage = nil
        }
    }
}
