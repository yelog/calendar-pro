import EventKit
import Foundation

@MainActor
protocol MCPScheduleStore: AnyObject {
    func listSources() async throws -> MCPListSourcesResultDTO
    func today(
        now: Date,
        includeEvents: Bool,
        includeReminders: Bool,
        includeCompletedReminders: Bool,
        sourceIDs: [String]?,
        limit: Int
    ) async throws -> MCPQueryResultDTO
    func search(
        query: String?,
        from: Date,
        to: Date,
        kinds: Set<MCPScheduleKind>,
        includeCompletedReminders: Bool,
        sourceIDs: [String]?,
        limit: Int
    ) async throws -> MCPQueryResultDTO
    func item(kind: MCPScheduleKind, id: String) async throws -> MCPScheduleItemDTO
}

@MainActor
protocol MCPWritableScheduleStore: MCPScheduleStore {
    func createEvent(_ input: MCPCreateEventInput) async throws -> MCPScheduleItemDTO
    func updateEvent(_ input: MCPUpdateEventInput) async throws -> MCPScheduleItemDTO
    func createReminder(_ input: MCPCreateReminderInput) async throws -> MCPScheduleItemDTO
    func updateReminder(_ input: MCPUpdateReminderInput) async throws -> MCPScheduleItemDTO
    func setReminderCompleted(
        id: String,
        completed: Bool,
        expectedVersion: String
    ) async throws -> MCPScheduleItemDTO
    func deletePreview(
        kind: MCPScheduleKind,
        id: String,
        expectedVersion: String
    ) async throws -> MCPScheduleItemDTO
    func delete(
        kind: MCPScheduleKind,
        id: String,
        expectedVersion: String
    ) async throws -> MCPDeleteResultDTO
}

@MainActor
final class MCPEventKitScheduleStore: MCPWritableScheduleStore {
    private let eventService: EventService
    private let calendarProvider: () -> Calendar
    private let policy: MCPAccessPolicy
    private let writeGuard: MCPWriteGuard

    init(
        eventService: EventService,
        policy: MCPAccessPolicy,
        calendarProvider: @escaping () -> Calendar
    ) {
        self.eventService = eventService
        self.policy = policy
        self.writeGuard = MCPWriteGuard(policy: policy)
        self.calendarProvider = calendarProvider
    }

    func listSources() async throws -> MCPListSourcesResultDTO {
        eventService.checkAuthorizationStatus()
        eventService.fetchCalendars()
        eventService.fetchReminderCalendars()

        let eventCalendars = eventService.calendars.map { calendar in
            MCPSourceDTO(
                id: calendar.calendarIdentifier,
                title: calendar.title,
                accountTitle: calendar.source?.title,
                kind: .event,
                writable: calendar.allowsContentModifications,
                allowed: policy.sourceAllowed(kind: .event, id: calendar.calendarIdentifier)
            )
        }
        let reminderLists = eventService.reminderCalendars.map { calendar in
            MCPSourceDTO(
                id: calendar.calendarIdentifier,
                title: calendar.title,
                accountTitle: calendar.source?.title,
                kind: .reminder,
                writable: calendar.allowsContentModifications,
                allowed: policy.sourceAllowed(kind: .reminder, id: calendar.calendarIdentifier)
            )
        }

        return MCPListSourcesResultDTO(
            eventCalendars: eventCalendars,
            reminderLists: reminderLists,
            eventAccess: authorizationValue(
                authorized: eventService.isAuthorized,
                status: eventService.authorizationStatus
            ),
            reminderAccess: authorizationValue(
                authorized: eventService.remindersAuthorized,
                status: eventService.reminderAuthorizationStatus
            ),
            writeMode: policy.preferences.writeMode.rawValue,
            deleteEnabled: policy.preferences.writeMode == .readWrite && policy.preferences.allowsDelete
        )
    }

