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
        XCTAssertEqual(CalendarSearchScope(preferences).sourceTitle, EventListMode.overview.title)
        XCTAssertEqual(CalendarSearchScope(preferences).calendars, ["work"])
        XCTAssertEqual(CalendarSearchScope(preferences).reminders, ["office"])
        preferences.showUpcomingSection = false
        XCTAssertEqual(CalendarSearchScope(preferences).sourceTitle, EventListMode.day.title)
        XCTAssertEqual(CalendarSearchScope(preferences).calendars, ["personal"])
        preferences.showEvents = false
        XCTAssertEqual(CalendarSearchScope(preferences).sourceTitle, L("提醒清单"))
        XCTAssertNil(CalendarSearchScope(preferences).calendars)
        XCTAssertEqual(CalendarSearchScope(preferences).reminders, ["chores"])
        preferences.showRemindersBoard = false
        XCTAssertNil(CalendarSearchScope(preferences).sourceTitle)
        XCTAssertNil(CalendarSearchScope(preferences).reminders)
    }

    func testSearchCentersOnSelectedDayAndCanExpandCustomRangesAcrossDST() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let selected = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 3, day: 14, hour: 23)))
        let defaults = CalendarSearchScope.defaultRange(around: selected, calendar: calendar)
        XCTAssertEqual(defaults.from, calendar.date(from: DateComponents(year: 2027, month: 2, day: 12)))
        XCTAssertEqual(defaults.through, calendar.date(from: DateComponents(year: 2027, month: 4, day: 13)))

        for length in [1, 61, 364, 365] {
            let through = try XCTUnwrap(calendar.date(byAdding: .day, value: length - 1, to: selected))
            let custom = try XCTUnwrap(CalendarSearchScope.interval(from: selected, through: through, calendar: calendar))
            let days = try XCTUnwrap(CalendarSearchScope.expandedRange(for: custom, calendar: calendar))
            let expanded = try XCTUnwrap(CalendarSearchScope.interval(from: days.from, through: days.through, calendar: calendar))
            XCTAssertLessThanOrEqual(expanded.start, custom.start)
            XCTAssertGreaterThanOrEqual(expanded.end, custom.end)
            XCTAssertEqual(calendar.dateComponents([.day], from: expanded.start, to: expanded.end).day, 366)
            XCTAssertNil(CalendarSearchScope.expandedRange(for: expanded, calendar: calendar))
        }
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
