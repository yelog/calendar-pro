import EventKit
import UserNotifications
import XCTest
@testable import CalendarPro

final class EventNotificationServiceTests: XCTestCase {
    private let store = EKEventStore()
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return value
    }
    private let start = Date(timeIntervalSince1970: 2_000_000_000)

    private func makeEvent() -> EKEvent {
        let event = EKEvent(eventStore: store)
        event.calendar = EKCalendar(for: .event, eventStore: store)
        event.title = "Design"
        event.startDate = start
        event.endDate = start.addingTimeInterval(3600)
        event.timeZone = .gmt
        return event
    }

    private func request(
        _ events: [EKEvent], hidden: Bool = false, sound: Bool = false, lead: Int = 5
    ) throws -> UNNotificationRequest {
        var preferences = MenuBarPreferences.default
        preferences.hideMeetingTitles = hidden
        preferences.eventAlerts.enabled = true
        preferences.eventAlerts.minutesBefore = lead
        preferences.eventAlerts.soundEnabled = sound
        let plans = EventAlertPlan.make(
            events: events, now: start.addingTimeInterval(-3600), calendar: calendar,
            preferences: preferences, startReminders: [], suppressed: []
        )
        return try EventNotification.request(for: XCTUnwrap(plans.first), hidden: hidden)
    }

    func testSchedulesAbsoluteInstantWithoutStoringMeetingLinkOrTitleInMetadata() throws {
        let event = makeEvent()
        event.url = URL(string: "https://zoom.us/j/123")
        let alert = try request([event])
        let trigger = try XCTUnwrap(alert.trigger as? UNCalendarNotificationTrigger)
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(trigger.nextTriggerDate(), start.addingTimeInterval(-300))
        XCTAssertEqual(try XCTUnwrap(EventNotification(alert)).eventIDs, [EventAlertID(event: event, calendar: calendar)])
        XCTAssertNil(alert.content.sound)
        let metadata = try PropertyListSerialization.data(fromPropertyList: alert.content.userInfo, format: .xml, options: 0)
        XCTAssertFalse(String(decoding: metadata, as: UTF8.self).contains("Design"))
        let encodedIDs = try XCTUnwrap(alert.content.userInfo["occurrences"] as? Data)
        XCTAssertFalse(String(decoding: encodedIDs, as: UTF8.self).contains("zoom.us"))
    }

    func testEachCategoryOffersOnlyActionsForThisOccurrence() throws {
        let meeting = makeEvent()
        meeting.url = URL(string: "https://zoom.us/j/123")
        let appointment = makeEvent()
        func actions(_ request: UNNotificationRequest) throws -> [String] {
            let category = try XCTUnwrap(EventNotification.categories().first {
                $0.identifier == request.content.categoryIdentifier
            })
            return category.actions.map(\.identifier)
        }
        XCTAssertEqual(try actions(request([meeting])), ["event.join", "event.remindAtStart"])
        XCTAssertEqual(try actions(request([appointment])), ["event.show", "event.remindAtStart"])
        XCTAssertEqual(try actions(request([meeting, appointment])), ["event.show", "event.remindAtStart"])
        XCTAssertEqual(try actions(request([meeting], lead: 0)), ["event.join"])
        XCTAssertEqual(try actions(request([appointment], lead: 0)), ["event.show"])
        XCTAssertEqual(try actions(request([meeting, appointment], lead: 0)), ["event.show"])
    }

    func testNotificationResponsesRevalidateTheOccurrenceAndNeverGuessAGroupTarget() throws {
        let meeting = makeEvent()
        meeting.url = URL(string: "https://zoom.us/j/123")
        let other = makeEvent()
        other.url = meeting.url
        let single = try XCTUnwrap(EventNotification(request([meeting])))
        let group = try XCTUnwrap(EventNotification(request([meeting, other])))
        var preferences = MenuBarPreferences.default
        preferences.eventAlerts.enabled = true
        func matches(_ payload: EventNotification, joined: Set<EventAlertID> = []) -> [EKEvent] {
            payload.currentEvents(
                from: [other, meeting], at: start, calendar: calendar, preferences: preferences, joined: joined
            )
        }
        XCTAssertEqual(matches(single).count, 1)
        XCTAssertTrue(matches(single).first === meeting)
        XCTAssertNotNil(single.meetingToJoin(from: matches(single)))
        XCTAssertNil(group.meetingToJoin(from: matches(group)))
        XCTAssertTrue(matches(single, joined: Set(single.eventIDs)).isEmpty)
        preferences.eventAlerts.enabled = false
        XCTAssertTrue(matches(single).isEmpty)
        preferences.eventAlerts.enabled = true
        meeting.startDate = start.addingTimeInterval(120)
        XCTAssertTrue(matches(single).isEmpty)
        XCTAssertEqual(matches(group).count, 1)
        XCTAssertNil(group.meetingToJoin(from: matches(group)))
    }

    func testRemovingOneMeetingKeepsAGroupAlertForTheOthers() throws {
        let first = makeEvent()
        let second = makeEvent()
        let delivered = try request([first, second])
        let changes = EventNotificationChanges(
            desired: [], pending: [], delivered: [delivered],
            visibleIDs: [EventAlertID(event: second, calendar: calendar)], hidden: false
        )
        XCTAssertTrue(changes.clear.isEmpty)
    }

    @MainActor
    func testShortFocusKeepsTheTimerSoundUnlessTheEventAlreadyPlaysOne() throws {
        let reminders = PomodoroReminderService()
        let short = PomodoroReminderKind.focusCompleted(nextPhase: .idle, minutes: 0)
        XCTAssertEqual(reminders.effectivePreferences(for: short, preferences: .default), .default)
        let event = makeEvent()
        for sound in [false, true] {
            var preferences = MenuBarPreferences.default
            preferences.eventAlerts = EventAlertPreferences(enabled: true, soundEnabled: sound)
            let plan = try XCTUnwrap(EventAlertPlan.make(
                events: [event], now: start.addingTimeInterval(-3600), calendar: calendar,
                preferences: preferences, startReminders: [], suppressed: []
            ).first)
            reminders.shortFocusAlert = { plan }
            let effective = reminders.effectivePreferences(for: short, preferences: .default)
            XCTAssertFalse(effective.notificationsEnabled)
            XCTAssertEqual(effective.soundEnabled, !sound)
            XCTAssertEqual(reminders.effectivePreferences(for: .breakCompleted, preferences: .default), .default)
        }
    }

    func testIdempotentRefreshThenReplaceAndRemoveOnlyEventNotifications() throws {
        let event = makeEvent()
        let original = try request([event])
        let timer = UNNotificationRequest(identifier: "pomodoro-1", content: UNMutableNotificationContent(), trigger: nil)
        func changes(_ desired: [UNNotificationRequest], hidden: Bool = false) -> EventNotificationChanges {
            EventNotificationChanges(
                desired: desired, pending: [original, timer], delivered: [original, timer],
                visibleIDs: desired.isEmpty ? [] : [EventAlertID(event: event, calendar: calendar)], hidden: hidden
            )
        }
        let same = changes([try request([event])])
        XCTAssertTrue(same.cancel.isEmpty)
        XCTAssertTrue(same.schedule.isEmpty)
        XCTAssertTrue(same.clear.isEmpty)
        let masked = changes([try request([event], hidden: true)], hidden: true)
        XCTAssertTrue(masked.cancel.isEmpty)
        XCTAssertEqual(masked.clear, [original.identifier])
        XCTAssertEqual(masked.schedule.first?.identifier, original.identifier)
        XCTAssertEqual(masked.schedule.first?.content.title, L("Event"))
        XCTAssertNotNil(try changes([request([event], sound: true)]).schedule.first?.content.sound)
        event.title = "New title"
        XCTAssertEqual(try changes([request([event])]).schedule.first?.content.title, "New title")
        event.startDate = start.addingTimeInterval(900)
        let moved = changes([try request([event])])
        XCTAssertEqual(moved.cancel, [original.identifier])
        XCTAssertEqual(moved.clear, [original.identifier])
        XCTAssertEqual(moved.schedule.count, 1)
        XCTAssertNotEqual(moved.schedule.first?.identifier, original.identifier)
        let disabled = changes([])
        XCTAssertEqual(disabled.cancel, [original.identifier])
        XCTAssertEqual(disabled.clear, [original.identifier])
        XCTAssertTrue(disabled.schedule.isEmpty)
    }

    func testOccurrenceDecisionsSurviveRelaunchUntilStartAndNeverApplyToMovedMeeting() throws {
        let event = makeEvent()
        let first = EventAlertID(event: event, calendar: calendar)
        event.startDate = start.addingTimeInterval(600)
        let second = EventAlertID(event: event, calendar: calendar)
        var choices = EventAlertChoices()
        choices.setReminder(true, for: first)
        choices.setReminder(false, for: first)
        XCTAssertEqual(choices.skippedStarts, [first])
        XCTAssertTrue(choices.reminders.isEmpty)
        choices.setReminder(true, for: first)
        choices.markJoined(first)
        choices.setReminder(true, for: first)
        choices.setReminder(true, for: second)
        let data = try JSONEncoder().encode(choices)
        choices = try JSONDecoder().decode(EventAlertChoices.self, from: data)
        XCTAssertEqual(choices.joined, [first])
        XCTAssertEqual(choices.reminders, [second])
        XCTAssertTrue(choices.skippedStarts.isEmpty)
        choices.prune(at: start, active: [first])
        XCTAssertEqual(choices.joined, [first])
        choices.prune(at: start)
        XCTAssertTrue(choices.joined.isEmpty)
        XCTAssertEqual(choices.reminders, [second])
        choices.prune(at: second.start)
        XCTAssertEqual(choices, EventAlertChoices())
    }
}