    func today(
        now: Date,
        includeEvents: Bool,
        includeReminders: Bool,
        includeCompletedReminders: Bool,
        sourceIDs: [String]?,
        limit: Int
    ) async throws -> MCPQueryResultDTO {
        let calendar = CalendarItemDateResolver.snapshot(calendarProvider())
        let dayStart = calendar.startOfDay(for: now)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
            throw MCPStoreError(code: .invalidSchedule, message: "Unable to resolve today's date range.")
        }

        if includeEvents { try ensureEventAccess() }
        if includeReminders { try ensureReminderAccess() }
        if includeReminders { eventService.fetchReminderCalendars() }
        try validateSourceIDs(
            sourceIDs,
            includeEvents: includeEvents,
            includeReminders: includeReminders
        )

        var items: [MCPScheduleItemDTO] = []
        if includeEvents {
            let events = eventService.fetchEvents(for: dayStart, calendar: calendar)
                .filter { event in
                    let id = event.calendar.calendarIdentifier
                    return policy.sourceAllowed(kind: .event, id: id)
                        && sourceIDs.map { $0.contains(id) } ?? true
                }
            items.append(contentsOf: events.map { makeEventDTO($0, calendar: calendar) })
        }

        if includeReminders {
            let reminders = await eventService.fetchReminders(
                for: dayStart,
                enabledCalendarIDs: [],
                calendar: calendar
            ).filter { reminder in
                let id = reminder.calendar.calendarIdentifier
                let matchesCompletion = includeCompletedReminders || !reminder.isCompleted
                return matchesCompletion
                    && policy.sourceAllowed(kind: .reminder, id: id)
                    && (sourceIDs.map { $0.contains(id) } ?? true)
            }
            items.append(contentsOf: reminders.map { makeReminderDTO($0, calendar: calendar) })
        }

