import XCTest
import EventKit
@testable import CalendarPro

final class CalendarItemTests: XCTestCase {

    func testPrivacyMakesItemsGenericWithoutChangingSourceTitles() {
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        event.title = "Private event"
        let reminder = EKReminder(eventStore: store)
        reminder.title = "Private reminder"
        XCTAssertEqual(CalendarItem.event(event).displayTitle(hidingTitles: true), L("Event"))
        XCTAssertEqual(CalendarItem.reminder(reminder).displayTitle(hidingTitles: true), L("Reminder"))
        XCTAssertEqual(CalendarItem.event(event).displayTitle(hidingTitles: false), event.title)
        XCTAssertEqual(CalendarItem.reminder(reminder).displayTitle(hidingTitles: false), reminder.title)
    }

    // MARK: - remindersAppURL

    func testRemindersAppURL_eventReturnsNil() {
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        event.title = "Test Event"
        let item = CalendarItem.event(event)
        XCTAssertNil(item.remindersAppURL)
    }

    func testRemindersAppURL_reminderWithExternalID() {
        let store = EKEventStore()
        let reminder = EKReminder(eventStore: store)
        reminder.title = "Test Reminder"
        let item = CalendarItem.reminder(reminder)

        // calendarItemExternalIdentifier may be nil/empty for unsaved reminders,
        // so the URL should be nil in that case.
        if let externalID = reminder.calendarItemExternalIdentifier,
           !externalID.isEmpty {
            let expected = URL(string: "x-apple-reminderkit://REMCDReminder/\(externalID)")
            XCTAssertEqual(item.remindersAppURL, expected)
        } else {
            XCTAssertNil(item.remindersAppURL)
        }
    }

    func testRemindersAppURL_urlScheme() {
        let store = EKEventStore()
        let reminder = EKReminder(eventStore: store)
        let item = CalendarItem.reminder(reminder)

        // Regardless of whether the URL is nil or not, if it exists it must
        // use the x-apple-reminderkit scheme.
        if let url = item.remindersAppURL {
            XCTAssertEqual(url.scheme, "x-apple-reminderkit")
            XCTAssertTrue(url.absoluteString.contains("REMCDReminder"))
        }
    }

    // MARK: - isReminder

    func testIsReminder_trueForReminder() {
        let store = EKEventStore()
        let reminder = EKReminder(eventStore: store)
        let item = CalendarItem.reminder(reminder)
        XCTAssertTrue(item.isReminder)
    }

    func testIsReminder_falseForEvent() {
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        let item = CalendarItem.event(event)
        XCTAssertFalse(item.isReminder)
    }

    // MARK: - isCanceled

    func testIsCanceled_falseForNormalEvent() {
        let item = CalendarItem.event(makeEvent(
            title: "会议",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0)
        ))

