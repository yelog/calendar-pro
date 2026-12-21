import EventKit
import Foundation

@MainActor
protocol SmartEntryCalendarGateway: AnyObject {
    func sourceCatalog() -> SmartEntrySourceCatalog
    func refreshSources()
    func ensureAccess(for kind: SmartEntryKind) async -> Bool
    func existingItems(on days: [Date], calendar: Calendar) async -> [SmartEntryExistingItem]
    func create(_ item: SmartEntryResolvedItem, calendar: Calendar) throws -> SmartEntryCreatedRecord
    func undo(_ record: SmartEntryCreatedRecord, calendar: Calendar) throws -> SmartEntryUndoOutcome
}

@MainActor
final class EventKitSmartEntryCalendarGateway: SmartEntryCalendarGateway {
    private let eventService: EventService
    private let preferredEventCalendarIDs: [String]
    private let preferredReminderCalendarIDs: [String]

    init(
        eventService: EventService,
        preferredEventCalendarIDs: [String] = [],
        preferredReminderCalendarIDs: [String] = []
    ) {
        self.eventService = eventService
        self.preferredEventCalendarIDs = preferredEventCalendarIDs
        self.preferredReminderCalendarIDs = preferredReminderCalendarIDs
    }

    func sourceCatalog() -> SmartEntrySourceCatalog {
        let events = orderedCalendars(
            eventService.writableCalendars,
            kind: .event,
            preferredIDs: preferredEventCalendarIDs
        )
        let reminders = orderedCalendars(
            eventService.writableReminderCalendars,
            kind: .reminder,
            preferredIDs: preferredReminderCalendarIDs
        )
        return SmartEntrySourceCatalog(
            eventSources: events,
            reminderSources: reminders,
            eventAccess: access(for: .event, hasSources: !events.isEmpty),
            reminderAccess: access(for: .reminder, hasSources: !reminders.isEmpty)
        )
    }

    func refreshSources() {
        eventService.checkAuthorizationStatus()
        eventService.fetchCalendars()
        eventService.fetchReminderCalendars()
    }

    func ensureAccess(for kind: SmartEntryKind) async -> Bool {
        switch kind {
        case .event:
            if eventService.isAuthorized { return true }
            if eventService.authorizationStatus == .denied || eventService.authorizationStatus == .restricted {
                return false
            }
            return await eventService.requestAccess()
        case .reminder:
            if eventService.remindersAuthorized { return true }
            if eventService.reminderAuthorizationStatus == .denied
                || eventService.reminderAuthorizationStatus == .restricted {
                return false
            }
            return await eventService.requestReminderAccess()
        }
    }

    func existingItems(on days: [Date], calendar: Calendar) async -> [SmartEntryExistingItem] {
        let snapshot = CalendarItemDateResolver.snapshot(calendar)
        var uniqueDays: [Date] = []
        var seenDays = Set<Date>()
        for day in days {
            let start = snapshot.startOfDay(for: day)
            if seenDays.insert(start).inserted {
                uniqueDays.append(start)
            }
        }

        var seen = Set<String>()
        var results: [SmartEntryExistingItem] = []

        for day in uniqueDays {
            if eventService.isAuthorized {
                for event in eventService.fetchEvents(for: day, calendar: snapshot) where !event.isCanceled {
                    let identifier = event.calendarItemIdentifier
                    guard seen.insert("event:\(identifier):\(event.startDate.timeIntervalSinceReferenceDate)").inserted else { continue }
                    results.append(SmartEntryExistingItem(
                        id: identifier,
                        kind: .event,
                        title: event.title ?? "",
                        calendarIdentifier: event.calendar.calendarIdentifier,
                        calendarTitle: event.calendar.title,
                        startDate: CalendarItemDateResolver.eventDate(event.startDate, event: event, calendar: snapshot),
                        endDate: CalendarItemDateResolver.eventDate(event.endDate, event: event, calendar: snapshot),
                        includesTime: !event.isAllDay
                    ))
                }
            }

            if eventService.remindersAuthorized {
                let reminders = await eventService.fetchReminders(
                    for: day,
                    enabledCalendarIDs: [],
                    calendar: snapshot
                )
                for reminder in reminders where !reminder.isCompleted {
                    let identifier = reminder.calendarItemIdentifier
                    guard seen.insert("reminder:\(identifier)").inserted else { continue }
                    let components = reminder.dueDateComponents
                    guard let dueDate = components.flatMap({
                        CalendarItemDateResolver.reminderDate(from: $0, calendar: snapshot)
                    }) else { continue }
                    let includesTime = components?.hour != nil
                        || components?.minute != nil
                        || components?.second != nil
                    results.append(SmartEntryExistingItem(
                        id: identifier,
                        kind: .reminder,
                        title: reminder.title ?? "",
                        calendarIdentifier: reminder.calendar.calendarIdentifier,
                        calendarTitle: reminder.calendar.title,
                        startDate: dueDate,
                        endDate: nil,
                        includesTime: includesTime
                    ))
                }
            }
        }

        return results
    }

