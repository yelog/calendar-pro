import EventKit
import Foundation

/// A moved meeting must not inherit a dismissed or already joined occurrence.
/// Notification metadata must never use selectionIdentifier's title fallback.
struct EventAlertID: Hashable, Codable, Sendable {
    let identifier: String
    let start: Date

    init(event: EKEvent, calendar: Calendar) {
        let itemID = event.calendarItemIdentifier
        identifier = itemID.isEmpty ? "unsaved-\(ObjectIdentifier(event))" : itemID
        start = event.startDate.map {
            CalendarItemDateResolver.eventDate($0, event: event, calendar: calendar)
        } ?? .distantPast
    }
}

/// One local notification. EventKit objects, notes and meeting URLs stay out of the request.
struct EventAlertPlan: Equatable, Sendable {
    let fireDate: Date
    let eventIDs: [EventAlertID]
    let title: String
    let body: String
    let canJoin: Bool
    let meetingRevision: Date?
    let canRemindAtStart: Bool
    let soundEnabled: Bool

    private struct Candidate {
        let id: EventAlertID
        let event: EKEvent
        let platform: MeetingPlatform?
        let hasStartAlert: Bool
    }

    static func eligible(
        _ event: EKEvent, now: Date, calendar: Calendar, preferences: MenuBarPreferences
    ) -> Bool {
        guard preferences.eventAlerts.enabled, event.blocksTime,
              let start = event.startDate, let end = event.endDate,
              end >= start, CalendarItemDateResolver.eventDate(end, event: event, calendar: calendar) > now
        else { return false }
        return !preferences.eventAlerts.meetingsOnly || MeetingLinkDetector.detect(in: event) != nil
    }

    static func hasAlarm(_ event: EKEvent, at date: Date, calendar: Calendar) -> Bool {
        guard let alarms = event.alarms, !alarms.isEmpty, let start = event.startDate else { return false }
        let resolvedStart = CalendarItemDateResolver.eventDate(start, event: event, calendar: calendar)
        return alarms.contains { alarm in
            guard alarm.proximity == .none else { return false }
            let trigger = alarm.absoluteDate ?? resolvedStart.addingTimeInterval(alarm.relativeOffset)
            return calendar.isDate(trigger, equalTo: date, toGranularity: .minute)
        }
    }

    static func make(
        events: [EKEvent],
        now: Date,
        calendar: Calendar,
        preferences: MenuBarPreferences,
        startReminders: Set<EventAlertID>,
        suppressed: Set<EventAlertID>,
        skippedStarts: Set<EventAlertID> = []
    ) -> [EventAlertPlan] {
        let alerts = preferences.eventAlerts
        guard alerts.enabled else { return [] }
        var groups: [Date: [Candidate]] = [:]
        var seen = Set<EventAlertID>()
        for event in events {
            guard eligible(event, now: now, calendar: calendar, preferences: preferences) else { continue }
            let id = EventAlertID(event: event, calendar: calendar)
            guard id.start > now, !suppressed.contains(id), seen.insert(id).inserted else { continue }

            // A reminder explicitly requested for this occurrence overrides automatic alarm deduplication.
            let automaticStart = alerts.minutesBefore == 0 || alerts.alsoAtStart
            let atStart = !skippedStarts.contains(id) && (startReminders.contains(id)
                || (automaticStart && (!alerts.skipExistingAlarms || !hasAlarm(event, at: id.start, calendar: calendar))))
            let advanceDate = id.start.addingTimeInterval(-TimeInterval(alerts.minutesBefore) * 60)
            let inAdvance = alerts.minutesBefore > 0 && advanceDate > now
                && (!alerts.skipExistingAlarms || !hasAlarm(event, at: advanceDate, calendar: calendar))
            guard atStart || inAdvance else { continue }
            let candidate = Candidate(
                id: id, event: event, platform: MeetingLinkDetector.detect(in: event)?.platform,
                hasStartAlert: atStart
            )
            if inAdvance { groups[advanceDate, default: []].append(candidate) }
            if atStart { groups[id.start, default: []].append(candidate) }
        }

        let formatter = DateFormatter()
        formatter.locale = AppLocalization.locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "HH:mm"
        return groups.keys.sorted().compactMap { fireDate in
            guard let group = groups[fireDate] else { return nil }
            let ordered = group.sorted { lhs, rhs in
                if lhs.id.start != rhs.id.start { return lhs.id.start < rhs.id.start }
                return lhs.id.identifier < rhs.id.identifier
            }
            return notification(
                for: ordered, at: fireDate, formatter: formatter,
                calendar: calendar, preferences: preferences
            )
        }
    }

    private static func notification(
        for items: [Candidate], at fireDate: Date, formatter: DateFormatter,
        calendar: Calendar, preferences: MenuBarPreferences
    ) -> EventAlertPlan {
        let first = items[0]
        let title: String
        var details: [String] = []
        func time(_ date: Date) -> String {
            let text = formatter.string(from: date)
            if calendar.isDate(date, inSameDayAs: fireDate) { return text }
            return "\(L("All Tomorrow")) \(text)"
        }
        if items.count > 1 {
            let allMeetings = items.allSatisfy { $0.platform != nil }
            title = LF(allMeetings ? "%d meetings" : "%d events", items.count)
            // A start alert and another event's advance alert can fire together.
            details = Set(items.map(\.id.start)).sorted().map(time)
        } else {
            let event = first.event
            let hidden = preferences.hideMeetingTitles
            let name = singleLine(event.title)
            title = hidden ? L(first.platform == nil ? "Event" : "Meeting") : (name.isEmpty ? L("Untitled") : name)
            let end = CalendarItemDateResolver.eventDate(event.endDate, event: event, calendar: calendar)
            let startTime = time(first.id.start)
            if calendar.isDate(end, inSameDayAs: first.id.start), end > first.id.start {
                details.append("\(startTime)–\(formatter.string(from: end))")
            } else {
                details.append(startTime)
            }
            if let platform = first.platform {
                details.append(platform.displayName)
            } else if !hidden {
                let location = singleLine(event.location)
                if !location.isEmpty { details.append(location) }
            }
        }
        if items.allSatisfy({ $0.id.start == fireDate }) {
            details.insert(L("Starting now"), at: 0)
        }
        let canJoin = items.count == 1 && first.platform != nil
        return EventAlertPlan(
            fireDate: fireDate, eventIDs: items.map(\.id), title: title,
            body: details.joined(separator: " · "),
            canJoin: canJoin, meetingRevision: canJoin ? first.event.lastModifiedDate : nil,
            canRemindAtStart: items.allSatisfy { $0.id.start > fireDate && !$0.hasStartAlert },
            soundEnabled: preferences.eventAlerts.soundEnabled
        )
    }

    private static func singleLine(_ text: String?) -> String {
        (text ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
