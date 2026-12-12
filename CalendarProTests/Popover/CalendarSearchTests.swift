import EventKit
import XCTest
@testable import CalendarPro

final class CalendarSearchTests: XCTestCase {
    func testVisibleDestinationIsPreselectedWithoutRemovingOtherChoices() {
        let store = EKEventStore()
        let other = EKCalendar(for: .event, eventStore: store)
        let visible = EKCalendar(for: .event, eventStore: store)
        let calendars = [other, visible]
        let ordered = CalendarSearchScope.prioritizingVisible(calendars, ids: [visible.calendarIdentifier])
        XCTAssertTrue(ordered.first === visible)
        XCTAssertTrue(ordered.last === other)
        XCTAssertTrue(CalendarSearchScope.prioritizingVisible(calendars, ids: []).first === other)
        XCTAssertTrue(CalendarSearchScope.prioritizingVisible(calendars, ids: ["missing"]).first === other)
    }

    func testSearchUsesActiveViewSourceFiltersAndBoardFallback() {
        var preferences = MenuBarPreferences.previewShort
        preferences.enabledCalendarIDs = ["personal"]
        preferences.showReminders = false
        preferences.upcomingEnabledCalendarIDs = ["work"]
        preferences.upcomingIncludeReminders = true
        preferences.upcomingEnabledReminderCalendarIDs = ["office"]
        preferences.boardEnabledReminderCalendarIDs = ["chores"]
        preferences.eventListMode = .day
        XCTAssertEqual(CalendarSearchScope(preferences).calendars, ["personal"])
        XCTAssertNil(CalendarSearchScope(preferences).reminders)

        preferences.eventListMode = .overview
        XCTAssertEqual(CalendarSearchScope(preferences).calendars, ["work"])
        XCTAssertEqual(CalendarSearchScope(preferences).reminders, ["office"])
        preferences.showUpcomingSection = false
        XCTAssertEqual(CalendarSearchScope(preferences).calendars, ["personal"])
        preferences.showEvents = false
        XCTAssertNil(CalendarSearchScope(preferences).calendars)
        XCTAssertEqual(CalendarSearchScope(preferences).reminders, ["chores"])
        preferences.showRemindersBoard = false
        XCTAssertNil(CalendarSearchScope(preferences).reminders)
    }

    func testIntervalIncludesFinalDayAcrossDaylightSavingAndRejectsUnboundedRanges() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 16)))
        let end = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: start))
        let range = try XCTUnwrap(CalendarSearchScope.interval(from: start, through: end, calendar: calendar))
        XCTAssertEqual(range.start, calendar.startOfDay(for: start))
        XCTAssertEqual(range.duration, 47 * 3600)
        XCTAssertNil(CalendarSearchScope.interval(from: end, through: start, calendar: calendar))
        let tooFar = try XCTUnwrap(calendar.date(byAdding: .day, value: 366, to: start))
        XCTAssertNil(CalendarSearchScope.interval(from: start, through: tooFar, calendar: calendar))
    }

    func testSearchMatchesEventAndReminderTitlesWithoutChangingOrder() {
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        event.title = "Design review"
        let reminder = EKReminder(eventStore: store)
        reminder.title = "完成 Review 记录"
        let items: [CalendarItem] = [.event(event), .reminder(reminder)]
        XCTAssertEqual(CalendarSearchScope.filter(items, by: " REVIEW ").map(\.title), items.map(\.title))
        XCTAssertTrue(CalendarSearchScope.filter(items, by: "missing").isEmpty)
        XCTAssertEqual(CalendarSearchScope.filter(items, by: "记录").map(\.title), ["完成 Review 记录"])
        XCTAssertEqual(CalendarSearchScope.filter(items, by: " \n").count, items.count)
    }

    func testDayStartingAtOneDoesNotIncludeFirstHourOfFollowingDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Santiago"))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 6)))
        let next = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 7)))
        let range = try XCTUnwrap(CalendarSearchScope.interval(from: start, through: start, calendar: calendar))
        XCTAssertEqual(range, DateInterval(start: start, end: next))
    }
}