    func create(_ item: SmartEntryResolvedItem, calendar: Calendar) throws -> SmartEntryCreatedRecord {
        let snapshot = CalendarItemDateResolver.snapshot(calendar)
        switch item.kind {
        case .event:
            let endDate = item.endDate ?? item.startDate.addingTimeInterval(3600)
            let request = CalendarEventCreationRequest(
                title: item.title,
                calendarIdentifier: item.calendarIdentifier,
                startDate: item.startDate,
                endDate: endDate,
                isAllDay: false,
                notes: item.notes,
                calendar: snapshot
            )
            let event = try eventService.createEvent(request)
            return SmartEntryCreatedRecord(
                draftID: item.draftID,
                systemIdentifier: event.calendarItemIdentifier,
                kind: .event,
                title: event.title ?? item.title,
                calendarIdentifier: event.calendar.calendarIdentifier,
                startDate: item.startDate,
                endDate: endDate,
                includesTime: true,
                notes: item.notes,
                version: Self.version(of: event)
            )
        case .reminder:
            var dueCalendar = snapshot
            if item.includesTime {
                let components = snapshot.dateComponents([.year, .month, .day, .hour, .minute], from: item.startDate)
                if snapshot.date(from: components) != item.startDate { dueCalendar.timeZone = .gmt }
            }
            let request = ReminderCreationRequest(
                title: item.title,
                calendarIdentifier: item.calendarIdentifier,
                dueDate: item.startDate,
                includesTime: item.includesTime,
                notes: item.notes,
                calendar: dueCalendar
            )
            let reminder = try eventService.createReminder(request)
            return SmartEntryCreatedRecord(
                draftID: item.draftID,
                systemIdentifier: reminder.calendarItemIdentifier,
                kind: .reminder,
                title: reminder.title ?? item.title,
                calendarIdentifier: reminder.calendar.calendarIdentifier,
                startDate: item.startDate,
                endDate: nil,
                includesTime: item.includesTime,
                notes: item.notes,
                version: Self.version(of: reminder)
            )
        }
    }

    func undo(_ record: SmartEntryCreatedRecord, calendar: Calendar) throws -> SmartEntryUndoOutcome {
        eventService.checkAuthorizationStatus()
        guard record.kind == .event ? eventService.isAuthorized : eventService.remindersAuthorized,
              let item = eventService.calendarItem(withIdentifier: record.systemIdentifier),
              item.calendarItemIdentifier == record.systemIdentifier,
              item.calendar?.allowsContentModifications == true,
              !item.hasRecurrenceRules, !item.hasAttendees,
              let version = record.version, version == Self.version(of: item) else {
            return .modifiedExternally
        }
        let snapshot = CalendarItemDateResolver.snapshot(calendar)
        switch record.kind {
        case .event:
            guard let event = item as? EKEvent, !event.isCanceled else {
                return .modifiedExternally
            }
            guard
                event.calendar.calendarIdentifier == record.calendarIdentifier,
                (event.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == record.title,
                !event.isAllDay,
                abs(event.startDate.timeIntervalSince(record.startDate)) < 1,
                let recordEnd = record.endDate,
                abs(event.endDate.timeIntervalSince(recordEnd)) < 1,
                normalizedNotes(event.notes) == normalizedNotes(record.notes)
            else {
                return .modifiedExternally
            }
            try eventService.deleteEvent(event)
            return .removed
        case .reminder:
            guard let reminder = item as? EKReminder, !reminder.isCompleted else {
                return .modifiedExternally
            }
            let components = reminder.dueDateComponents
            guard
                reminder.calendar.calendarIdentifier == record.calendarIdentifier,
                (reminder.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == record.title,
                normalizedNotes(reminder.notes) == normalizedNotes(record.notes),
                let dueDate = components.flatMap({
                    CalendarItemDateResolver.reminderDate(from: $0, calendar: snapshot)
                }),
                abs(dueDate.timeIntervalSince(record.startDate)) < 1,
                reminderHasTime(components) == record.includesTime
            else {
                return .modifiedExternally
            }
            try eventService.deleteReminder(reminder)
            return .removed
        }
    }

    static func version(of item: EKCalendarItem) -> SmartEntryItemVersion {
        SmartEntryItemVersion(
            created: item.creationDate, modified: item.lastModifiedDate,
            timeZone: item.timeZone?.identifier, location: item.location, url: item.url,
            hasAlarms: item.hasAlarms, priority: (item as? EKReminder)?.priority
        )
    }

    private func orderedCalendars(
        _ calendars: [EKCalendar],
        kind: SmartEntryKind,
        preferredIDs: [String]
    ) -> [SmartEntrySource] {
        let sources = calendars.map { calendar in
            SmartEntrySource(
                id: calendar.calendarIdentifier,
                kind: kind,
                title: calendar.title,
                accountTitle: calendar.source?.title ?? ""
            )
        }
        return sources.sorted { lhs, rhs in
            let lhsIndex = preferredIDs.firstIndex(of: lhs.id)
            let rhsIndex = preferredIDs.firstIndex(of: rhs.id)
            switch (lhsIndex, rhsIndex) {
            case let (lhs?, rhs?):
                return lhs < rhs
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        }
    }

    private func access(for kind: SmartEntryKind, hasSources: Bool) -> SmartEntrySourceAccess {
        switch kind {
        case .event:
            if eventService.isAuthorized {
                return hasSources ? .ready : .noWritableSource
            }
            if eventService.authorizationStatus == .denied || eventService.authorizationStatus == .restricted {
                return .denied
            }
            return .needsPermission
        case .reminder:
            if eventService.remindersAuthorized {
                return hasSources ? .ready : .noWritableSource
            }
            if eventService.reminderAuthorizationStatus == .denied
                || eventService.reminderAuthorizationStatus == .restricted {
                return .denied
            }
            return .needsPermission
        }
    }

    private func normalizedNotes(_ notes: String?) -> String? {
        let trimmed = notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private func reminderHasTime(_ components: DateComponents?) -> Bool {
        components?.hour != nil || components?.minute != nil || components?.second != nil
    }
}
