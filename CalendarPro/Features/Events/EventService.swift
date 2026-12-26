@preconcurrency import EventKit
import Combine

extension EKReminder: @unchecked @retroactive Sendable {}

enum CalendarItemCreationKind: Equatable {
    case event
    case reminder
}

struct CalendarItemCreationTimeRange: Equatable {
    let startDate: Date
    let endDate: Date
}

struct CalendarEventCreationRequest: Equatable {
    var title: String
    var calendarIdentifier: String
    var startDate: Date
    var endDate: Date
    var isAllDay: Bool
    var notes: String?
    var calendar: Calendar = .autoupdatingCurrent
    var datesChanged: Bool = true
    var location: String? = nil
    var url: URL? = nil

    static func make(
        title: String,
        calendarIdentifier: String,
        schedule: CalendarEventScheduleDraft,
        notes: String?,
        calendar: Calendar? = nil,
        datesChanged: Bool = true,
        location: String? = nil,
        url: URL? = nil
    ) throws -> CalendarEventCreationRequest {
        let request = CalendarEventCreationRequest(
            title: title,
            calendarIdentifier: calendarIdentifier,
            startDate: schedule.startDate,
            endDate: schedule.endDate,
            isAllDay: schedule.isAllDay,
            notes: notes,
            calendar: CalendarItemDateResolver.snapshot(calendar ?? schedule.calendar),
            datesChanged: datesChanged,
            location: location,
            url: url
        )
        try request.validateSchedule()
        return request
    }

    func validateSchedule() throws {
        guard endDate > startDate else {
            throw isAllDay
                ? CalendarEventScheduleError.invalidAllDayRange
                : CalendarEventScheduleError.endMustBeAfterStart
        }
    }

    static func makeDefault(
        selectedDate: Date,
        calendarIdentifier: String,
        calendar: Calendar = .autoupdatingCurrent,
        now: Date = Date()
    ) -> CalendarEventCreationRequest {
        let calendar = CalendarItemDateResolver.snapshot(calendar)
        let dayStart = calendar.startOfDay(for: selectedDate)
        let selectedHour = calendar.isDate(selectedDate, inSameDayAs: now)
            ? max(calendar.component(.hour, from: now) + 1, 9)
            : 9
        let startComponents = DateComponents(hour: min(selectedHour, 22), minute: 0)
        let startDate = calendar.date(byAdding: startComponents, to: dayStart) ?? dayStart
        let endDate = calendar.date(byAdding: .hour, value: 1, to: startDate) ?? startDate

        return CalendarEventCreationRequest(
            title: "",
            calendarIdentifier: calendarIdentifier,
            startDate: startDate,
            endDate: endDate,
            isAllDay: false,
            notes: nil,
            calendar: calendar
        )
    }

    static func makeEditing(
        _ event: EKEvent,
        calendar: Calendar = .autoupdatingCurrent
    ) -> CalendarEventCreationRequest {
        let calendar = CalendarItemDateResolver.snapshot(calendar)
        return CalendarEventCreationRequest(
            title: event.title ?? "",
            calendarIdentifier: event.calendar.calendarIdentifier,
            startDate: CalendarItemDateResolver.eventDate(event.startDate, event: event, calendar: calendar),
            endDate: CalendarItemDateResolver.eventDate(event.endDate, event: event, calendar: calendar),
            isAllDay: event.isAllDay,
            notes: event.notes,
            calendar: calendar,
            datesChanged: false,
            location: event.location,
            url: event.url
        )
    }

    /// Applies to an in-memory item as well, so date conversions can be tested
    /// without saving anything to the user's EventKit database.
    func applySchedule(to event: EKEvent, isNew: Bool = false) {
        guard isNew || datesChanged else { return }

        let timeZone = isAllDay ? nil : (isNew ? calendar.timeZone : event.timeZone)
        let usesWallClockDates = isAllDay || timeZone == nil
        let systemCalendar = CalendarItemDateResolver.systemCalendar
        // EventKit normalizes an all-day end to 23:59:59 and a non-nil zone
        // makes it timed again. Assign the exclusive range while timed, then
        // enable all-day last so neither setter can extend the covered dates.
        event.isAllDay = false
        event.timeZone = timeZone
        event.startDate = usesWallClockDates
            ? CalendarItemDateResolver.rebase(startDate, from: calendar, to: systemCalendar)
            : startDate
        event.endDate = usesWallClockDates
            ? CalendarItemDateResolver.rebase(endDate, from: calendar, to: systemCalendar)
            : endDate
        if isAllDay {
            event.isAllDay = true
        }
    }
}

struct ReminderCreationRequest: Equatable {
    var title: String
    var calendarIdentifier: String
    var dueDate: Date
    var includesTime: Bool
    var notes: String?
    var calendar: Calendar = .autoupdatingCurrent
    var datesChanged: Bool = true
    var hasDueDate: Bool = true

    static func makeDefault(
        selectedDate: Date,
        calendarIdentifier: String,
        calendar: Calendar = .autoupdatingCurrent,
        now: Date = Date()
    ) -> ReminderCreationRequest {
        let calendar = CalendarItemDateResolver.snapshot(calendar)
        let dayStart = calendar.startOfDay(for: selectedDate)
        let selectedHour = calendar.isDate(selectedDate, inSameDayAs: now)
            ? max(calendar.component(.hour, from: now) + 1, 9)
            : 9
        let dueDate = calendar.date(
            byAdding: DateComponents(hour: min(selectedHour, 22), minute: 0),
            to: dayStart
        ) ?? dayStart

        return ReminderCreationRequest(
            title: "",
            calendarIdentifier: calendarIdentifier,
            dueDate: dueDate,
            includesTime: true,
            notes: nil,
            calendar: calendar
        )
    }