        XCTAssertFalse(item.isCanceled)
    }

    func testIsCanceled_trueForCanceledEvent() {
        let event = makeEvent(
            title: "取消会议",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0)
        )
        event.setValue(EKEventStatus.canceled.rawValue, forKey: "status")

        let item = CalendarItem.event(event)

        XCTAssertTrue(item.isCanceled)
    }

    func testIsCanceled_falseForReminder() {
        let item = CalendarItem.reminder(makeReminder(
            year: 2026,
            month: 4,
            day: 1,
            hour: 17,
            minute: 15
        ))

        XCTAssertFalse(item.isCanceled)
    }

    // MARK: - metadata

    func testMeetingLink_detectsTeamsEventFromURL() {
        let event = makeEvent(
            title: "MES Daily Review Meeting",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 15),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 45)
        )
        event.url = URL(string: "https://teams.microsoft.com/l/meetup-join/abc123")

        let item = CalendarItem.event(event)

        XCTAssertEqual(item.meetingLink?.platform, .microsoftTeams)
    }

    func testReminderRecurrenceText_returnsCompactSummary() {
        let reminder = makeReminder(year: 2026, month: 4, day: 1, hour: 20, minute: 0)
        reminder.recurrenceRules = [
            EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil)
        ]

        let item = CalendarItem.reminder(reminder)

        XCTAssertEqual(item.reminderRecurrenceText, L("Daily"))
    }

    func testReminderRecurrenceSummary_returnsDetailedSummaryFromSharedHelper() {
        let reminder = makeReminder(year: 2026, month: 4, day: 1, hour: 20, minute: 0)
        reminder.recurrenceRules = [
            EKRecurrenceRule(recurrenceWith: .weekly, interval: 2, end: nil)
        ]

        XCTAssertEqual(reminder.recurrenceSummary(style: .detailed), LF("Every %d Weeks", 2))
    }

    func testReminderRecurrenceText_returnsNilForNonRepeatingReminder() {
        let item = CalendarItem.reminder(makeReminder(year: 2026, month: 4, day: 1, hour: 20, minute: 0))

        XCTAssertNil(item.reminderRecurrenceText)
    }

    func testCalendarContextPresentation_keepsDistinctAccountTitle() {
        let presentation = CalendarContextPresentation(
            calendarTitle: "日历",
            sourceTitle: "yangyi13@lenovo.com"
        )

        XCTAssertEqual(presentation.calendarTitle, "日历")
        XCTAssertEqual(presentation.accountTitle, "yangyi13@lenovo.com")
    }

    func testCalendarContextPresentation_hidesDuplicateAccountTitle() {
        let presentation = CalendarContextPresentation(
            calendarTitle: "Calendar",
            sourceTitle: "calendar"
        )

        XCTAssertEqual(presentation.calendarTitle, "Calendar")
        XCTAssertNil(presentation.accountTitle)
    }

    func testCalendarContextPresentation_hidesEmptyAccountTitleAfterTrimming() {
        let presentation = CalendarContextPresentation(
            calendarTitle: "工作",
            sourceTitle: "   \n  "
        )

        XCTAssertEqual(presentation.calendarTitle, "工作")
        XCTAssertNil(presentation.accountTitle)
    }

    func testEventParticipationChoice_mapsAcceptedStatus() {
        XCTAssertEqual(EventParticipationChoice(participantStatus: .accepted), .accept)
    }

    func testEventParticipationChoice_mapsTentativeStatusToMaybe() {
        XCTAssertEqual(EventParticipationChoice(participantStatus: .tentative), .maybe)
    }

    func testEventParticipationChoice_mapsDeclinedStatus() {
        XCTAssertEqual(EventParticipationChoice(participantStatus: .declined), .decline)
    }

    func testEventParticipationChoice_returnsNilForPendingStatus() {
        XCTAssertNil(EventParticipationChoice(participantStatus: .pending))
    }

    func testCurrentUserParticipationChoice_returnsNilWithoutInviteContext() {
        let event = makeEvent(
            title: "普通会议",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0)
        )
        event.setValue(EKParticipantStatus.accepted.rawValue, forKey: "participationStatus")

        XCTAssertNil(event.currentUserParticipationChoice)
        XCTAssertNil(CalendarItem.event(event).currentUserParticipationChoice)
    }

    func testCurrentUserParticipationPresentation_returnsHiddenForUnrelatedEventWithoutInviteIdentity() {
        let event = makeEvent(
            title: "普通会议",
            start: makeDate(year: 2026, month: 4, day: 13, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 13, hour: 10, minute: 0)
        )

        XCTAssertEqual(event.currentUserParticipationPresentation, .hidden)
    }

    func testCanModifyCurrentUserParticipationChoice_requiresInviteContext() {
        let event = makeEvent(
            title: "普通会议",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0)
        )

        XCTAssertFalse(event.canModifyCurrentUserParticipationChoice)
    }

    func testIsRecurringParticipationSeries_trueForRecurringInvite() {
        let event = makeEvent(
            title: "重复会议",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0)
        )
        event.recurrenceRules = [
            EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: nil)
        ]

        XCTAssertTrue(event.isRecurringParticipationSeries)
    }

    func testIsRecurringParticipationSeries_falseForNonRecurringInvite() {
        let event = makeEvent(
            title: "单次会议",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0)
        )

        XCTAssertFalse(event.isRecurringParticipationSeries)
    }

    // MARK: - timeline

    func testHasExplicitTime_trueForTimedReminder() {
        let item = CalendarItem.reminder(makeReminder(year: 2026, month: 4, day: 1, hour: 17, minute: 15))

        XCTAssertTrue(item.hasExplicitTime)
        XCTAssertEqual(item.timelinePlacement(using: .gregorianMondayFirst), .timed(minutes: 17 * 60 + 15))
    }

    func testHasExplicitTime_falseForDateOnlyReminder() {
        let item = CalendarItem.reminder(makeDateOnlyReminder(year: 2026, month: 4, day: 1))

        XCTAssertFalse(item.hasExplicitTime)
        XCTAssertEqual(item.timelinePlacement(using: .gregorianMondayFirst), .untimed)
    }

    func testTimelineSnapshotSplitsTimedAllDayAndUntimedItems() {
        let timedEvent = CalendarItem.event(makeEvent(
            title: "站会",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0)
        ))
        let timedReminder = CalendarItem.reminder(makeReminder(
            year: 2026,
            month: 4,
            day: 1,
            hour: 17,
            minute: 15,
            title: "发布版本"
        ))
        let allDayEvent = CalendarItem.event(makeAllDayEvent(
            title: "清明节",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 23, minute: 59)
        ))
        let untimedReminder = CalendarItem.reminder(makeDateOnlyReminder(
            year: 2026,
            month: 4,
            day: 1,
            title: "补充周报"
        ))

        let snapshot = EventTimelineSnapshot.make(
            items: [allDayEvent, timedEvent, untimedReminder, timedReminder],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 8, minute: 30),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(snapshot.timedGroups.map(\.displayTime), ["09:00", "17:15"])
        XCTAssertEqual(snapshot.allDayItems.count, 1)
        XCTAssertEqual(snapshot.untimedItems.count, 1)
    }

    func testTimelineSnapshotCreatesIdenticalOverlapGroupForSameTimeEvents() throws {
        let firstEvent = CalendarItem.event(makeEvent(
            title: "Daily Review",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 30)
        ))
        let secondEvent = CalendarItem.event(makeEvent(
            title: "Project Sync",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 30)
        ))

        let snapshot = EventTimelineSnapshot.make(
            items: [firstEvent, secondEvent],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 16, minute: 0),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(snapshot.timedGroups.count, 1)
        let group = try XCTUnwrap(snapshot.timedGroups.first)
        XCTAssertEqual(group.displayTime, "17:00-17:30")
        XCTAssertEqual(group.startMinutes, 17 * 60)
        XCTAssertEqual(group.endMinutes, 17 * 60 + 30)
        let summary = try XCTUnwrap(group.overlapSummary)
        XCTAssertEqual(summary.kind, .identical)
        XCTAssertEqual(summary.itemCount, 2)
        XCTAssertEqual(summary.maximumConcurrentItemCount, 2)
        XCTAssertEqual(summary.overlapMinutes, 30)
    }

    func testTimelineSnapshotCreatesPartialOverlapGroupForStaggeredEvents() throws {
        let firstEvent = CalendarItem.event(makeEvent(
            title: "Daily Review",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 30)
        ))
        let secondEvent = CalendarItem.event(makeEvent(
            title: "MES Review",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 15),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 45)
        ))

        let snapshot = EventTimelineSnapshot.make(
            items: [firstEvent, secondEvent],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 16, minute: 0),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(snapshot.timedGroups.count, 1)
        let group = try XCTUnwrap(snapshot.timedGroups.first)
        XCTAssertEqual(group.displayTime, "17:00-17:45")
        XCTAssertEqual(group.startMinutes, 17 * 60)
        XCTAssertEqual(group.endMinutes, 17 * 60 + 45)
        let summary = try XCTUnwrap(group.overlapSummary)
        XCTAssertEqual(summary.kind, .partial)
        XCTAssertEqual(summary.itemCount, 2)
        XCTAssertEqual(summary.maximumConcurrentItemCount, 2)
        XCTAssertEqual(summary.overlapMinutes, 15)
    }

    func testTimelineSnapshotAssignsOverlapLaneItemsForSideBySideLayout() throws {
        let firstEvent = CalendarItem.event(makeEvent(
            title: "Daily Review",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 30)
        ))
        let secondEvent = CalendarItem.event(makeEvent(
            title: "MES Review",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 15),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 45)
        ))

        let snapshot = EventTimelineSnapshot.make(
            items: [firstEvent, secondEvent],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 20),
            calendar: .gregorianMondayFirst
        )

        let group = try XCTUnwrap(snapshot.timedGroups.first)
        XCTAssertEqual(group.laneCount, 2)
        XCTAssertEqual(group.laneItems.count, 2)

        let firstLaneItem = try XCTUnwrap(group.laneItems.first { $0.selectionIdentifier == firstEvent.selectionIdentifier })
        XCTAssertEqual(firstLaneItem.laneIndex, 0)
        XCTAssertEqual(firstLaneItem.startRatio, 0, accuracy: 0.001)
        XCTAssertEqual(firstLaneItem.endRatio, 2.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(firstLaneItem.currentProgress), 2.0 / 3.0, accuracy: 0.001)

        let secondLaneItem = try XCTUnwrap(group.laneItems.first { $0.selectionIdentifier == secondEvent.selectionIdentifier })
        XCTAssertEqual(secondLaneItem.laneIndex, 1)
        XCTAssertEqual(secondLaneItem.startRatio, 1.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(secondLaneItem.endRatio, 1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(secondLaneItem.currentProgress), 1.0 / 6.0, accuracy: 0.001)
    }

    func testTimelineSnapshotUsesGroupMarkerForOngoingOverlapGroup() throws {
        let firstEvent = CalendarItem.event(makeEvent(
            title: "Daily Review",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 30)
        ))
        let secondEvent = CalendarItem.event(makeEvent(
            title: "MES Review",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 15),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 45)
        ))

        let snapshot = EventTimelineSnapshot.make(
            items: [firstEvent, secondEvent],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 20),
            calendar: .gregorianMondayFirst
        )

        let marker = try XCTUnwrap(snapshot.marker)
        switch marker.position {
        case .withinGroup(let progress):
            XCTAssertEqual(progress, 20.0 / 45.0, accuracy: 0.001)
        default:
            XCTFail("Expected group-level marker for overlapping ongoing events")
        }
    }

    func testTimelineSnapshotClustersConnectedOverlapsAndCountsMaximumConcurrency() throws {
        let firstEvent = CalendarItem.event(makeEvent(
            title: "Long Review",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 18, minute: 0)
        ))
        let secondEvent = CalendarItem.event(makeEvent(
            title: "MES Review",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 15),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 45)
        ))
        let thirdEvent = CalendarItem.event(makeEvent(
            title: "Planning",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 30),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 18, minute: 15)
        ))

        let snapshot = EventTimelineSnapshot.make(
            items: [firstEvent, secondEvent, thirdEvent],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 16, minute: 0),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(snapshot.timedGroups.count, 1)
        let group = try XCTUnwrap(snapshot.timedGroups.first)
        XCTAssertEqual(group.displayTime, "17:00-18:15")
        XCTAssertEqual(group.startMinutes, 17 * 60)
        XCTAssertEqual(group.endMinutes, 18 * 60 + 15)
        let summary = try XCTUnwrap(group.overlapSummary)
        XCTAssertEqual(summary.kind, .partial)
        XCTAssertEqual(summary.itemCount, 3)
        XCTAssertEqual(summary.maximumConcurrentItemCount, 3)
        XCTAssertEqual(summary.overlapMinutes, 45)
    }

    func testTimelineSnapshotKeepsAdjacentTimedItemsSeparate() {
        let firstEvent = CalendarItem.event(makeEvent(
            title: "Morning",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0)
        ))
        let secondEvent = CalendarItem.event(makeEvent(
            title: "Next",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 11, minute: 0)
        ))

        let snapshot = EventTimelineSnapshot.make(
            items: [firstEvent, secondEvent],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 8, minute: 0),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(snapshot.timedGroups.map(\.displayTime), ["09:00", "10:00"])
        XCTAssertTrue(snapshot.timedGroups.allSatisfy { $0.overlapSummary == nil })
    }

    func testDayTimelineUsesRealMinuteGeometryForDurationEvent() throws {
        let event = CalendarItem.event(makeEvent(
            title: "设计评审",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0)
        ))

        let layout = EventDayTimelineLayout.make(
            items: [event],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 8, minute: 0),
            calendar: .gregorianMondayFirst
        )

        let positionedItem = try XCTUnwrap(layout.timedItems.first)
        XCTAssertEqual(positionedItem.startMinutes, 9 * 60)
        XCTAssertEqual(positionedItem.endMinutes, 10 * 60)
        XCTAssertEqual(positionedItem.durationMinutes, 60)
        XCTAssertEqual(positionedItem.yPosition(pointsPerMinute: 1), 540)
        XCTAssertEqual(positionedItem.height(pointsPerMinute: 1), 60)
    }

    func testDayTimelineKeepsIdleGapInSharedMinuteCoordinates() throws {
        let firstEvent = CalendarItem.event(makeEvent(
            title: "晨会",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0)
        ))
        let secondEvent = CalendarItem.event(makeEvent(
            title: "午间评审",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 11, minute: 30),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 12, minute: 0)
        ))

        let layout = EventDayTimelineLayout.make(
            items: [firstEvent, secondEvent],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 8, minute: 0),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(layout.timedItems.count, 2)
        let first = try XCTUnwrap(layout.timedItems.first)
        let second = try XCTUnwrap(layout.timedItems.last)
        XCTAssertEqual(second.startMinutes - first.endMinutes, 90)
        XCTAssertEqual(
            second.yPosition(pointsPerMinute: 1) - (first.yPosition(pointsPerMinute: 1) + first.height(pointsPerMinute: 1)),
            90
        )
    }

    func testDayTimelineClipsCrossDayEventToSelectedDayStart() throws {
        let event = CalendarItem.event(makeEvent(
            title: "跨日维护",
            start: makeDate(year: 2026, month: 3, day: 31, hour: 23, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 1, minute: 30)
        ))

        let layout = EventDayTimelineLayout.make(
            items: [event],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 12, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 30),
            calendar: .gregorianMondayFirst
        )

        let positionedItem = try XCTUnwrap(layout.timedItems.first)
        XCTAssertEqual(positionedItem.startMinutes, 0)
        XCTAssertEqual(positionedItem.endMinutes, 90)
    }

    func testDayTimelineClipsCrossDayEventToSelectedDayEnd() throws {
        let event = CalendarItem.event(makeEvent(
            title: "夜间发布",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 23, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 2, hour: 1, minute: 0)
        ))

        let layout = EventDayTimelineLayout.make(
            items: [event],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 12, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 22, minute: 0),
            calendar: .gregorianMondayFirst
        )

        let positionedItem = try XCTUnwrap(layout.timedItems.first)
        XCTAssertEqual(positionedItem.startMinutes, 23 * 60)
        XCTAssertEqual(positionedItem.endMinutes, 24 * 60)
    }

    func testDayTimelineModelsTimedReminderAsPointAtDueMinute() throws {
        let reminder = CalendarItem.reminder(makeReminder(
            year: 2026,
            month: 4,
            day: 1,
            hour: 17,
            minute: 15,
            title: "发布版本"
        ))

        let layout = EventDayTimelineLayout.make(
            items: [reminder],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 12, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 8, minute: 0),
            calendar: .gregorianMondayFirst
        )

        let positionedItem = try XCTUnwrap(layout.timedItems.first)
        XCTAssertTrue(positionedItem.isPoint)
        XCTAssertEqual(positionedItem.startMinutes, 17 * 60 + 15)
        XCTAssertEqual(positionedItem.endMinutes, 17 * 60 + 15)
        XCTAssertEqual(positionedItem.height(pointsPerMinute: 1), 0)
    }

    func testDayTimelineAssignsLanesOnlyToOverlappingItems() throws {
        let firstEvent = CalendarItem.event(makeEvent(
            title: "长会",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0)
        ))
        let overlappingEvent = CalendarItem.event(makeEvent(
            title: "并行会",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 30),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 30)
        ))
        let adjacentEvent = CalendarItem.event(makeEvent(
            title: "后续会",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 30),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 11, minute: 0)
        ))

        let layout = EventDayTimelineLayout.make(
            items: [firstEvent, overlappingEvent, adjacentEvent],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 12, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 8, minute: 0),
            calendar: .gregorianMondayFirst
        )

        let first = try XCTUnwrap(layout.timedItems.first { $0.item.selectionIdentifier == firstEvent.selectionIdentifier })
        let overlapping = try XCTUnwrap(layout.timedItems.first { $0.item.selectionIdentifier == overlappingEvent.selectionIdentifier })
        let adjacent = try XCTUnwrap(layout.timedItems.first { $0.item.selectionIdentifier == adjacentEvent.selectionIdentifier })

        XCTAssertEqual(first.laneCount, 2)
        XCTAssertEqual(overlapping.laneCount, 2)
        XCTAssertNotEqual(first.laneIndex, overlapping.laneIndex)
        XCTAssertEqual(adjacent.laneIndex, 0)
        XCTAssertEqual(adjacent.laneCount, 1)
    }

    func testDayTimelinePositionsCurrentTimeAtNinetyPercentOfEvent() throws {
        let event = CalendarItem.event(makeEvent(
            title: "专注工作",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 11, minute: 0)
        ))

        let layout = EventDayTimelineLayout.make(
            items: [event],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 54),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(layout.currentMinutes, 10 * 60 + 54)
        let positionedItem = try XCTUnwrap(layout.timedItems.first)
        XCTAssertEqual(try XCTUnwrap(positionedItem.currentProgress), 0.9, accuracy: 0.001)
        XCTAssertEqual(layout.initialScrollMinutes, 10 * 60 + 54)
        XCTAssertTrue(layout.centersInitialScrollTarget)
    }

    func testDayTimelineUsesContextBeforeFirstItemForNonTodaySelection() {
        let event = CalendarItem.event(makeEvent(
            title: "明日计划",
            start: makeDate(year: 2026, month: 4, day: 2, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 2, hour: 10, minute: 0)
        ))

        let layout = EventDayTimelineLayout.make(
            items: [event],
            selectedDate: makeDate(year: 2026, month: 4, day: 2, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0),
            calendar: .gregorianMondayFirst
        )

        XCTAssertNil(layout.currentMinutes)
        XCTAssertEqual(layout.initialScrollMinutes, 8 * 60 + 30)
        XCTAssertFalse(layout.centersInitialScrollTarget)
    }

    func testDayTimelineUsesNineAMContextForEmptyNonTodaySelection() {
        let layout = EventDayTimelineLayout.make(
            items: [],
            selectedDate: makeDate(year: 2026, month: 4, day: 2, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0),
            calendar: .gregorianMondayFirst
        )

        XCTAssertNil(layout.currentMinutes)
        XCTAssertEqual(layout.initialScrollMinutes, 9 * 60)
        XCTAssertFalse(layout.centersInitialScrollTarget)
    }

    func testDayTimelineCentersCurrentTimeForEmptyTodaySelection() {
        let layout = EventDayTimelineLayout.make(
            items: [],
            selectedDate: makeDate(year: 2026, month: 4, day: 2, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 2, hour: 14, minute: 20),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(layout.currentMinutes, 14 * 60 + 20)
        XCTAssertEqual(layout.initialScrollMinutes, 14 * 60 + 20)
        XCTAssertTrue(layout.centersInitialScrollTarget)
    }

    func testTimelineCreationSlotUsesFirstHalfHourForTenTwenty() throws {
        let range = try XCTUnwrap(EventTimelineCreationSlot.make(
            yPosition: 10 * 60 + 20,
            selectedDate: makeDate(year: 2026, month: 4, day: 2, hour: 0, minute: 0),
            pointsPerMinute: 1,
            calendar: .gregorianMondayFirst
        ))

        XCTAssertEqual(range.startDate, makeDate(year: 2026, month: 4, day: 2, hour: 10, minute: 0))
        XCTAssertEqual(range.endDate, makeDate(year: 2026, month: 4, day: 2, hour: 10, minute: 30))
    }

    func testTimelineCreationSlotUsesSecondHalfHourForTenForty() throws {
        let range = try XCTUnwrap(EventTimelineCreationSlot.make(
            yPosition: 10 * 60 + 40,
            selectedDate: makeDate(year: 2026, month: 4, day: 2, hour: 0, minute: 0),
            pointsPerMinute: 1,
            calendar: .gregorianMondayFirst
        ))

        XCTAssertEqual(range.startDate, makeDate(year: 2026, month: 4, day: 2, hour: 10, minute: 30))
        XCTAssertEqual(range.endDate, makeDate(year: 2026, month: 4, day: 2, hour: 11, minute: 0))
    }

    func testTimelineCreationSlotTreatsExactHalfHourAsSecondSlot() throws {
        let range = try XCTUnwrap(EventTimelineCreationSlot.make(
            yPosition: 10 * 60 + 30,
            selectedDate: makeDate(year: 2026, month: 4, day: 2, hour: 0, minute: 0),
            pointsPerMinute: 1,
            calendar: .gregorianMondayFirst
        ))

        XCTAssertEqual(range.startDate, makeDate(year: 2026, month: 4, day: 2, hour: 10, minute: 30))
        XCTAssertEqual(range.endDate, makeDate(year: 2026, month: 4, day: 2, hour: 11, minute: 0))
    }

    func testTimelineCreationSlotClampsOutsideCoordinatesToDayBounds() throws {
        let selectedDate = makeDate(year: 2026, month: 4, day: 2, hour: 0, minute: 0)
        let beforeDay = try XCTUnwrap(EventTimelineCreationSlot.make(
            yPosition: -20,
            selectedDate: selectedDate,
            pointsPerMinute: 1,
            calendar: .gregorianMondayFirst
        ))
        let afterDay = try XCTUnwrap(EventTimelineCreationSlot.make(
            yPosition: 1_500,
            selectedDate: selectedDate,
            pointsPerMinute: 1,
            calendar: .gregorianMondayFirst
        ))

        XCTAssertEqual(beforeDay.startDate, makeDate(year: 2026, month: 4, day: 2, hour: 0, minute: 0))
        XCTAssertEqual(beforeDay.endDate, makeDate(year: 2026, month: 4, day: 2, hour: 0, minute: 30))
        XCTAssertEqual(afterDay.startDate, makeDate(year: 2026, month: 4, day: 2, hour: 23, minute: 30))
        XCTAssertEqual(afterDay.endDate, makeDate(year: 2026, month: 4, day: 3, hour: 0, minute: 0))
    }

    func testTimelineCreationSlotRejectsInvalidScale() {
        XCTAssertNil(EventTimelineCreationSlot.make(
            yPosition: 600,
            selectedDate: makeDate(year: 2026, month: 4, day: 2, hour: 0, minute: 0),
            pointsPerMinute: 0,
            calendar: .gregorianMondayFirst
        ))
    }

    func testTimelineSnapshotPrefersOngoingGroupForMarker() {
        let ongoingEvent = CalendarItem.event(makeEvent(
            title: "评审会",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 12, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 13, minute: 0)
        ))
        let laterReminder = CalendarItem.reminder(makeReminder(
            year: 2026,
            month: 4,
            day: 1,
            hour: 17,
            minute: 0
        ))

        let snapshot = EventTimelineSnapshot.make(
            items: [ongoingEvent, laterReminder],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 12, minute: 30),
            calendar: .gregorianMondayFirst
        )

        guard let marker = snapshot.marker else {
            return XCTFail("Expected marker for ongoing event")
        }

        XCTAssertEqual(marker.groupID, "12:00")
        switch marker.position {
        case .withinItem(let selectionIdentifier, let progress):
            XCTAssertEqual(selectionIdentifier, ongoingEvent.selectionIdentifier)
            XCTAssertEqual(progress, 0.5, accuracy: 0.001)
        default:
            XCTFail("Expected withinItem marker")
        }
        XCTAssertEqual(snapshot.scrollTargetGroupID, "12:00")
    }

    func testTimelineProgressReturnsElapsedRatioForOngoingEvent() {
        let item = CalendarItem.event(makeEvent(
            title: "评审会",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 11, minute: 0)
        ))

        let progress = item.timelineProgress(
            at: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 18),
            calendar: .gregorianMondayFirst
        )

        guard let progress else {
            return XCTFail("Expected progress for ongoing event")
        }

        XCTAssertEqual(progress, 0.3, accuracy: 0.001)
    }

    func testTimelineProgressReturnsCenteredValueForCurrentMinuteReminder() {
        let item = CalendarItem.reminder(makeReminder(
            year: 2026,
            month: 4,
            day: 1,
            hour: 17,
            minute: 15
        ))

        let progress = item.timelineProgress(
            at: makeDate(year: 2026, month: 4, day: 1, hour: 17, minute: 15),
            calendar: .gregorianMondayFirst
        )

        guard let progress else {
            return XCTFail("Expected progress for current-minute reminder")
        }

        XCTAssertEqual(progress, 0.5, accuracy: 0.001)
    }

    func testTimelineSnapshotFallsBackToNextDisplayedTimeGroup() {
        let morningEvent = CalendarItem.event(makeEvent(
            title: "晨会",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 30)
        ))
        let futureReminder = CalendarItem.reminder(makeReminder(
            year: 2026,
            month: 4,
            day: 1,
            hour: 17,
            minute: 15
        ))

        let snapshot = EventTimelineSnapshot.make(
            items: [morningEvent, futureReminder],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(snapshot.marker, EventTimelineMarker(groupID: "17:15", position: .beforeGroup))
        XCTAssertEqual(snapshot.scrollTargetGroupID, "17:15")
    }

    func testTimelineSnapshotPlacesMarkerBeforeMixedReminderGroupUsingDisplayedTime() {
        let overdueReminder = CalendarItem.reminder(makeReminder(
            year: 2026,
            month: 3,
            day: 31,
            hour: 20,
            minute: 0,
            title: "昨晚待办"
        ))
        let futureReminder = CalendarItem.reminder(makeReminder(
            year: 2026,
            month: 4,
            day: 1,
            hour: 20,
            minute: 0,
            title: "今晚待办"
        ))
        let laterEvent = CalendarItem.event(makeEvent(
            title: "夜间会议",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 21, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 21, minute: 30)
        ))

        let snapshot = EventTimelineSnapshot.make(
            items: [overdueReminder, futureReminder, laterEvent],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 18, minute: 20),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(snapshot.timedGroups.map(\.displayTime), ["20:00", "21:00"])
        XCTAssertEqual(snapshot.timedGroups.first?.items.count, 2)
        XCTAssertEqual(snapshot.marker, EventTimelineMarker(groupID: "20:00", position: .beforeGroup))
        XCTAssertEqual(snapshot.scrollTargetGroupID, "20:00")
    }

    func testTimelineSnapshotDoesNotShowMarkerForNonTodaySelection() {
        let event = CalendarItem.event(makeEvent(
            title: "旧会议",
            start: makeDate(year: 2026, month: 3, day: 31, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 3, day: 31, hour: 10, minute: 0)
        ))

        let snapshot = EventTimelineSnapshot.make(
            items: [event],
            selectedDate: makeDate(year: 2026, month: 3, day: 31, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0),
            calendar: .gregorianMondayFirst
        )

        XCTAssertNil(snapshot.marker)
        XCTAssertNil(snapshot.scrollTargetGroupID)
    }

    // MARK: - activeTimedItemInfo

    func testActiveTimedItemInfoReturnsNilIndexForNonTodaySelection() {
        let event = CalendarItem.event(makeEvent(
            title: "会议",
            start: makeDate(year: 2026, month: 3, day: 31, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 3, day: 31, hour: 10, minute: 0)
        ))

        let info = EventTimelineSnapshot.activeTimedItemInfo(
            items: [event],
            selectedDate: makeDate(year: 2026, month: 3, day: 31, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0),
            calendar: .gregorianMondayFirst
        )

        XCTAssertNil(info.activeIndex)
        XCTAssertEqual(info.timedCount, 1)
    }

    func testActiveTimedItemInfoReturnsOngoingItemIndex() {
        let morningEvent = CalendarItem.event(makeEvent(
            title: "晨会",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 30)
        ))
        let ongoingEvent = CalendarItem.event(makeEvent(
            title: "进行中",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 11, minute: 0)
        ))
        let laterEvent = CalendarItem.event(makeEvent(
            title: "下午",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 14, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 15, minute: 0)
        ))

        let info = EventTimelineSnapshot.activeTimedItemInfo(
            items: [morningEvent, ongoingEvent, laterEvent],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 30),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(info.activeIndex, 2)
        XCTAssertEqual(info.timedCount, 3)
    }

    func testActiveTimedItemInfoReturnsNextFutureItemIndex() {
        let morningEvent = CalendarItem.event(makeEvent(
            title: "晨会",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 30)
        ))
        let afternoonEvent = CalendarItem.event(makeEvent(
            title: "下午会",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 14, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 15, minute: 0)
        ))

        let info = EventTimelineSnapshot.activeTimedItemInfo(
            items: [morningEvent, afternoonEvent],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(info.activeIndex, 2)
        XCTAssertEqual(info.timedCount, 2)
    }

    func testActiveTimedItemInfoReturnsLastItemWhenAllPast() {
        let event = CalendarItem.event(makeEvent(
            title: "晨会",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 9, minute: 30)
        ))

        let info = EventTimelineSnapshot.activeTimedItemInfo(
            items: [event],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(info.activeIndex, 1)
        XCTAssertEqual(info.timedCount, 1)
    }

    func testActiveTimedItemInfoExcludesAllDayAndUntimed() {
        let allDayEvent = CalendarItem.event(makeAllDayEvent(
            title: "全天",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 23, minute: 59)
        ))
        let timedEvent = CalendarItem.event(makeEvent(
            title: "定时",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 11, minute: 0)
        ))
        let untimedReminder = CalendarItem.reminder(makeDateOnlyReminder(
            year: 2026, month: 4, day: 1
        ))

        let info = EventTimelineSnapshot.activeTimedItemInfo(
            items: [allDayEvent, timedEvent, untimedReminder],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 30),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(info.activeIndex, 1)
        XCTAssertEqual(info.timedCount, 1)
    }

    // MARK: - agenda list timeline

    func testAgendaLayoutShowsOngoingEventAndNextReminderAroundNowLine() {
        let layout = EventAgendaTimelineLayout.make(
            items: makeAgendaSample(),
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 15, minute: 12),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(
            layout.items.map(\.title),
            ["iChain SDK 方案沟通", "交房租", "LSSC 茶话会", "豆包英语语音练习", "晚间运动"]
        )
        XCTAssertEqual(layout.markerIndex, 3)
        XCTAssertEqual(layout.itemStates, [
            .regular,
            .regular,
            .active(.ongoing),
            .next,
            .regular
        ])
    }

    func testAgendaLayoutHighlightsNextItemBeforeStart() {
        let layout = EventAgendaTimelineLayout.make(
            items: makeAgendaSample(),
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 14, minute: 55),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(layout.markerIndex, 2)
        XCTAssertEqual(layout.itemStates, [
            .regular,
            .regular,
            .next,
            .regular,
            .regular
        ])
    }

    func testAgendaLayoutClearsEndedEventAtExclusiveEndAndAdvancesHeader() {
        let items = makeAgendaSample()
        let selectedDate = makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0)
        let now = makeDate(year: 2026, month: 4, day: 1, hour: 15, minute: 30)
        let layout = EventAgendaTimelineLayout.make(
            items: items,
            selectedDate: selectedDate,
            now: now,
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(layout.markerIndex, 3)
        XCTAssertEqual(layout.itemStates[2], .regular)
        XCTAssertEqual(layout.itemStates[3], .next)
        XCTAssertEqual(items[2].timelineStatus(at: now, calendar: .gregorianMondayFirst), .past)
        XCTAssertNil(items[2].timelineProgress(at: now, calendar: .gregorianMondayFirst))
        let dayTimeline = EventDayTimelineLayout.make(
            items: [items[2]],
            selectedDate: selectedDate,
            now: now,
            calendar: .gregorianMondayFirst
        )
        XCTAssertNil(dayTimeline.timedItems.first?.currentProgress)

        let info = EventTimelineSnapshot.activeTimedItemInfo(
            items: items,
            selectedDate: selectedDate,
            now: now,
            calendar: .gregorianMondayFirst
        )
        XCTAssertEqual(info.activeIndex, 4)
        XCTAssertEqual(info.timedCount, 5)
    }

    func testTimelineStatusTreatsZeroDurationEventAsActiveOnlyAtStart() {
        let start = makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0)
        let item = CalendarItem.event(makeEvent(title: "零时长提醒", start: start, end: start))

        XCTAssertEqual(item.timelineStatus(at: start, calendar: .gregorianMondayFirst), .ongoing)
        XCTAssertEqual(item.timelineProgress(at: start, calendar: .gregorianMondayFirst), 0.5)
        XCTAssertEqual(
            item.timelineStatus(at: start.addingTimeInterval(1), calendar: .gregorianMondayFirst),
            .past
        )
        XCTAssertNil(item.timelineProgress(at: start.addingTimeInterval(1), calendar: .gregorianMondayFirst))

        let layout = EventAgendaTimelineLayout.make(
            items: [item],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: start,
            calendar: .gregorianMondayFirst
        )
        XCTAssertEqual(layout.markerIndex, 1)
        XCTAssertEqual(layout.itemStates, [.active(.ongoing)])
    }

    func testAgendaLayoutMarksDueReminderAndMovesLineToEndOfDay() {
        let selectedDate = makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0)
        let dueLayout = EventAgendaTimelineLayout.make(
            items: makeAgendaSample(),
            selectedDate: selectedDate,
            now: makeDate(year: 2026, month: 4, day: 1, hour: 21, minute: 0),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(dueLayout.markerIndex, 4)
        XCTAssertEqual(dueLayout.itemStates, [
            .regular,
            .regular,
            .regular,
            .active(.due),
            .next
        ])

        let endedLayout = EventAgendaTimelineLayout.make(
            items: makeAgendaSample(),
            selectedDate: selectedDate,
            now: makeDate(year: 2026, month: 4, day: 1, hour: 21, minute: 35),
            calendar: .gregorianMondayFirst
        )
        XCTAssertEqual(endedLayout.markerIndex, 5)
        XCTAssertEqual(endedLayout.itemStates, Array(repeating: .regular, count: 5))
    }

    func testAgendaLayoutMarksRecurringReminderDueByDisplayedTime() {
        let reminder = makeReminder(
            year: 2026,
            month: 3,
            day: 31,
            hour: 21,
            minute: 0,
            title: "每日复盘"
        )
        reminder.recurrenceRules = [
            EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil)
        ]

        let layout = EventAgendaTimelineLayout.make(
            items: [.reminder(reminder)],
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 1, hour: 21, minute: 0),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(layout.markerIndex, 1)
        XCTAssertEqual(layout.itemStates, [.active(.due)])
    }

    func testAgendaLayoutSkipsCanceledAndCompletedItemsForStateButKeepsChronology() throws {
        let sample = makeAgendaSample()
        guard case .event(let teaEvent) = sample[2],
              case .reminder(let englishReminder) = sample[3],
              case .reminder(let workoutReminder) = sample[4] else {
            return XCTFail("Expected agenda sample items")
        }
        teaEvent.setValue(EKEventStatus.canceled.rawValue, forKey: "status")
        englishReminder.isCompleted = true
        let items = [
            CalendarItem.event(teaEvent),
            CalendarItem.reminder(englishReminder),
            CalendarItem.reminder(workoutReminder)
        ]
        let selectedDate = makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0)

        let beforeDue = EventAgendaTimelineLayout.make(
            items: items,
            selectedDate: selectedDate,
            now: makeDate(year: 2026, month: 4, day: 1, hour: 15, minute: 12),
            calendar: .gregorianMondayFirst
        )
        XCTAssertEqual(beforeDue.markerIndex, 1)
        XCTAssertEqual(beforeDue.itemStates, [.regular, .regular, .next])

        let atDue = EventAgendaTimelineLayout.make(
            items: items,
            selectedDate: selectedDate,
            now: makeDate(year: 2026, month: 4, day: 1, hour: 21, minute: 0),
            calendar: .gregorianMondayFirst
        )
        XCTAssertEqual(atDue.markerIndex, 2)
        XCTAssertEqual(atDue.itemStates, [.regular, .regular, .next])

        let info = EventTimelineSnapshot.activeTimedItemInfo(
            items: items,
            selectedDate: selectedDate,
            now: makeDate(year: 2026, month: 4, day: 1, hour: 21, minute: 0),
            calendar: .gregorianMondayFirst
        )
        XCTAssertEqual(info.activeIndex, 3)
        XCTAssertEqual(info.timedCount, 3)
    }

    func testAgendaLayoutKeepsAllDayAndUntimedOutsideTimeline() {
        let allDay = CalendarItem.event(makeAllDayEvent(
            title: "全天",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 2, hour: 0, minute: 0)
        ))
        let meeting = CalendarItem.event(makeEvent(
            title: "会议",
            start: makeDate(year: 2026, month: 4, day: 1, hour: 15, minute: 0),
            end: makeDate(year: 2026, month: 4, day: 1, hour: 16, minute: 0)
        ))
        let untimed = CalendarItem.reminder(makeDateOnlyReminder(
            year: 2026,
            month: 4,
            day: 1,
            title: "无时间"
        ))
        let selectedDate = makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0)
        let layout = EventAgendaTimelineLayout.make(
            items: [untimed, meeting, allDay],
            selectedDate: selectedDate,
            now: makeDate(year: 2026, month: 4, day: 1, hour: 14, minute: 55),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(layout.items.map(\.title), ["全天", "会议", "无时间"])
        XCTAssertEqual(layout.markerIndex, 1)
        XCTAssertEqual(layout.itemStates, [.regular, .next, .regular])

        let afterMeeting = EventAgendaTimelineLayout.make(
            items: [untimed, meeting, allDay],
            selectedDate: selectedDate,
            now: makeDate(year: 2026, month: 4, day: 1, hour: 16, minute: 5),
            calendar: .gregorianMondayFirst
        )
        XCTAssertEqual(afterMeeting.markerIndex, 2)
        XCTAssertEqual(afterMeeting.itemStates, Array(repeating: .regular, count: 3))

        let noTimedItems = EventAgendaTimelineLayout.make(
            items: [untimed, allDay],
            selectedDate: selectedDate,
            now: makeDate(year: 2026, month: 4, day: 1, hour: 16, minute: 5),
            calendar: .gregorianMondayFirst
        )
        XCTAssertNil(noTimedItems.markerIndex)
    }

    func testAgendaLayoutHidesNowLineOutsideToday() {
        let layout = EventAgendaTimelineLayout.make(
            items: makeAgendaSample(),
            selectedDate: makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0),
            now: makeDate(year: 2026, month: 4, day: 2, hour: 15, minute: 12),
            calendar: .gregorianMondayFirst
        )

        XCTAssertNil(layout.markerIndex)
        XCTAssertEqual(layout.itemStates, Array(repeating: .regular, count: 5))
    }

    func testAgendaLayoutPlacesCarriedEventAboveNowLineInAppTimeZone() {
        let shanghai = calendar(in: "Asia/Shanghai")
        let carriedEvent = makeEvent(
            title: "跨夜发布",
            start: date(2026, 12, 17, hour: 23, minute: 0, calendar: shanghai),
            end: date(2026, 12, 18, hour: 16, minute: 0, calendar: shanghai)
        )
        carriedEvent.timeZone = shanghai.timeZone
        let afternoonEvent = makeEvent(
            title: "下午评审",
            start: date(2026, 12, 18, hour: 15, minute: 0, calendar: shanghai),
            end: date(2026, 12, 18, hour: 16, minute: 0, calendar: shanghai)
        )
        afternoonEvent.timeZone = shanghai.timeZone

        let layout = EventAgendaTimelineLayout.make(
            items: [.event(afternoonEvent), .event(carriedEvent)],
            selectedDate: date(2026, 12, 18, hour: 0, minute: 0, calendar: shanghai),
            now: date(2026, 12, 18, hour: 10, minute: 0, calendar: shanghai),
            calendar: shanghai
        )

        XCTAssertEqual(layout.items.map(\.title), ["跨夜发布", "下午评审"])
        XCTAssertEqual(layout.markerIndex, 1)
        XCTAssertEqual(layout.itemStates, [.active(.ongoing), .next])
    }

    func testAgendaLayoutSharesNowLineAcrossConcurrentActiveItems() {
        let selectedDate = makeDate(year: 2026, month: 4, day: 1, hour: 0, minute: 0)
        let items: [CalendarItem] = [
            .event(makeEvent(
                title: "专注工作",
                start: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0),
                end: makeDate(year: 2026, month: 4, day: 1, hour: 11, minute: 0)
            )),
            .event(makeEvent(
                title: "站会",
                start: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 15),
                end: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 45)
            )),
            .reminder(makeReminder(
                year: 2026,
                month: 4,
                day: 1,
                hour: 10,
                minute: 30,
                title: "提交进展"
            )),
            .event(makeEvent(
                title: "午餐",
                start: makeDate(year: 2026, month: 4, day: 1, hour: 14, minute: 0),
                end: makeDate(year: 2026, month: 4, day: 1, hour: 15, minute: 0)
            ))
        ]
        let layout = EventAgendaTimelineLayout.make(
            items: items,
            selectedDate: selectedDate,
            now: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 30),
            calendar: .gregorianMondayFirst
        )

        XCTAssertEqual(layout.markerIndex, 3)
        XCTAssertEqual(layout.itemStates, [
            .active(.ongoing),
            .active(.ongoing),
            .active(.due),
            .next
        ])
    }

    func testFixedEventPreservesInstantWhenAppZoneChangesAcrossYearBoundary() {
        let shanghai = calendar(in: "Asia/Shanghai")
        let losAngeles = calendar(in: "America/Los_Angeles")
        let start = date(2027, 1, 1, hour: 0, minute: 30, calendar: shanghai)
        let event = makeEvent(start: start, end: start.addingTimeInterval(3600))
        event.timeZone = shanghai.timeZone
        let item = CalendarItem.event(event)

        XCTAssertEqual(item.startDate(using: shanghai), start)
        XCTAssertEqual(item.startDate(using: losAngeles), start)
        XCTAssertEqual(item.endDate(using: losAngeles), event.endDate)
        XCTAssertEqual(losAngeles.component(.year, from: item.startDate(using: losAngeles)!), 2026)
        XCTAssertEqual(item.timelinePlacement(using: losAngeles), .timed(minutes: 8 * 60 + 30))
    }

    func testFloatingEventUsesAppWallTimeForTimelineAndProgress() {
        let system = CalendarItemDateResolver.systemCalendar
        let appCalendar = calendar(in: "America/Los_Angeles")
        let rawStart = date(2026, 12, 31, hour: 23, minute: 0, calendar: system)
        let rawEnd = date(2026, 12, 31, hour: 23, minute: 30, calendar: system)
        let event = makeEvent(start: rawStart, end: rawEnd)
        event.timeZone = nil
        let item = CalendarItem.event(event)
        let appStart = date(2026, 12, 31, hour: 23, minute: 0, calendar: appCalendar)
        let appNow = date(2026, 12, 31, hour: 23, minute: 15, calendar: appCalendar)

        XCTAssertEqual(item.startDate(using: appCalendar), appStart)
        XCTAssertEqual(item.timelinePlacement(using: appCalendar), .timed(minutes: 23 * 60))
        XCTAssertEqual(item.timelineStatus(at: appNow, calendar: appCalendar), .ongoing)
        XCTAssertEqual(item.timelineProgress(at: appNow, calendar: appCalendar), 0.5)
        XCTAssertEqual(event.startDate, rawStart)
        XCTAssertNil(event.timeZone)
    }

    func testDateOnlyReminderPreservesCivilDayDespiteStoredSourceTimeZone() {
        let shanghai = calendar(in: "Asia/Shanghai")
        let losAngeles = calendar(in: "America/Los_Angeles")
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.dueDateComponents = DateComponents(
            calendar: shanghai,
            timeZone: shanghai.timeZone,
            year: 2027,
            month: 1,
            day: 1
        )
        let item = CalendarItem.reminder(reminder)

        XCTAssertEqual(item.startDate(using: losAngeles), date(2027, 1, 1, calendar: losAngeles))
        XCTAssertEqual(item.timelinePlacement(using: losAngeles), .untimed)
    }

    func testFloatingReminderIgnoresEmbeddedCalendarTimeZone() {
        let shanghai = calendar(in: "Asia/Shanghai")
        let losAngeles = calendar(in: "America/Los_Angeles")
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.dueDateComponents = DateComponents(
            calendar: shanghai,
            year: 2027,
            month: 1,
            day: 1,
            hour: 0,
            minute: 30
        )
        let item = CalendarItem.reminder(reminder)

        XCTAssertEqual(item.startDate(using: losAngeles), date(2027, 1, 1, hour: 0, minute: 30, calendar: losAngeles))
        XCTAssertEqual(item.timelinePlacement(using: losAngeles), .timed(minutes: 30))
        XCTAssertEqual(item.timelineStatus(
            at: date(2027, 1, 1, hour: 0, minute: 30, calendar: losAngeles),
            calendar: losAngeles
        ), .ongoing)
    }

    func testFixedReminderRetainsInstantAndDisplaysPreviousAppDay() {
        let shanghai = calendar(in: "Asia/Shanghai")
        let losAngeles = calendar(in: "America/Los_Angeles")
        let components = DateComponents(
            calendar: shanghai,
            timeZone: shanghai.timeZone,
            year: 2027,
            month: 1,
            day: 1,
            hour: 0,
            minute: 30
        )
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.dueDateComponents = components
        let item = CalendarItem.reminder(reminder)

        XCTAssertEqual(item.startDate(using: losAngeles), shanghai.date(from: components))
        XCTAssertEqual(item.timelinePlacement(using: losAngeles), .timed(minutes: 8 * 60 + 30))
        XCTAssertEqual(losAngeles.component(.day, from: item.startDate(using: losAngeles)!), 31)
    }

    func testWallDateRebasingUsesCalendarArithmeticAcrossShortAndLongDays() {
        let utc = calendar(in: "UTC")
        let losAngeles = calendar(in: "America/Los_Angeles")
        for (month, day, hours) in [(3, 8, 23), (11, 1, 25)] {
            let sourceStart = date(2026, month, day, calendar: utc)
            let sourceEnd = utc.date(byAdding: .day, value: 1, to: sourceStart)!
            let appStart = CalendarItemDateResolver.rebase(sourceStart, from: utc, to: losAngeles)
            let appEnd = CalendarItemDateResolver.rebase(sourceEnd, from: utc, to: losAngeles)

            XCTAssertEqual(appEnd.timeIntervalSince(appStart), Double(hours * 3600))
            XCTAssertEqual(losAngeles.component(.hour, from: appStart), 0)
            XCTAssertEqual(losAngeles.component(.hour, from: appEnd), 0)
        }
    }

    func testRebasingUnchangedZonePreservesSecondRepeatedHourAndFractionalSeconds() {
        let losAngeles = calendar(in: "America/Los_Angeles")
        let firstOccurrence = date(2026, 11, 1, hour: 1, minute: 30, calendar: losAngeles)
        let secondOccurrence = firstOccurrence.addingTimeInterval(3600.123456)

        XCTAssertEqual(losAngeles.component(.hour, from: secondOccurrence), 1)
        XCTAssertEqual(
            CalendarItemDateResolver.rebase(secondOccurrence, from: losAngeles, to: losAngeles),
            secondOccurrence
        )
    }

    func testCalendarSnapshotResolvesAutoupdatingTimeZoneToFixedIdentifier() {
        var calendar = Calendar.autoupdatingCurrent
        calendar.timeZone = .autoupdatingCurrent
        let capturedIdentifier = calendar.timeZone.identifier

        let snapshot = CalendarItemDateResolver.snapshot(calendar)

        XCTAssertEqual(snapshot.timeZone, TimeZone(identifier: capturedIdentifier))
        XCTAssertEqual(snapshot.identifier, calendar.identifier)
        XCTAssertEqual(snapshot.firstWeekday, calendar.firstWeekday)
    }

    private func calendar(in identifier: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: identifier)!
        return calendar
    }

    private func date(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        hour: Int = 0,
        minute: Int = 0,
        calendar: Calendar
    ) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func makeEvent(title: String = "会议", start: Date, end: Date) -> EKEvent {
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = start
        event.endDate = end
        event.timeZone = TimeZone(secondsFromGMT: 0)
        event.calendar = EKCalendar(for: .event, eventStore: store)
        return event
    }

    private func makeAllDayEvent(title: String = "全天事件", start: Date, end: Date) -> EKEvent {
        let event = makeEvent(title: title, start: start, end: end)
        event.isAllDay = true
        return event
    }

    private func makeReminder(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int,
        title: String = "提醒"
    ) -> EKReminder {
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.title = title
        reminder.dueDateComponents = DateComponents(
            calendar: Calendar.gregorianMondayFirst,
            timeZone: TimeZone(secondsFromGMT: 0),
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        )
        return reminder
    }

    private func makeDateOnlyReminder(
        year: Int,
        month: Int,
        day: Int,
        title: String = "日期提醒"
    ) -> EKReminder {
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.title = title
        reminder.dueDateComponents = DateComponents(
            calendar: Calendar.gregorianMondayFirst,
            timeZone: TimeZone(secondsFromGMT: 0),
            year: year,
            month: month,
            day: day
        )
        return reminder
    }

    private func makeDate(year: Int, month: Int, day: Int, hour: Int, minute: Int) -> Date {
        DateComponents(
            calendar: Calendar.gregorianMondayFirst,
            timeZone: TimeZone(secondsFromGMT: 0),
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        ).date!
    }

    private func makeAgendaSample() -> [CalendarItem] {
        let rentReminder = makeReminder(
            year: 2026,
            month: 4,
            day: 1,
            hour: 10,
            minute: 0,
            title: "交房租"
        )
        rentReminder.isCompleted = true

        return [
            .event(makeEvent(
                title: "iChain SDK 方案沟通",
                start: makeDate(year: 2026, month: 4, day: 1, hour: 10, minute: 0),
                end: makeDate(year: 2026, month: 4, day: 1, hour: 11, minute: 0)
            )),
            .reminder(rentReminder),
            .event(makeEvent(
                title: "LSSC 茶话会",
                start: makeDate(year: 2026, month: 4, day: 1, hour: 15, minute: 0),
                end: makeDate(year: 2026, month: 4, day: 1, hour: 15, minute: 30)
            )),
            .reminder(makeReminder(
                year: 2026,
                month: 4,
                day: 1,
                hour: 21,
                minute: 0,
                title: "豆包英语语音练习"
            )),
            .reminder(makeReminder(
                year: 2026,
                month: 4,
                day: 1,
                hour: 21,
                minute: 30,
                title: "晚间运动"
            ))
        ]
    }
}