        let sorted = sort(items)
        return MCPQueryResultDTO(
            items: Array(sorted.prefix(limit)),
            searchedFrom: dayStart,
            searchedTo: dayEnd,
            timeZoneIdentifier: calendar.timeZone.identifier,
            truncated: sorted.count > limit,
            nextCursor: nil,
            searchBasis: "event_overlap_and_reminder_due_date"
        )
    }

    func search(
        query: String?,
        from: Date,
        to: Date,
        kinds: Set<MCPScheduleKind>,
        includeCompletedReminders: Bool,
        sourceIDs: [String]?,
        limit: Int
    ) async throws -> MCPQueryResultDTO {
        guard from < to else {
            throw MCPStoreError(code: .invalidSchedule, message: "The search end must be after the start.")
        }

        let wantsEvents = kinds.isEmpty || kinds.contains(.event)
        let wantsReminders = kinds.isEmpty || kinds.contains(.reminder)
        guard wantsEvents || wantsReminders else {
            throw MCPStoreError(code: .noSearchableSources, message: "No searchable schedule kinds were selected.")
        }

        let calendar = CalendarItemDateResolver.snapshot(calendarProvider())
        if wantsEvents { try ensureEventAccess() }
        if wantsReminders { try ensureReminderAccess() }
        if wantsEvents { eventService.fetchCalendars() }
        if wantsReminders { eventService.fetchReminderCalendars() }
        try validateSourceIDs(
            sourceIDs,
            includeEvents: wantsEvents,
            includeReminders: wantsReminders
        )

        var eventIDs: [String] = []
        var reminderIDs: [String] = []
        if let sourceIDs {
            eventIDs = sourceIDs.filter { policy.sourceAllowed(kind: .event, id: $0) }
            reminderIDs = sourceIDs.filter { policy.sourceAllowed(kind: .reminder, id: $0) }
        } else {
            eventIDs = eventService.calendars
                .map(\.calendarIdentifier)
                .filter { policy.sourceAllowed(kind: .event, id: $0) }
            reminderIDs = eventService.reminderCalendars
                .map(\.calendarIdentifier)
                .filter { policy.sourceAllowed(kind: .reminder, id: $0) }
        }

        let rawItems = await eventService.fetchUpcomingCalendarItems(
            pastStart: from,
            futureEnd: to,
            enabledCalendarIDs: wantsEvents ? eventIDs : [],
            includeReminders: wantsReminders,
            enabledReminderCalendarIDs: wantsReminders ? reminderIDs : [],
            calendar: calendar,
            includeEvents: wantsEvents
        )

        let keyword = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let filtered = rawItems.compactMap { item -> MCPScheduleItemDTO? in
            let dto: MCPScheduleItemDTO
            switch item {
            case let .event(event):
                guard policy.sourceAllowed(kind: .event, id: event.calendar.calendarIdentifier) else { return nil }
                dto = makeEventDTO(event, calendar: calendar)
            case let .reminder(reminder):
                guard policy.sourceAllowed(kind: .reminder, id: reminder.calendar.calendarIdentifier) else { return nil }
                guard includeCompletedReminders || !reminder.isCompleted else { return nil }
                dto = makeReminderDTO(reminder, calendar: calendar)
            }

            guard keyword.isEmpty || matches(keyword: keyword, item: item) else { return nil }
            return dto
        }

        let sorted = sort(filtered)
        return MCPQueryResultDTO(
            items: Array(sorted.prefix(limit)),
            searchedFrom: from,
            searchedTo: to,
            timeZoneIdentifier: calendar.timeZone.identifier,
            truncated: sorted.count > limit,
            nextCursor: nil,
            searchBasis: "event_start_date_and_reminder_due_date"
        )
    }

    func item(kind: MCPScheduleKind, id: String) async throws -> MCPScheduleItemDTO {
        switch kind {
        case .event:
            try ensureEventAccess()
        case .reminder:
            try ensureReminderAccess()
        }
        guard let item = eventService.calendarItem(withIdentifier: id) else {
            throw MCPStoreError(code: .itemNotFound, message: "The requested schedule item no longer exists.")
        }

        let calendar = CalendarItemDateResolver.snapshot(calendarProvider())
        switch (kind, item) {
        case let (.event, event as EKEvent):
            guard policy.sourceAllowed(kind: .event, id: event.calendar.calendarIdentifier) else {
                throw MCPStoreError(code: .sourceNotAllowed, message: "The event's calendar is not allowed for MCP.")
            }
            return makeEventDTO(event, calendar: calendar)
        case let (.reminder, reminder as EKReminder):
            guard policy.sourceAllowed(kind: .reminder, id: reminder.calendar.calendarIdentifier) else {
                throw MCPStoreError(code: .sourceNotAllowed, message: "The reminder's list is not allowed for MCP.")
            }
            return makeReminderDTO(reminder, calendar: calendar)
        default:
            throw MCPStoreError(code: .itemNotFound, message: "The schedule item kind does not match its ID.")
        }
    }

    func createEvent(_ input: MCPCreateEventInput) async throws -> MCPScheduleItemDTO {
        try writeGuard.ensureWriteEnabled()
        try ensureEventAccess()
        let calendar = try writableEventCalendar(id: input.calendarID)
        var displayCalendar = CalendarItemDateResolver.snapshot(calendarProvider())
        if let identifier = input.timeZoneIdentifier,
           let timeZone = TimeZone(identifier: identifier) {
            displayCalendar.timeZone = timeZone
        }

        let schedule = CalendarEventScheduleDraft(
            startDate: input.startAt,
            endDate: input.endAt,
            isAllDay: input.allDay,
            calendar: displayCalendar
        )
        let request = try CalendarEventCreationRequest.make(
            title: input.title,
            calendarIdentifier: calendar.calendarIdentifier,
            schedule: schedule,
            notes: input.notes,
            calendar: displayCalendar,
            location: input.location,
            url: input.url
        )
        let event = try eventService.createEvent(request)
        return makeEventDTO(event, calendar: CalendarItemDateResolver.snapshot(calendarProvider()))
    }

    func updateEvent(_ input: MCPUpdateEventInput) async throws -> MCPScheduleItemDTO {
        try writeGuard.ensureWriteEnabled()
        try ensureEventAccess()
        guard let item = eventService.calendarItem(withIdentifier: input.id),
              let event = item as? EKEvent else {
            throw MCPStoreError(code: .itemNotFound, message: "The requested event no longer exists.")
        }

        try writeGuard.ensureSourceWritable(
            kind: .event,
            id: event.calendar.calendarIdentifier,
            writable: event.calendar.allowsContentModifications
        )
        try writeGuard.ensureExpectedVersion(expected: input.expectedVersion, current: version(of: event))

        let destinationID = input.patch.calendarID ?? event.calendar.calendarIdentifier
        let destination = try writableEventCalendar(id: destinationID)
        let displayCalendar = CalendarItemDateResolver.snapshot(calendarProvider())
        let editing = CalendarEventCreationRequest.makeEditing(event, calendar: displayCalendar)
        let notes = input.patch.notes.map { $0.value } ?? editing.notes
        let location = input.patch.location.map { $0.value } ?? editing.location
        let url = input.patch.url.map { $0.value } ?? editing.url
        let request = CalendarEventCreationRequest(
            title: input.patch.title ?? editing.title,
            calendarIdentifier: destination.calendarIdentifier,
            startDate: input.patch.startAt ?? editing.startDate,
            endDate: input.patch.endAt ?? editing.endDate,
            isAllDay: input.patch.allDay ?? editing.isAllDay,
            notes: notes,
            calendar: displayCalendar,
            datesChanged: input.patch.changesDates,
            location: location,
            url: url
        )
        do {
            try request.validateSchedule()
        } catch {
            throw MCPStoreError(code: .invalidSchedule, message: "The event end must be after its start.")
        }

        if input.patch.title == nil,
           input.patch.calendarID == nil,
           input.patch.startAt == nil,
           input.patch.endAt == nil,
           input.patch.allDay == nil,
           input.patch.notes == nil,
           input.patch.location == nil,
           input.patch.url == nil {
            return makeEventDTO(event, calendar: displayCalendar)
        }

        let updated = try eventService.updateEvent(event, with: request)
        return makeEventDTO(updated, calendar: displayCalendar)
    }

    func createReminder(_ input: MCPCreateReminderInput) async throws -> MCPScheduleItemDTO {
        try writeGuard.ensureWriteEnabled()
        try ensureReminderAccess()
        let list = try writableReminderCalendar(id: input.reminderListID)
        let calendar = CalendarItemDateResolver.snapshot(calendarProvider())
        let request = ReminderCreationRequest(
            title: input.title,
            calendarIdentifier: list.calendarIdentifier,
            dueDate: input.dueAt ?? Date(),
            includesTime: input.includesTime,
            notes: input.notes,
            calendar: calendar,
            hasDueDate: input.dueAt != nil
        )
        let reminder = try eventService.createReminder(request)
        return makeReminderDTO(reminder, calendar: calendar)
    }

    func updateReminder(_ input: MCPUpdateReminderInput) async throws -> MCPScheduleItemDTO {
        try writeGuard.ensureWriteEnabled()
        try ensureReminderAccess()
        guard let item = eventService.calendarItem(withIdentifier: input.id),
              let reminder = item as? EKReminder else {
            throw MCPStoreError(code: .itemNotFound, message: "The requested reminder no longer exists.")
        }

        try writeGuard.ensureSourceWritable(
            kind: .reminder,
            id: reminder.calendar.calendarIdentifier,
            writable: reminder.calendar.allowsContentModifications
        )
        try writeGuard.ensureExpectedVersion(expected: input.expectedVersion, current: version(of: reminder))

        let destinationID = input.patch.reminderListID ?? reminder.calendar.calendarIdentifier
        let destination = try writableReminderCalendar(id: destinationID)
        let calendar = CalendarItemDateResolver.snapshot(calendarProvider())
        let currentDueDate = reminder.dueDateComponents.flatMap {
            CalendarItemDateResolver.reminderDate(from: $0, calendar: calendar)
        }
        let currentIncludesTime = reminder.dueDateComponents.map {
            $0.hour != nil || $0.minute != nil || $0.second != nil
        } ?? false
        let duePatch = input.patch.dueAt
        let notes = input.patch.notes.map { $0.value } ?? reminder.notes
        let request = ReminderCreationRequest(
            title: input.patch.title ?? reminder.title ?? "",
            calendarIdentifier: destination.calendarIdentifier,
            dueDate: duePatch?.value ?? currentDueDate ?? Date(),
            includesTime: input.patch.includesTime ?? currentIncludesTime,
            notes: notes,
            calendar: calendar,
            datesChanged: duePatch != nil || input.patch.includesTime != nil,
            hasDueDate: duePatch?.value != nil || (duePatch == nil && reminder.dueDateComponents != nil)
        )

        if input.patch.title == nil,
           input.patch.reminderListID == nil,
           input.patch.dueAt == nil,
           input.patch.includesTime == nil,
           input.patch.notes == nil {
            return makeReminderDTO(reminder, calendar: calendar)
        }

        try eventService.updateReminder(reminder, with: request)
        return makeReminderDTO(reminder, calendar: calendar)
    }

    func setReminderCompleted(
        id: String,
        completed: Bool,
        expectedVersion: String
    ) async throws -> MCPScheduleItemDTO {
        try writeGuard.ensureWriteEnabled()
        try ensureReminderAccess()
        guard let item = eventService.calendarItem(withIdentifier: id),
              let reminder = item as? EKReminder else {
            throw MCPStoreError(code: .itemNotFound, message: "The requested reminder no longer exists.")
        }
        try writeGuard.ensureSourceWritable(
            kind: .reminder,
            id: reminder.calendar.calendarIdentifier,
            writable: reminder.calendar.allowsContentModifications
        )
        try writeGuard.ensureExpectedVersion(expected: expectedVersion, current: version(of: reminder))
        if reminder.isCompleted != completed {
            try eventService.toggleReminderCompletion(reminder)
        }
        return makeReminderDTO(reminder, calendar: CalendarItemDateResolver.snapshot(calendarProvider()))
    }

    func deletePreview(
        kind: MCPScheduleKind,
        id: String,
        expectedVersion: String
    ) async throws -> MCPScheduleItemDTO {
        try writeGuard.ensureWriteEnabled()
        return try writableItem(kind: kind, id: id, expectedVersion: expectedVersion).dto
    }

    func delete(
        kind: MCPScheduleKind,
        id: String,
        expectedVersion: String
    ) async throws -> MCPDeleteResultDTO {
        try writeGuard.ensureWriteEnabled()
        let candidate = try writableItem(kind: kind, id: id, expectedVersion: expectedVersion)
        let deletedAt = Date()
        do {
            switch (kind, candidate.item) {
            case let (.event, event as EKEvent):
                try eventService.deleteEvent(event)
            case let (.reminder, reminder as EKReminder):
                try eventService.deleteReminder(reminder)
            default:
                throw MCPStoreError(code: .itemNotFound, message: "The schedule item kind does not match its ID.")
            }
        } catch let error as MCPStoreError {
            throw error
        } catch {
            throw MCPStoreError(code: .internalError, message: "Unable to delete the requested schedule item.")
        }

        return MCPDeleteResultDTO(
            reference: candidate.dto.reference,
            title: candidate.dto.title,
            source: candidate.dto.source,
            deletedAt: deletedAt,
            recurrenceScope: recurrenceScope(for: candidate.dto)
        )
    }

    private func ensureEventAccess() throws {
        eventService.checkAuthorizationStatus()
        guard eventService.isAuthorized else {
            throw MCPStoreError(code: .permissionRequired, message: "Calendar access is required.")
        }
    }

    private func ensureReminderAccess() throws {
        eventService.checkAuthorizationStatus()
        guard eventService.remindersAuthorized else {
            throw MCPStoreError(code: .permissionRequired, message: "Reminders access is required.")
        }
    }

    private func writableEventCalendar(id: String) throws -> EKCalendar {
        eventService.fetchCalendars()
        guard let calendar = eventService.calendar(withIdentifier: id) else {
            throw MCPStoreError(code: .sourceNotFound, message: "The requested calendar does not exist.")
        }
        try writeGuard.ensureSourceWritable(
            kind: .event,
            id: id,
            writable: calendar.allowsContentModifications
        )
        return calendar
    }

    private func writableReminderCalendar(id: String) throws -> EKCalendar {
        eventService.fetchReminderCalendars()
        guard let calendar = eventService.reminderCalendar(withIdentifier: id) else {
            throw MCPStoreError(code: .sourceNotFound, message: "The requested reminder list does not exist.")
        }
        try writeGuard.ensureSourceWritable(
            kind: .reminder,
            id: id,
            writable: calendar.allowsContentModifications
        )
        return calendar
    }

    private func writableItem(
        kind: MCPScheduleKind,
        id: String,
        expectedVersion: String
    ) throws -> (item: EKCalendarItem, dto: MCPScheduleItemDTO) {
        switch kind {
        case .event:
            try ensureEventAccess()
        case .reminder:
            try ensureReminderAccess()
        }
        guard let item = eventService.calendarItem(withIdentifier: id) else {
            throw MCPStoreError(code: .itemNotFound, message: "The requested schedule item no longer exists.")
        }

        let calendar = CalendarItemDateResolver.snapshot(calendarProvider())
        let dto: MCPScheduleItemDTO
        switch (kind, item) {
        case let (.event, event as EKEvent):
            try writeGuard.ensureSourceWritable(
                kind: .event,
                id: event.calendar.calendarIdentifier,
                writable: event.calendar.allowsContentModifications
            )
            try writeGuard.ensureExpectedVersion(expected: expectedVersion, current: version(of: event))
            dto = makeEventDTO(event, calendar: calendar)
        case let (.reminder, reminder as EKReminder):
            try writeGuard.ensureSourceWritable(
                kind: .reminder,
                id: reminder.calendar.calendarIdentifier,
                writable: reminder.calendar.allowsContentModifications
            )
            try writeGuard.ensureExpectedVersion(expected: expectedVersion, current: version(of: reminder))
            dto = makeReminderDTO(reminder, calendar: calendar)
        default:
            throw MCPStoreError(code: .itemNotFound, message: "The schedule item kind does not match its ID.")
        }
        return (item, dto)
    }

    private func validateSourceIDs(
        _ sourceIDs: [String]?,
        includeEvents: Bool,
        includeReminders: Bool
    ) throws {
        guard let sourceIDs, !sourceIDs.isEmpty else { return }

        eventService.fetchCalendars()
        eventService.fetchReminderCalendars()
        let eventIDs = Set(eventService.calendars.map(\.calendarIdentifier))
        let reminderIDs = Set(eventService.reminderCalendars.map(\.calendarIdentifier))

        for id in sourceIDs {
            let eventMatch = includeEvents && eventIDs.contains(id)
            let reminderMatch = includeReminders && reminderIDs.contains(id)
            guard eventMatch || reminderMatch else {
                throw MCPStoreError(code: .sourceNotFound, message: "The requested schedule source does not exist.")
            }
            let allowed = (eventMatch && policy.sourceAllowed(kind: .event, id: id))
                || (reminderMatch && policy.sourceAllowed(kind: .reminder, id: id))
            guard allowed else {
                throw MCPStoreError(code: .sourceNotAllowed, message: "The requested schedule source is not allowed for MCP.")
            }
        }
    }

    private func authorizationValue(authorized: Bool, status: EKAuthorizationStatus) -> String {
        if authorized { return "ready" }
        switch status {
        case .notDetermined: return "needs_permission"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .fullAccess: return "ready"
        case .writeOnly: return "limited"
        @unknown default: return "unavailable"
        }
    }

    private func makeEventDTO(_ event: EKEvent, calendar: Calendar) -> MCPScheduleItemDTO {
        let source = makeSource(event.calendar, kind: .event)
        let identifier = event.calendarItemIdentifier
        return MCPScheduleItemDTO(
            reference: MCPScheduleItemReference(kind: .event, id: identifier),
            title: event.title ?? "",
            startAt: CalendarItemDateResolver.eventDate(event.startDate, event: event, calendar: calendar),
            endAt: CalendarItemDateResolver.eventDate(event.endDate, event: event, calendar: calendar),
            dueAt: nil,
            allDay: event.isAllDay,
            includesTime: !event.isAllDay,
            timeZoneIdentifier: event.timeZone?.identifier,
            source: source,
            notes: normalized(event.notes),
            location: normalized(event.location),
            url: event.url,
            completed: nil,
            canceled: event.isCanceled,
            recurrence: event.hasRecurrenceRules ? MCPRecurrenceDTO(summary: "Recurring event") : nil,
            modifiedAt: event.lastModifiedDate,
            version: version(of: event)
        )
    }

    private func makeReminderDTO(_ reminder: EKReminder, calendar: Calendar) -> MCPScheduleItemDTO {
        let source = makeSource(reminder.calendar, kind: .reminder)
        let dueComponents = reminder.dueDateComponents
        let dueDate = dueComponents.flatMap { CalendarItemDateResolver.reminderDate(from: $0, calendar: calendar) }
        let includesTime = dueComponents?.hour != nil || dueComponents?.minute != nil || dueComponents?.second != nil
        let sourceTimeZone = dueComponents?.timeZone?.identifier
        return MCPScheduleItemDTO(
            reference: MCPScheduleItemReference(kind: .reminder, id: reminder.calendarItemIdentifier),
            title: reminder.title ?? "",
            startAt: dueDate,
            endAt: nil,
            dueAt: dueDate,
            allDay: false,
            includesTime: includesTime,
            timeZoneIdentifier: sourceTimeZone,
            source: source,
            notes: normalized(reminder.notes),
            location: nil,
            url: reminder.url,
            completed: reminder.isCompleted,
            canceled: nil,
            recurrence: reminder.recurrenceSummary().map(MCPRecurrenceDTO.init(summary:)),
            modifiedAt: reminder.lastModifiedDate,
            version: version(of: reminder)
        )
    }

    private func makeSource(_ calendar: EKCalendar, kind: MCPScheduleKind) -> MCPSourceDTO {
        MCPSourceDTO(
            id: calendar.calendarIdentifier,
            title: calendar.title,
            accountTitle: calendar.source?.title,
            kind: kind,
            writable: calendar.allowsContentModifications,
            allowed: policy.sourceAllowed(kind: kind, id: calendar.calendarIdentifier)
        )
    }

    private func version(of item: EKCalendarItem) -> String {
        let modified = item.lastModifiedDate?.timeIntervalSinceReferenceDate ?? item.creationDate?.timeIntervalSinceReferenceDate ?? 0
        return String(format: "%.6f", modified)
    }

    private func normalized(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private func matches(keyword: String, item: CalendarItem) -> Bool {
        let values: [String]
        switch item {
        case let .event(event):
            values = [event.title, event.notes, event.location].compactMap { $0 }
        case let .reminder(reminder):
            values = [reminder.title, reminder.notes].compactMap { $0 }
        }
        return values.contains { $0.localizedStandardContains(keyword) }
    }

    private func sort(_ items: [MCPScheduleItemDTO]) -> [MCPScheduleItemDTO] {
        items.sorted { lhs, rhs in
            let lhsDate = lhs.startAt ?? lhs.dueAt ?? .distantFuture
            let rhsDate = rhs.startAt ?? rhs.dueAt ?? .distantFuture
            if lhsDate != rhsDate { return lhsDate < rhsDate }
            return lhs.reference.id < rhs.reference.id
        }
    }

    private func recurrenceScope(for item: MCPScheduleItemDTO) -> String? {
        item.reference.kind == .event && item.recurrence != nil ? "this_event" : nil
    }
}

struct MCPStoreError: Error, Equatable, Sendable {
    let code: MCPErrorCode
    let message: String
}