    static func makeEditing(_ reminder: EKReminder, calendar: Calendar = .autoupdatingCurrent) -> ReminderCreationRequest {
        let calendar = CalendarItemDateResolver.snapshot(calendar)
        let components = reminder.dueDateComponents
        let dueDate = components.flatMap {
            CalendarItemDateResolver.reminderDate(from: $0, calendar: calendar)
        } ?? Date()
        let includesTime = components?.hour != nil
            || components?.minute != nil
            || components?.second != nil

        return ReminderCreationRequest(
            title: reminder.title ?? "",
            calendarIdentifier: reminder.calendar.calendarIdentifier,
            dueDate: dueDate,
            includesTime: includesTime,
            notes: reminder.notes,
            calendar: calendar,
            datesChanged: false,
            hasDueDate: components != nil
        )
    }

    func applySchedule(to reminder: EKReminder, isNew: Bool = false) {
        guard isNew || datesChanged else { return }

        guard hasDueDate else {
            reminder.dueDateComponents = nil
            return
        }

        let originalComponents = isNew ? nil : reminder.dueDateComponents
        var dueCalendar = calendar
        if includesTime, let sourceTimeZone = originalComponents?.timeZone {
            dueCalendar = originalComponents?.calendar ?? calendar
            dueCalendar.timeZone = sourceTimeZone
        }

        let fields: Set<Calendar.Component> = includesTime
            ? [.year, .month, .day, .hour, .minute]
            : [.year, .month, .day]
        var components = dueCalendar.dateComponents(fields, from: dueDate)
        // Date-only values and existing floating reminders remain wall dates.
        let isFloating = originalComponents != nil && originalComponents?.timeZone == nil
        components.timeZone = includesTime && !isFloating ? dueCalendar.timeZone : nil
        // With no explicit zone, EventKit still normalizes through the
        // embedded calendar. Attach its default calendar to preserve the app
        // wall components instead of converting them a second time on write.
        components.calendar = components.timeZone == nil
            ? CalendarItemDateResolver.systemCalendar
            : dueCalendar
        reminder.dueDateComponents = components
    }
}

@MainActor
final class EventService: ObservableObject {
    @Published private(set) var authorizationStatus: EKAuthorizationStatus = .notDetermined
    @Published private(set) var reminderAuthorizationStatus: EKAuthorizationStatus = .notDetermined
    @Published private(set) var calendars: [EKCalendar] = []
    @Published private(set) var isAuthorized: Bool = false
    @Published private(set) var remindersAuthorized: Bool = false
    @Published private(set) var reminderCalendars: [EKCalendar] = []
    @Published private(set) var storeChangeRevision: Int = 0
    
    private let eventStore = EKEventStore()
    private let calendarProvider: () -> Calendar
    private var debounceTask: Task<Void, Never>?
    
