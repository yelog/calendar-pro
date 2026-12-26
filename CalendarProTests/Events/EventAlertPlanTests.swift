import EventKit
import XCTest
@testable import CalendarPro

final class EventAlertPlanTests: XCTestCase {
    private let store = EKEventStore()
    private let now = ISO8601DateFormatter().date(from: "2026-12-31T15:50:00Z")!
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }
    private var preferences: MenuBarPreferences = {
        var preferences = MenuBarPreferences.default
        preferences.eventAlerts.enabled = true
        return preferences
    }()

    private func makeEvent(inMinutes: Int = 10, meeting: Bool = false) -> EKEvent {
        let event = EKEvent(eventStore: store)
        event.calendar = EKCalendar(for: .event, eventStore: store)
        event.title = "Private review"
        event.startDate = now.addingTimeInterval(TimeInterval(inMinutes * 60))
        event.endDate = event.startDate.addingTimeInterval(1800)
        event.timeZone = .gmt
        event.location = "Private room"
        if meeting {
            event.url = URL(string: "https://zoom.us/j/123")
        }
        return event
    }

    private func plans(
        _ events: [EKEvent], at date: Date? = nil,
        startReminders: Set<EventAlertID> = [], suppressed: Set<EventAlertID> = [],
        skippedStarts: Set<EventAlertID> = []
    ) -> [EventAlertPlan] {
        EventAlertPlan.make(
            events: events, now: date ?? now, calendar: calendar, preferences: preferences,
            startReminders: startReminders, suppressed: suppressed, skippedStarts: skippedStarts
        )
    }

    func testPreviewShowsAdvanceAndAtStartWithoutDuplicatingTheStart() {
        preferences.showUpcomingIndicator = true
        preferences.upcomingReminderMinutes = 15
        preferences.eventAlerts.minutesBefore = 5
        preferences.eventAlerts.alsoAtStart = true
        let steps = EventAlertPreview.steps(preferences: preferences, canNotify: true)
        XCTAssertEqual(steps.map(\.time), ["13:45", "13:55", "14:00"])
        XCTAssertEqual(steps.map(\.kind), [.indicator, .notification, .startAndNotify])

        preferences.eventAlerts.minutesBefore = 0
        let atStart = EventAlertPreview.steps(preferences: preferences, canNotify: true)
        XCTAssertEqual(atStart.map(\.kind), [.indicator, .startAndNotify])
        XCTAssertEqual(atStart.map(\.time), ["13:45", "14:00"])
    }

    func testPreviewOmitsDisabledOrUnauthorizedChannels() {
        preferences.showUpcomingIndicator = true
        preferences.eventAlerts.minutesBefore = 10
        preferences.eventAlerts.alsoAtStart = true
        let denied = EventAlertPreview.steps(preferences: preferences, canNotify: false)
        XCTAssertEqual(denied.map(\.kind), [.indicator, .start])

        preferences.showUpcomingIndicator = false
        XCTAssertTrue(EventAlertPreview.steps(preferences: preferences, canNotify: false).isEmpty)
        let notificationOnly = EventAlertPreview.steps(preferences: preferences, canNotify: true)
        XCTAssertEqual(notificationOnly.map(\.kind), [.notification, .startAndNotify])
        preferences.eventAlerts.enabled = false
        XCTAssertTrue(EventAlertPreview.steps(preferences: preferences, canNotify: true).isEmpty)
    }

    func testPreviewOrdersEarlierNotificationBeforeMenuBarIndicator() {
        preferences.showUpcomingIndicator = true
        preferences.upcomingReminderMinutes = 5
        preferences.eventAlerts.minutesBefore = 60
        preferences.eventAlerts.alsoAtStart = false
        let steps = EventAlertPreview.steps(preferences: preferences, canNotify: true)
        XCTAssertEqual(steps.map(\.time), ["13:00", "13:55", "14:00"])
        XCTAssertEqual(steps.map(\.kind), [.notification, .indicator, .start])
    }

    func testPreviewKeepsBothChannelsWhenTheirLeadTimesMatch() {
        preferences.showUpcomingIndicator = true
        preferences.upcomingReminderMinutes = 10
        preferences.eventAlerts.minutesBefore = 10
        preferences.eventAlerts.alsoAtStart = false
        let steps = EventAlertPreview.steps(preferences: preferences, canNotify: true)
        XCTAssertEqual(steps.map(\.time), ["13:50", "13:50", "14:00"])
        XCTAssertEqual(steps.map(\.kind), [.indicator, .notification, .start])
    }

    func testDefaultAdvanceUsesAppTimeZoneAndIsIndependentOfMenuBar() throws {
        let event = makeEvent()
        preferences.showUpcomingIndicator = false
        let result = plans([event])
        XCTAssertEqual(result.count, 1)
        let plan = try XCTUnwrap(result.first)
        XCTAssertEqual(plan.fireDate, now.addingTimeInterval(300))
        XCTAssertEqual(plan.title, "Private review")
        XCTAssertTrue(plan.body.contains("00:00–00:30"))
        XCTAssertTrue(plan.body.contains(L("All Tomorrow")))
        XCTAssertTrue(plan.body.contains("Private room"))
        XCTAssertFalse(plan.canJoin)
        XCTAssertTrue(plan.canRemindAtStart)
        XCTAssertFalse(plan.soundEnabled)
        preferences.eventAlerts.enabled = false
        XCTAssertTrue(plans([event], startReminders: Set(plan.eventIDs)).isEmpty)
    }

    func testCancelledAllDayEndedAndUnlinkedEventsAreExcludedFromMeetingOnlyAlerts() throws {
        let cancelled = makeEvent(meeting: true)
        cancelled.setValue(EKEventStatus.canceled.rawValue, forKey: "status")
        let allDay = makeEvent(meeting: true)
        allDay.isAllDay = true
        let meeting = makeEvent(meeting: true)
        preferences.eventAlerts.meetingsOnly = true
        preferences.eventAlerts.soundEnabled = true
        let events = [makeEvent(), cancelled, allDay, makeEvent(inMinutes: -30, meeting: true), meeting]
        let plan = try XCTUnwrap(plans(events).first)
        XCTAssertEqual(plan.eventIDs, [EventAlertID(event: meeting, calendar: calendar)])
        XCTAssertTrue(plan.canJoin)
        XCTAssertTrue(plan.soundEnabled)
        XCTAssertTrue(plan.body.contains("Zoom"))
        XCTAssertFalse(plan.body.contains("zoom.us"))
        XCTAssertTrue(EventAlertPlan.eligible(meeting, now: meeting.startDate, calendar: calendar, preferences: preferences))
        XCTAssertFalse(EventAlertPlan.eligible(meeting, now: meeting.endDate, calendar: calendar, preferences: preferences))
    }

    func testPrivacyOmitsTitleLocationAndLinksFromContentAndIdentity() throws {
        preferences.hideMeetingTitles = true
        for meeting in [false, true] {
            let event = makeEvent(meeting: meeting)
            let plan = try XCTUnwrap(plans([event]).first)
            XCTAssertEqual(plan.title, L(meeting ? "Meeting" : "Event"))
            XCTAssertEqual(plan.canJoin, meeting)
            let data = try JSONEncoder().encode(plan.eventIDs)
            XCTAssertEqual(try JSONDecoder().decode([EventAlertID].self, from: data), plan.eventIDs)
            let payload = plan.title + plan.body + String(decoding: data, as: UTF8.self)
            XCTAssertFalse(payload.contains("Private"))
            XCTAssertFalse(payload.contains("zoom.us"))
        }
    }

    func testDuplicateHitsAndSimultaneousMeetingsProduceOneStableChoice() throws {
        let first = makeEvent(meeting: true)
        let second = makeEvent(meeting: true)
        let result = plans([first, first, second])
        XCTAssertEqual(result, plans([second, first]))
        XCTAssertEqual(result.count, 1)
        let plan = try XCTUnwrap(result.first)
        XCTAssertEqual(plan.eventIDs.count, 2)
        XCTAssertEqual(plan.title, LF("%d meetings", 2))
        XCTAssertFalse(plan.canJoin)
        XCTAssertTrue(plan.canRemindAtStart)
        XCTAssertEqual(plans([first, second], suppressed: [plan.eventIDs[0]]).first?.canJoin, true)
    }

    func testAdvanceAndAnotherStartAtSameInstantShareAnAlert() throws {
        let first = makeEvent()
        let second = makeEvent(inMinutes: 15)
        preferences.eventAlerts.alsoAtStart = true
        let result = plans([second, first])
        XCTAssertEqual(result.map(\.fireDate), [300, 600, 900].map { now.addingTimeInterval($0) })
        let mixed = try XCTUnwrap(result.first { $0.eventIDs.count == 2 })
        XCTAssertTrue(mixed.body.contains("00:00"))
        XCTAssertTrue(mixed.body.contains("00:05"))
        XCTAssertFalse(mixed.canRemindAtStart)
    }

    func testLateRefreshNeverReplaysDueAlertsAndLeavesFutureStartIntact() {
        let event = makeEvent()
        let advance = now.addingTimeInterval(300)
        XCTAssertTrue(plans([event], at: advance).isEmpty)
        preferences.eventAlerts.alsoAtStart = true
        XCTAssertEqual(plans([event], at: advance.addingTimeInterval(1)).map(\.fireDate), [event.startDate])
        XCTAssertTrue(plans([event], at: event.startDate).isEmpty)
        XCTAssertTrue(plans([event], at: event.startDate.addingTimeInterval(90)).isEmpty)
    }

    func testAbsoluteAndRelativeAlarmsDeduplicateOnlyTheirMinute() {
        let event = makeEvent()
        let id = EventAlertID(event: event, calendar: calendar)
        preferences.eventAlerts.alsoAtStart = true
        event.alarms = [EKAlarm(relativeOffset: -300)]
        XCTAssertEqual(plans([event]).map(\.fireDate), [id.start])
        event.alarms = [EKAlarm(absoluteDate: id.start.addingTimeInterval(21))]
        XCTAssertEqual(plans([event]).map(\.fireDate), [id.start.addingTimeInterval(-300)])
        event.alarms = [EKAlarm(relativeOffset: -300), EKAlarm(absoluteDate: id.start)]
        XCTAssertTrue(plans([event]).isEmpty)
        XCTAssertEqual(plans([event], startReminders: [id]).map(\.fireDate), [id.start])
        preferences.eventAlerts.skipExistingAlarms = false
        XCTAssertEqual(plans([event]).count, 2)
    }

    func testManualStartAndOptOutRespectOccurrenceAndJoinedSuppression() throws {
        let event = makeEvent(meeting: true)
        let id = EventAlertID(event: event, calendar: calendar)
        let result = plans([event], startReminders: [id])
        XCTAssertEqual(result.count, 2)
        XCTAssertTrue(result.allSatisfy { !$0.canRemindAtStart })
        XCTAssertTrue(plans([event], startReminders: [id], suppressed: [id]).isEmpty)
        preferences.eventAlerts.alsoAtStart = true
        let advance = try XCTUnwrap(plans([event], skippedStarts: [id]).first)
        XCTAssertTrue(advance.canRemindAtStart)
        preferences.eventAlerts.minutesBefore = 0
        XCTAssertEqual(plans([event], startReminders: [id]).map(\.fireDate), [id.start])
        XCTAssertTrue(plans([event], skippedStarts: [id]).isEmpty)
    }

    func testEditsKeepIdentityButNewStartsDoNotInheritSuppression() throws {
        let event = makeEvent()
        let original = EventAlertID(event: event, calendar: calendar)
        event.title = "Revised title"
        XCTAssertEqual(original, EventAlertID(event: event, calendar: calendar))
        event.startDate = original.start.addingTimeInterval(86400)
        event.endDate = event.startDate.addingTimeInterval(1800)
        let moved = EventAlertID(event: event, calendar: calendar)
        XCTAssertNotEqual(original, moved)
        let plan = try XCTUnwrap(plans([event], suppressed: [original]).first)
        XCTAssertEqual(plan.eventIDs, [moved])
        XCTAssertEqual(plan.title, "Revised title")
    }

    func testFloatingTimesAreRebasedBeforeApplyingRelativeOffsets() throws {
        let event = makeEvent()
        let system = CalendarItemDateResolver.systemCalendar
        let start = now.addingTimeInterval(600)
        event.timeZone = nil
        event.startDate = CalendarItemDateResolver.rebase(start, from: calendar, to: system)
        event.endDate = event.startDate.addingTimeInterval(1800)
        let plan = try XCTUnwrap(plans([event]).first)
        XCTAssertEqual(plan.fireDate, start.addingTimeInterval(-300))
        event.alarms = [EKAlarm(relativeOffset: -300)]
        XCTAssertTrue(plans([event]).isEmpty)
    }
}