    init(calendarProvider: @escaping () -> Calendar = { .autoupdatingCurrent }) {
        self.calendarProvider = calendarProvider
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStoreChanged),
            name: .EKEventStoreChanged,
            object: nil
        )
    }
    
    func checkAuthorizationStatus() {
        let eventStatus = EKEventStore.authorizationStatus(for: .event)
        let reminderStatus = EKEventStore.authorizationStatus(for: .reminder)
        
        if authorizationStatus != eventStatus {
            authorizationStatus = eventStatus
            isAuthorized = eventStatus == .fullAccess
            calendars = isAuthorized ? eventStore.calendars(for: .event) : []
        }
        if reminderAuthorizationStatus != reminderStatus {
            reminderAuthorizationStatus = reminderStatus
            remindersAuthorized = reminderStatus == .fullAccess
            reminderCalendars = remindersAuthorized ? eventStore.calendars(for: .reminder) : []
        }
    }
    
    func requestAccess() async -> Bool {
        _ = try? await eventStore.requestFullAccessToEvents()
        checkAuthorizationStatus()
        return isAuthorized
    }
    
    func requestReminderAccess() async -> Bool {
        _ = try? await eventStore.requestFullAccessToReminders()
        checkAuthorizationStatus()
        return remindersAuthorized
    }
    
    func fetchCalendars() {
        guard isAuthorized else { return }
        calendars = eventStore.calendars(for: .event)
    }
    
    func fetchReminderCalendars() {
        guard remindersAuthorized else { return }
        reminderCalendars = eventStore.calendars(for: .reminder)
    }
    
    func fetchEvents(for date: Date, calendar: Calendar? = nil) -> [EKEvent] {
        guard isAuthorized else { return [] }
        
        let calendar = CalendarItemDateResolver.snapshot(calendar ?? calendarProvider())
        let startOfDay = calendar.startOfDay(for: date)
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? startOfDay
        let queryWindow = CalendarItemDateResolver.queryWindow(
            from: startOfDay,
            through: endOfDay,
            calendar: calendar
        )
        
        let predicate = eventStore.predicateForEvents(
            withStart: queryWindow.start,
            end: queryWindow.end,
            calendars: nil
        )
        
        return eventStore.events(matching: predicate)
            .filter { Self.event($0, isOn: date, calendar: calendar) }
            .sorted {
                CalendarItemDateResolver.eventDate($0.startDate, event: $0, calendar: calendar)
                    < CalendarItemDateResolver.eventDate($1.startDate, event: $1, calendar: calendar)
            }
    }
    
    /// Resolve a month with one range query per enabled source. A nil source
    /// is disabled, an empty array means all calendars of that kind.
    func scheduledDayActivities(
        in range: DateInterval, eventIDs: [String]?, reminderIDs: [String]?, calendar: Calendar
    ) async -> [Date: CalendarDayActivity] {
        var activities: [Date: CalendarDayActivity] = [:]
        if isAuthorized, let eventIDs {
            let sources = calendars.filter { eventIDs.isEmpty || eventIDs.contains($0.calendarIdentifier) }
            if !sources.isEmpty {
                let window = CalendarItemDateResolver.queryWindow(from: range.start, through: range.end, calendar: calendar)
                let predicate = eventStore.predicateForEvents(withStart: window.start, end: window.end, calendars: sources)
                let counts = Self.scheduledEventDayCounts(
                    eventStore.events(matching: predicate),
                    in: range,
                    calendar: calendar
                )
                activities = counts.mapValues { CalendarDayActivity(eventCount: $0, reminderCount: 0) }
            }
        }
        if remindersAuthorized, let reminderIDs, !Task.isCancelled {
            let reminders = await fetchUpcomingReminders(
                from: range.start, through: range.end, enabledCalendarIDs: reminderIDs, calendar: calendar
            )
            let counts = Self.scheduledReminderDayCounts(reminders, in: range, calendar: calendar)
            for (day, count) in counts {
                activities[day] = CalendarDayActivity(
                    eventCount: activities[day]?.eventCount ?? 0,
                    reminderCount: count
                )
            }
        }
        return activities
    }

    /// Resolve timed commitments in one query, including events that cross
    /// midnight or started before the window. The end is exclusive.
    func fetchBusyDays(in range: DateInterval, enabledCalendarIDs: [String], calendar: Calendar) -> Set<Date> {
        guard authorizationStatus == .fullAccess else { return [] }
        let selected = enabledCalendarIDs.isEmpty ? calendars : calendars.filter {
            enabledCalendarIDs.contains($0.calendarIdentifier)
        }
        guard !selected.isEmpty else { return [] }
        return Self.busyDays(in: range, store: eventStore, selected: selected, calendar: calendar)
    }

    /// Called by the planner's background task. Never move an EventKit object out of its store
    /// or interpret a missing source as an empty (conflict-free) result.
    nonisolated static func plannerBusyDays(
        in ranges: [DateInterval], calendarIDs: [String], calendar: Calendar
    ) throws -> Set<Date>? {
        guard !ranges.isEmpty, !calendarIDs.isEmpty, EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            return nil
        }
        let store = EKEventStore()
        let ids = Set(calendarIDs)
        let selected = store.calendars(for: .event).filter { ids.contains($0.calendarIdentifier) }
        guard Set(selected.map(\.calendarIdentifier)) == ids else { return nil }
        var days = Set<Date>()
        for range in ranges {
            try Task.checkCancellation()
            days.formUnion(busyDays(in: range, store: store, selected: selected, calendar: calendar))
        }
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        return days
    }

    private nonisolated static func busyDays(
        in range: DateInterval, store: EKEventStore, selected: [EKCalendar], calendar: Calendar
    ) -> Set<Date> {
        let window = CalendarItemDateResolver.queryWindow(from: range.start, through: range.end, calendar: calendar)
        let predicate = store.predicateForEvents(withStart: window.start, end: window.end, calendars: selected)
        return busyDays(
            for: store.events(matching: predicate), in: range,
            enabledCalendarIDs: selected.map(\.calendarIdentifier), calendar: calendar
        )
    }

    nonisolated static func busyDays(
        for events: [EKEvent], in range: DateInterval, enabledCalendarIDs: [String], calendar: Calendar
    ) -> Set<Date> {
        let busy = events.filter { event in
            event.blocksTime
                && (enabledCalendarIDs.isEmpty || enabledCalendarIDs.contains(event.calendar?.calendarIdentifier ?? ""))
        }
        return scheduledEventDays(busy, in: range, calendar: calendar)
    }

    nonisolated static func scheduledEventDays(_ events: [EKEvent], in range: DateInterval, calendar: Calendar) -> Set<Date> {
        Set(scheduledEventDayCounts(events, in: range, calendar: calendar).keys)
    }

    nonisolated static func scheduledEventDayCounts(
        _ events: [EKEvent],
        in range: DateInterval,
        calendar: Calendar
    ) -> [Date: Int] {
        var counts: [Date: Int] = [:]
        for event in events where !event.isCanceled {
            let start = CalendarItemDateResolver.eventDate(event.startDate, event: event, calendar: calendar)
            let end = CalendarItemDateResolver.eventDate(event.endDate, event: event, calendar: calendar)
            let lower = max(start, range.start)
            let upper = min(end, range.end)
            guard lower < upper else { continue }
            var date = calendar.startOfDay(for: lower)
            while date < upper {
                counts[date, default: 0] += 1
                guard let next = calendar.dateInterval(of: .day, for: date)?.end, next > date else { break }
                date = next
            }
        }
        return counts
    }

    static func scheduledReminderDayCounts(
        _ reminders: [EKReminder],
        in range: DateInterval,
        calendar: Calendar
    ) -> [Date: Int] {
        var counts: [Date: Int] = [:]
        for reminder in reminders where !reminder.isCompleted {
            guard !Task.isCancelled else { return [:] }
            if reminder.hasRecurrenceRules {
                var day = calendar.startOfDay(for: range.start)
                while day < range.end {
                    guard let next = calendar.dateInterval(of: .day, for: day)?.end, next > day else { break }
                    if Self.reminder(reminder, isDueWithin: day, windowEnd: next, calendar: calendar) {
                        counts[day, default: 0] += 1
                    }
                    day = next
                }
            } else if let due = CalendarItem.reminder(reminder).startDate(using: calendar) {
                let day = calendar.startOfDay(for: due)
                if day >= range.start, day < range.end {
                    counts[day, default: 0] += 1
                }
            }
        }
        return counts
    }

    func fetchReminders(
        for date: Date,
        enabledCalendarIDs: [String],
        calendar: Calendar? = nil
    ) async -> [EKReminder] {
        guard remindersAuthorized else { return [] }
        
        let calendar = CalendarItemDateResolver.snapshot(calendar ?? calendarProvider())
        let startOfDay = calendar.startOfDay(for: date)
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? startOfDay
        
        let calendarsToFetch: [EKCalendar]
        if enabledCalendarIDs.isEmpty {
            calendarsToFetch = reminderCalendars
        } else {
            calendarsToFetch = reminderCalendars.filter { enabledCalendarIDs.contains($0.calendarIdentifier) }
        }
        
        guard !calendarsToFetch.isEmpty else { return [] }
        
        // Keep the recurring-reminder start unbounded. The padded upper bound
        // covers civil dates represented in another zone before local filtering.
        let incompletePredicate = eventStore.predicateForIncompleteReminders(
            withDueDateStarting: nil,
            ending: CalendarItemDateResolver.reminderQueryEnd(after: endOfDay),
            calendars: calendarsToFetch
        )
        
        // Completion dates are absolute instants in the selected app day;
        // resolved due dates are checked after fetching.
        let completedPredicate = eventStore.predicateForCompletedReminders(
            withCompletionDateStarting: startOfDay,
            ending: endOfDay,
            calendars: calendarsToFetch
        )
        
        let store = eventStore
        
        async let incompleteResult = withCheckedContinuation { (continuation: CheckedContinuation<[EKReminder], Never>) in
            store.fetchReminders(matching: incompletePredicate) { reminders in
                continuation.resume(returning: reminders ?? [])
            }
        }
        
        async let completedResult = withCheckedContinuation { (continuation: CheckedContinuation<[EKReminder], Never>) in
            store.fetchReminders(matching: completedPredicate) { reminders in
                continuation.resume(returning: reminders ?? [])
            }
        }
        
        let (incomplete, completed) = await (incompleteResult, completedResult)
        
        let filteredIncomplete = incomplete.filter {
            Self.reminder($0, isDueOn: date, calendar: calendar)
        }
        let filteredCompleted = completed.filter {
            Self.reminder($0, isDueOn: date, calendar: calendar)
        }
        
        // Combine and deduplicate
        var seen = Set<String>()
        var result: [EKReminder] = []
        for reminder in filteredIncomplete + filteredCompleted {
            if seen.insert(reminder.calendarItemIdentifier).inserted {
                result.append(reminder)
            }
        }
        
        return result
    }
    
    /// Fetches board reminders, optionally merging completed items
    /// (all of them, or only those completed after the given window start).
    func fetchBoardReminders(
        enabledCalendarIDs: [String],
        includeCompleted: Bool,
        recentCompletedWindowStart: Date? = nil
    ) async -> [EKReminder] {
        guard remindersAuthorized else { return [] }

        let calendarsToFetch: [EKCalendar]
        if enabledCalendarIDs.isEmpty {
            calendarsToFetch = reminderCalendars
        } else {
            calendarsToFetch = reminderCalendars.filter { enabledCalendarIDs.contains($0.calendarIdentifier) }
        }

        guard !calendarsToFetch.isEmpty else { return [] }

        let store = eventStore

        // nil start/end fetches every incomplete reminder; the board needs the
        // full set, not a single-day window.
        let incompletePredicate = eventStore.predicateForIncompleteReminders(
            withDueDateStarting: nil,
            ending: nil,
            calendars: calendarsToFetch
        )

        let incomplete = await withCheckedContinuation { (continuation: CheckedContinuation<[EKReminder], Never>) in
            store.fetchReminders(matching: incompletePredicate) { reminders in
                continuation.resume(returning: reminders ?? [])
            }
        }

        guard includeCompleted || recentCompletedWindowStart != nil else { return incomplete }

        let completedPredicate = eventStore.predicateForCompletedReminders(
            withCompletionDateStarting: includeCompleted ? nil : recentCompletedWindowStart,
            ending: nil,
            calendars: calendarsToFetch
        )

        let completed = await withCheckedContinuation { (continuation: CheckedContinuation<[EKReminder], Never>) in
            store.fetchReminders(matching: completedPredicate) { reminders in
                continuation.resume(returning: reminders ?? [])
            }
        }

        var seen = Set<String>()
        var result: [EKReminder] = []
        for reminder in incomplete + completed {
            if seen.insert(reminder.calendarItemIdentifier).inserted {
                result.append(reminder)
            }
        }

        return result
    }

    func fetchCalendarItems(
        for date: Date,
        enabledCalendarIDs: [String],
        enabledReminderCalendarIDs: [String],
        showCalendarEvents: Bool,
        showReminders: Bool,
        calendar: Calendar? = nil
    ) async -> [CalendarItem] {
        let calendar = CalendarItemDateResolver.snapshot(calendar ?? calendarProvider())
        var items: [CalendarItem] = []

        if showCalendarEvents {
            let events = fetchEvents(for: date, calendar: calendar)
            let filteredEvents = events.filter { event in
                enabledCalendarIDs.isEmpty || enabledCalendarIDs.contains(event.calendar.calendarIdentifier)
            }
            items.append(contentsOf: filteredEvents.map { .event($0) })
        }

        if showReminders {
            let reminders = await fetchReminders(
                for: date,
                enabledCalendarIDs: enabledReminderCalendarIDs,
                calendar: calendar
            )
            items.append(contentsOf: reminders.map { .reminder($0) })
        }

        return items.sorted { item1, item2 in
            // All-day items come first
            if item1.isAllDay != item2.isAllDay {
                return item1.isAllDay
            }

            guard let date1 = item1.startDate(using: calendar),
                  let date2 = item2.startDate(using: calendar) else {
                return item1.startDate(using: calendar) != nil
            }

            // Compare by time-of-day so overdue reminders sort alongside
            // today's items with the same displayed time.
            let c1 = calendar.dateComponents([.hour, .minute], from: date1)
            let c2 = calendar.dateComponents([.hour, .minute], from: date2)
            let t1 = (c1.hour ?? 0) * 60 + (c1.minute ?? 0)
            let t2 = (c2.hour ?? 0) * 60 + (c2.minute ?? 0)
            return t1 < t2
        }
    }
    
    /// Fetches [pastStart, futureEnd) items (events plus optional timed
    /// incomplete reminders), ascending by start date. Multi-day events that
    /// started before pastStart are excluded so they show only once; ended
    /// events inside the window stay for history browsing. Recurring
    /// reminders use the per-day approximation below.
    func fetchUpcomingCalendarItems(
        pastStart: Date,
        futureEnd: Date,
        enabledCalendarIDs: [String],
        includeReminders: Bool,
        enabledReminderCalendarIDs: [String],
        calendar: Calendar? = nil,
        includeEvents: Bool = true
    ) async -> [CalendarItem] {
        let calendar = CalendarItemDateResolver.snapshot(calendar ?? calendarProvider())
        guard pastStart < futureEnd else { return [] }
        var items: [CalendarItem] = []

        if includeEvents && isAuthorized {
            let queryWindow = CalendarItemDateResolver.queryWindow(
                from: pastStart,
                through: futureEnd,
                calendar: calendar
            )
            let predicate = eventStore.predicateForEvents(
                withStart: queryWindow.start,
                end: queryWindow.end,
                calendars: nil
            )
            let events = eventStore.events(matching: predicate).filter {
                Self.event(
                    $0,
                    isWithinUpcomingWindow: pastStart,
                    enabledCalendarIDs: enabledCalendarIDs,
                    windowEnd: futureEnd,
                    calendar: calendar
                )
            }
            items.append(contentsOf: events.map { .event($0) })
        }

        if includeReminders {
            let reminders = await fetchUpcomingReminders(
                from: pastStart,
                through: futureEnd,
                enabledCalendarIDs: enabledReminderCalendarIDs,
                calendar: calendar
            )
            items.append(contentsOf: reminders.map { .reminder($0) })
        }

        return items.sorted {
            ($0.startDate(using: calendar) ?? .distantFuture)
                < ($1.startDate(using: calendar) ?? .distantFuture)
        }
    }

    /// Fetches incomplete timed reminders in the window, deduplicated by
    /// calendarItemIdentifier. The predicate starts at nil so recurring
    /// reminders based before the window are returned and filtered locally.
    private func fetchUpcomingReminders(
        from windowStart: Date,
        through windowEnd: Date,
        enabledCalendarIDs: [String],
        calendar: Calendar
    ) async -> [EKReminder] {
        guard remindersAuthorized else { return [] }

        let calendarsToFetch: [EKCalendar]
        if enabledCalendarIDs.isEmpty {
            calendarsToFetch = reminderCalendars
        } else {
            calendarsToFetch = reminderCalendars.filter {
                enabledCalendarIDs.contains($0.calendarIdentifier)
            }
        }

        guard !calendarsToFetch.isEmpty else { return [] }

        let predicate = eventStore.predicateForIncompleteReminders(
            withDueDateStarting: nil,
            ending: CalendarItemDateResolver.reminderQueryEnd(after: windowEnd),
            calendars: calendarsToFetch
        )

        let store = eventStore
        let reminders: [EKReminder] = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { result in
                continuation.resume(returning: result ?? [])
            }
        }

        var seen = Set<String>()
        return reminders.filter { reminder in
            guard !reminder.isCompleted else { return false }
            guard Self.reminder(
                reminder,
                isDueWithin: windowStart,
                windowEnd: windowEnd,
                calendar: calendar
            ) else {
                return false
            }
            return seen.insert(reminder.calendarItemIdentifier).inserted
        }
    }

    /// Whether the event belongs in the upcoming list. Both bounds must be at
    /// or after windowStart so multi-day events started earlier are excluded
    /// (and pathologically long data ending before the window is dropped).
    /// An event without a calendar (test fixtures) only matches the
    /// "all calendars" semantics.
    static func event(
        _ event: EKEvent,
        isWithinUpcomingWindow windowStart: Date,
        enabledCalendarIDs: [String],
        windowEnd: Date? = nil,
        calendar: Calendar = .autoupdatingCurrent
    ) -> Bool {
        let startDate = CalendarItemDateResolver.eventDate(event.startDate, event: event, calendar: calendar)
        let endDate = CalendarItemDateResolver.eventDate(event.endDate, event: event, calendar: calendar)
        guard startDate >= windowStart,
              endDate > windowStart,
              windowEnd.map({ startDate < $0 }) ?? true else {
            return false
        }
        guard let calendarID = event.calendar?.calendarIdentifier else {
            return enabledCalendarIDs.isEmpty
        }
        return enabledCalendarIDs.isEmpty || enabledCalendarIDs.contains(calendarID)
    }

    static func event(_ event: EKEvent, isOn date: Date, calendar: Calendar) -> Bool {
        let dayStart = calendar.startOfDay(for: date)
        guard let dayEnd = calendar.dateInterval(of: .day, for: dayStart)?.end else { return false }
        let startDate = CalendarItemDateResolver.eventDate(event.startDate, event: event, calendar: calendar)
        let endDate = CalendarItemDateResolver.eventDate(event.endDate, event: event, calendar: calendar)
        return startDate < dayEnd && endDate > dayStart
    }

    /// Whether the reminder falls in [windowStart, windowEnd). Recurring
    /// reminders are expanded per-day from the later of base due date and
    /// window start (reusing isOccurrence); excluded dates are not handled,
    /// so the result is a daily approximation.
    static func reminder(
        _ reminder: EKReminder,
        isDueWithin windowStart: Date,
        windowEnd: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> Bool {
        guard let components = reminder.dueDateComponents,
              let dueDate = CalendarItemDateResolver.reminderDate(from: components, calendar: calendar),
              windowStart < windowEnd else {
            return false
        }

        guard let rules = reminder.recurrenceRules, !rules.isEmpty else {
            return dueDate >= windowStart && dueDate < windowEnd
        }

        // Fixed-zone recurrences keep their source wall time across DST. Only
        // their resulting instants are compared with the app's window.
        var recurrenceCalendar = calendar
        let includesTime = components.hour != nil || components.minute != nil || components.second != nil
        if includesTime, let timeZone = components.timeZone {
            recurrenceCalendar = components.calendar ?? calendar
            recurrenceCalendar.timeZone = timeZone
        }
        let dueStart = recurrenceCalendar.startOfDay(for: dueDate)
        var day = recurrenceCalendar.startOfDay(for: max(dueDate, windowStart))
        let lastDay = recurrenceCalendar.startOfDay(for: windowEnd)
        let timeComponents = recurrenceCalendar.dateComponents([.hour, .minute, .second], from: dueDate)

        while day <= lastDay {
            var occurrenceComponents = recurrenceCalendar.dateComponents([.era, .year, .month, .day], from: day)
            occurrenceComponents.hour = timeComponents.hour
            occurrenceComponents.minute = timeComponents.minute
            occurrenceComponents.second = timeComponents.second
            let occurrenceDate = recurrenceCalendar.date(from: occurrenceComponents) ?? day
            if occurrenceDate >= windowStart,
               occurrenceDate < windowEnd,
               rules.contains(where: {
                isOccurrence(of: $0, fromDate: dueStart, toDate: day, calendar: recurrenceCalendar)
            }) {
                return true
            }
            guard let nextDay = recurrenceCalendar.date(byAdding: .day, value: 1, to: day) else {
                break
            }
            day = nextDay
        }

        return false
    }

    func calendar(withIdentifier identifier: String) -> EKCalendar? {
        return calendars.first { $0.calendarIdentifier == identifier }
    }

    func calendarItem(withIdentifier identifier: String) -> EKCalendarItem? {
        eventStore.calendarItem(withIdentifier: identifier)
    }
    
    func toggleReminderCompletion(_ reminder: EKReminder) throws {
        reminder.isCompleted.toggle()
        do {
            try eventStore.save(reminder, commit: true)
        } catch {
            // EventKit changes completionDate along with isCompleted.
            reminder.rollback()
            throw error
        }
    }
    
    func reminderCalendar(withIdentifier identifier: String) -> EKCalendar? {
        return reminderCalendars.first { $0.calendarIdentifier == identifier }
    }

    var writableCalendars: [EKCalendar] {
        calendars.filter(\.allowsContentModifications)
    }

    var writableReminderCalendars: [EKCalendar] {
        reminderCalendars.filter(\.allowsContentModifications)
    }

    static func reminder(_ reminder: EKReminder, isDueOn date: Date, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        let targetStart = calendar.startOfDay(for: date)
        guard let targetEnd = calendar.date(byAdding: .day, value: 1, to: targetStart) else { return false }
        return Self.reminder(reminder, isDueWithin: targetStart, windowEnd: targetEnd, calendar: calendar)
    }

    private static func isOccurrence(
        of rule: EKRecurrenceRule,
        fromDate baseDate: Date,
        toDate targetDate: Date,
        calendar: Calendar
    ) -> Bool {
        let interval = max(rule.interval, 1)
        let daysBetween = calendar.dateComponents([.day], from: baseDate, to: targetDate).day ?? 0

        switch rule.frequency {
        case .daily:
            guard daysBetween >= 0 && daysBetween % interval == 0 else { return false }
            if let end = rule.recurrenceEnd {
                if end.occurrenceCount > 0 {
                    let occurrenceNumber = daysBetween / interval + 1
                    guard occurrenceNumber <= end.occurrenceCount else { return false }
                } else if let endDate = end.endDate {
                    guard targetDate <= calendar.startOfDay(for: endDate) else { return false }
                }
            }
            return true
        case .weekly:
            guard daysBetween >= 0 else { return false }
            var weekCalendar = calendar
            if (1...7).contains(rule.firstDayOfTheWeek) {
                weekCalendar.firstWeekday = rule.firstDayOfTheWeek
            }
            guard let baseWeek = weekCalendar.dateInterval(of: .weekOfYear, for: baseDate)?.start,
                  let targetWeek = weekCalendar.dateInterval(of: .weekOfYear, for: targetDate)?.start,
                  let weeksBetween = weekCalendar.dateComponents([.weekOfYear], from: baseWeek, to: targetWeek).weekOfYear,
                  weeksBetween >= 0 && weeksBetween % interval == 0 else { return false }

            let baseWeekday = calendar.component(.weekday, from: baseDate)
            let targetWeekday = calendar.component(.weekday, from: targetDate)
            let selectedWeekdays = rule.daysOfTheWeek?.map { $0.dayOfTheWeek.rawValue } ?? []
            let weekdays = Set(selectedWeekdays.isEmpty ? [baseWeekday] : selectedWeekdays)
            guard weekdays.contains(targetWeekday) else { return false }

            if let end = rule.recurrenceEnd {
                if end.occurrenceCount > 0 {
                    // Skip matching weekdays before the start in the first week.
                    // Each complete active week contributes every selected weekday.
                    let firstWeekday = weekCalendar.firstWeekday
                    let offset = { (weekday: Int) in (weekday - firstWeekday + 7) % 7 }
                    let baseOffset = offset(baseWeekday)
                    let targetOffset = offset(targetWeekday)
                    let beforeBase = weekdays.filter { offset($0) < baseOffset }.count
                    let throughTarget = weekdays.filter { offset($0) <= targetOffset }.count
                    let occurrenceNumber = (weeksBetween / interval) * weekdays.count
                        + throughTarget - beforeBase
                    guard occurrenceNumber <= end.occurrenceCount else { return false }
                } else if let endDate = end.endDate {
                    guard targetDate <= calendar.startOfDay(for: endDate) else { return false }
                }
            }
            return true
        case .monthly:
            guard daysBetween >= 0,
                  let baseMonth = calendar.dateInterval(of: .month, for: baseDate)?.start,
                  let targetMonth = calendar.dateInterval(of: .month, for: targetDate)?.start,
                  let monthsBetween = calendar.dateComponents([.month], from: baseMonth, to: targetMonth).month,
                  monthsBetween >= 0 && monthsBetween % interval == 0 else { return false }

            let baseDay = calendar.component(.day, from: baseDate)
            let targetDay = calendar.component(.day, from: targetDate)
            let configuredDays = rule.daysOfTheMonth?.map { $0.intValue } ?? []
            let selectedDays = configuredDays.isEmpty ? [baseDay] : configuredDays
            let positions = rule.setPositions?.map { $0.intValue } ?? []
            func matchingDays(in month: Date) -> Set<Int> {
                guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
                let validDays = Set(selectedDays.compactMap { value -> Int? in
                    let day = value < 0 ? range.upperBound + value : value
                    return range.contains(day) ? day : nil
                }).sorted()
                guard !positions.isEmpty else { return Set(validDays) }
                return Set(positions.compactMap { position in
                    let index = position > 0 ? position - 1 : validDays.count + position
                    return validDays.indices.contains(index) ? validDays[index] : nil
                })
            }

            let targetDays = matchingDays(in: targetMonth)
            guard targetDays.contains(targetDay) else { return false }
            guard let end = rule.recurrenceEnd else { return true }
            let limit = end.occurrenceCount
            guard limit > 0 else {
                return end.endDate.map { targetDate <= calendar.startOfDay(for: $0) } ?? true
            }

            // Only actual dates in active months count, not the months themselves.
            // Normalize and deduplicate aliases such as 31 and -1 before counting.
            var remaining = limit
            for offset in stride(from: 0, to: monthsBetween, by: interval) {
                guard let month = calendar.date(byAdding: .month, value: offset, to: baseMonth) else { return false }
                let days = matchingDays(in: month)
                remaining -= offset == 0 ? days.filter { $0 >= baseDay }.count : days.count
                guard remaining > 0 else { return false }
            }
            return targetDays.filter { $0 <= targetDay && (monthsBetween > 0 || $0 >= baseDay) }.count <= remaining
        case .yearly:
            let baseYear = calendar.component(.year, from: baseDate)
            let targetYear = calendar.component(.year, from: targetDate)
            let yearsBetween = targetYear - baseYear
            guard yearsBetween >= 0 && yearsBetween % interval == 0 else { return false }
            if let end = rule.recurrenceEnd {
                if end.occurrenceCount > 0 {
                    let occurrenceNumber = yearsBetween / interval + 1
                    guard occurrenceNumber <= end.occurrenceCount else { return false }
                } else if let endDate = end.endDate {
                    guard targetDate <= calendar.startOfDay(for: endDate) else { return false }
                }
            }
            if let months = rule.monthsOfTheYear, !months.isEmpty {
                let targetMonth = calendar.component(.month, from: targetDate)
                return months.contains { $0.intValue == targetMonth }
            }
            return calendar.component(.month, from: baseDate) == calendar.component(.month, from: targetDate)
                && calendar.component(.day, from: baseDate) == calendar.component(.day, from: targetDate)
        @unknown default:
            return false
        }
    }

    func createEvent(_ request: CalendarEventCreationRequest) throws -> EKEvent {
        guard isAuthorized else {
            throw NSError(
                domain: "CalendarPro.EventCreation",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: L("Calendar Access Required")]
            )
        }

        guard let calendar = calendar(withIdentifier: request.calendarIdentifier),
              calendar.allowsContentModifications else {
            throw NSError(
                domain: "CalendarPro.EventCreation",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: L("No writable calendar is available.")]
            )
        }

        try request.validateSchedule()

        let event = EKEvent(eventStore: eventStore)
        event.calendar = calendar
        event.title = request.title.trimmingCharacters(in: .whitespacesAndNewlines)
        request.applySchedule(to: event, isNew: true)
        event.notes = normalizedOptionalText(request.notes)
        event.location = normalizedOptionalText(request.location)
        event.url = request.url

        try eventStore.save(event, span: .thisEvent, commit: true)
        return event
    }

    /// Stage the whole batch in a separate store. On failure its pending
    /// changes are discarded without invalidating the open editor's objects.
    func createLeavePlaceholders(
        for opportunity: VacationOpportunity, calendarIdentifier: String, calendar: Calendar
    ) throws -> Int {
        guard authorizationStatus == .fullAccess, EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            throw NSError(domain: "CalendarPro.EventCreation", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: L("Calendar Access Required")])
        }
        let store = EKEventStore()
        guard let target = store.calendar(withIdentifier: calendarIdentifier),
              target.allowsContentModifications, target.allowedEntityTypes.contains(.event) else {
            throw NSError(domain: "CalendarPro.EventCreation", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: L("No writable calendar is available.")])
        }

        let requests = try opportunity.placeholderRequests(calendarIdentifier: calendarIdentifier, calendar: calendar)
        guard let start = requests.first?.startDate, let end = requests.last?.endDate else { return 0 }
        // Check only this destination, using the same fresh store that will commit.
        let window = CalendarItemDateResolver.queryWindow(from: start, through: end, calendar: calendar)
        let predicate = store.predicateForEvents(withStart: window.start, end: window.end, calendars: [target])
        let missing = Self.missingLeaveRequests(requests, existing: store.events(matching: predicate))
        for request in missing {
            let event = EKEvent(eventStore: store)
            event.calendar = target
            Self.applyLeavePlaceholder(request, to: event)
            try store.save(event, span: .thisEvent, commit: false)
        }
        if !missing.isEmpty { try store.commit() }
        return missing.count
    }

    static func applyLeavePlaceholder(_ request: CalendarEventCreationRequest, to event: EKEvent) {
        event.title = request.title
        // The exclusive next day can start at 01:00 in the display zone.
        // EventKit would include that day after rebasing to a zone with a
        // regular midnight. Assign its normalized inclusive end only here.
        var normalized = request
        normalized.endDate = request.endDate.addingTimeInterval(-1)
        normalized.applySchedule(to: event, isNew: true)
    }

    static func missingLeaveRequests(
        _ requests: [CalendarEventCreationRequest], existing: [EKEvent]
    ) -> [CalendarEventCreationRequest] {
        requests.filter { request in
            !existing.contains { event in
                event.isAllDay && !event.isCanceled && event.title == request.title
                    && event.calendar?.calendarIdentifier == request.calendarIdentifier
                    && Self.event(event, isOn: request.startDate, calendar: request.calendar)
            }
        }
    }

    @discardableResult
    func updateEvent(_ event: EKEvent, with request: CalendarEventCreationRequest) throws -> EKEvent {
        guard isAuthorized else {
            throw NSError(
                domain: "CalendarPro.EventUpdate",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: L("Calendar Access Required")]
            )
        }

        guard let calendar = calendar(withIdentifier: request.calendarIdentifier),
              calendar.allowsContentModifications else {
            throw NSError(
                domain: "CalendarPro.EventUpdate",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: L("No writable calendar is available.")]
            )
        }

        try request.validateSchedule()

        event.calendar = calendar
        event.title = request.title.trimmingCharacters(in: .whitespacesAndNewlines)
        request.applySchedule(to: event)
        event.notes = normalizedOptionalText(request.notes)
        event.location = normalizedOptionalText(request.location)
        event.url = request.url

        try eventStore.save(event, span: .thisEvent, commit: true)
        return event
    }

    func deleteEvent(_ event: EKEvent) throws {
        guard isAuthorized else {
            throw NSError(
                domain: "CalendarPro.EventDelete",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: L("Calendar Access Required")]
            )
        }

        try eventStore.remove(event, span: .thisEvent, commit: true)
    }

    func createReminder(_ request: ReminderCreationRequest) throws -> EKReminder {
        guard remindersAuthorized else {
            throw NSError(
                domain: "CalendarPro.ReminderCreation",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: L("Reminders Access Required")]
            )
        }

        guard let calendar = reminderCalendar(withIdentifier: request.calendarIdentifier),
              calendar.allowsContentModifications else {
            throw NSError(
                domain: "CalendarPro.ReminderCreation",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: L("No writable reminder list is available.")]
            )
        }

        let reminder = EKReminder(eventStore: eventStore)
        reminder.calendar = calendar
        reminder.title = request.title.trimmingCharacters(in: .whitespacesAndNewlines)
        reminder.notes = normalizedOptionalText(request.notes)
        request.applySchedule(to: reminder, isNew: true)

        try eventStore.save(reminder, commit: true)
        return reminder
    }

    func updateReminder(_ reminder: EKReminder, with request: ReminderCreationRequest) throws {
        guard remindersAuthorized else {
            throw NSError(
                domain: "CalendarPro.ReminderUpdate",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: L("Reminders Access Required")]
            )
        }

        guard let calendar = reminderCalendar(withIdentifier: request.calendarIdentifier),
              calendar.allowsContentModifications else {
            throw NSError(
                domain: "CalendarPro.ReminderUpdate",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: L("No writable reminder list is available.")]
            )
        }

        reminder.calendar = calendar
        reminder.title = request.title.trimmingCharacters(in: .whitespacesAndNewlines)
        reminder.notes = normalizedOptionalText(request.notes)
        request.applySchedule(to: reminder)

        do {
            try eventStore.save(reminder, commit: true)
        } catch {
            reminder.rollback()
            throw error
        }
    }

    func deleteReminder(_ reminder: EKReminder) throws {
        guard remindersAuthorized else {
            throw NSError(
                domain: "CalendarPro.ReminderDelete",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: L("Reminders Access Required")]
            )
        }

        try eventStore.remove(reminder, commit: true)
    }

    private func normalizedOptionalText(_ text: String?) -> String? {
        let normalized = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return normalized.isEmpty ? nil : normalized
    }
    
    @objc private func handleStoreChanged(_ notification: Notification) {
        debounceTask?.cancel()
        debounceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            checkAuthorizationStatus()
            fetchCalendars()
            fetchReminderCalendars()
            storeChangeRevision += 1
        }
    }
}
