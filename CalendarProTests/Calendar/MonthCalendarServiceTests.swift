import XCTest
@testable import CalendarPro

final class MonthCalendarServiceTests: XCTestCase {
    func testMonthGridReturnsFortyTwoCells() {
        let service = MonthCalendarService(calendar: .gregorianMondayFirst)
        let cells = service.makeMonthGrid(for: makeDate(year: 2026, month: 3, day: 1))

        XCTAssertEqual(cells.count, 42)
    }

    func testVisibleDaysTrimsOnlyCompleteTrailingWeeks() {
        let service = MonthCalendarService(calendar: .gregorianMondayFirst)
        for (year, month, count) in [(2027, 2, 28), (2027, 3, 35), (2027, 5, 42), (2028, 2, 35)] {
            let grid = service.makeMonthGrid(for: makeDate(year: year, month: month, day: 1))
            let visible = MonthCalendarService.visibleDays(grid, fixedSixWeeks: false)
            XCTAssertEqual(visible.count, count)
            XCTAssertEqual(visible.filter(\.isInDisplayedMonth), grid.filter(\.isInDisplayedMonth))
            XCTAssertEqual(MonthCalendarService.visibleDays(grid, fixedSixWeeks: true), grid)
        }
    }

    func testFirstWeekdayAffectsVisibleWeeks() {
        var calendar = Calendar.gregorianMondayFirst
        calendar.firstWeekday = 1
        let grid = MonthCalendarService(calendar: calendar).makeMonthGrid(for: makeDate(year: 2027, month: 2, day: 1))
        let visible = MonthCalendarService.visibleDays(grid, fixedSixWeeks: false)
        XCTAssertEqual(visible.first?.solarText, "31")
        XCTAssertEqual(visible.count, 35)
    }

    func testMonthGridIncludesLeadingAndTrailingSpilloverDays() {
        let service = MonthCalendarService(calendar: .gregorianMondayFirst)
        let cells = service.makeMonthGrid(for: makeDate(year: 2026, month: 3, day: 1))

        XCTAssertEqual(cells.first?.solarText, "23")
        XCTAssertEqual(cells.first?.isInDisplayedMonth, false)
        XCTAssertEqual(cells.last?.solarText, "5")
        XCTAssertEqual(cells.last?.isInDisplayedMonth, false)
    }

    func testMonthGridMarksTodayCell() {
        let today = makeDate(year: 2026, month: 3, day: 15)
        let service = MonthCalendarService(calendar: .gregorianMondayFirst, now: { today })
        let cells = service.makeMonthGrid(for: today)

        XCTAssertEqual(cells.filter(\.isToday).count, 1)
        XCTAssertTrue(cells.contains { $0.solarText == "15" && $0.isToday })
    }

    func testSelectionTintsOnlyOrdinaryDaysAndPreservesWorkStatusBackgrounds() {
        XCTAssertEqual(CalendarDayHighlight.selectionStyle(isSelected: false, hasWorkStatus: false), .none)
        XCTAssertEqual(CalendarDayHighlight.selectionStyle(isSelected: false, hasWorkStatus: true), .none)
        XCTAssertEqual(CalendarDayHighlight.selectionStyle(isSelected: true, hasWorkStatus: false), .tinted)
        XCTAssertEqual(CalendarDayHighlight.selectionStyle(isSelected: true, hasWorkStatus: true), .outline)
    }

    func testSelectingTodayInAdjacentMonthKeepsContinuousDayOffHighlight() throws {
        let april = makeDate(year: 2026, month: 4, day: 1)
        let today = makeDate(year: 2026, month: 5, day: 2)
        let factory = CalendarDayFactory(calendar: .gregorianMondayFirst, now: { today })
        let days = factory.makeVisibleMonth(for: april, preferences: .previewShort, selectedDate: today).days
        let index = try XCTUnwrap(days.firstIndex { $0.date == today })
        let day = days[index]
        let highlight = try XCTUnwrap(CalendarDayHighlight(days: days, index: index))

        XCTAssertFalse(day.isInDisplayedMonth)
        XCTAssertTrue(day.isToday && day.isSelected)
        XCTAssertEqual(highlight.status, .dayOff)
        XCTAssertTrue(highlight.joinsPrevious && highlight.joinsNext)
    }

    func testDayOffHighlightJoinsOnlyWithinTheWeekAndKeepsAdjacentMonth() throws {
        let april = makeDate(year: 2026, month: 4, day: 1)
        let month = CalendarDayFactory.makePreview().makeVisibleMonth(for: april, preferences: .previewShort)
        let days = month.days
        func highlight(_ month: Int, _ day: Int) throws -> CalendarDayHighlight {
            let date = makeDate(year: 2026, month: month, day: day)
            let index = try XCTUnwrap(days.firstIndex { $0.date == date })
            return try XCTUnwrap(CalendarDayHighlight(days: days, index: index))
        }

        let saturday = try highlight(4, 4)
        XCTAssertFalse(saturday.joinsPrevious)
        XCTAssertTrue(saturday.joinsNext)
        let sunday = try highlight(4, 5)
        XCTAssertTrue(sunday.joinsPrevious)
        XCTAssertFalse(sunday.joinsNext)
        let monday = try highlight(4, 6)
        XCTAssertFalse(monday.joinsPrevious)
        XCTAssertFalse(monday.joinsNext)
        let maySecond = try highlight(5, 2)
        XCTAssertTrue(maySecond.joinsPrevious && maySecond.joinsNext)
        XCTAssertFalse(try highlight(5, 3).joinsNext)
        for number in [11, 12, 20] { // Ordinary weekend and Grain Rain.
            let date = makeDate(year: 2026, month: 4, day: number)
            let index = try XCTUnwrap(days.firstIndex { $0.date == date })
            XCTAssertNil(CalendarDayHighlight(days: days, index: index))
        }
    }

    func testSelectedWorkdayStaysSeparateFromNextDaysHolidayWithSundayStart() throws {
        var calendar = Calendar.gregorianMondayFirst
        calendar.firstWeekday = 1
        let date = makeDate(year: 2026, month: 2, day: 14)
        let month = CalendarDayFactory(calendar: calendar).makeVisibleMonth(
            for: date, preferences: .previewShort, selectedDate: date
        )
        let index = try XCTUnwrap(month.days.firstIndex(where: \.isSelected))
        let workday = try XCTUnwrap(CalendarDayHighlight(days: month.days, index: index))
        XCTAssertEqual(workday.status, .adjustedWorkday)
        XCTAssertFalse(workday.joinsPrevious || workday.joinsNext)
        let sunday = try XCTUnwrap(CalendarDayHighlight(days: month.days, index: index + 1))
        XCTAssertEqual(sunday.status, .dayOff)
        XCTAssertFalse(sunday.joinsPrevious)
        XCTAssertTrue(sunday.joinsNext)
    }

    func testMarkerColumnsUseVisibleTypesAcrossTheWholeGrid() {
        let first = makeDate(year: 2026, month: 4, day: 1)
        let second = makeDate(year: 2026, month: 4, day: 2)
        var activities: [Date: CalendarDayActivity] = [first: .zero]
        let both = CalendarDayMarkerVisibility.all
        XCTAssertEqual(both.columns(for: activities), .none)
        activities[first] = CalendarDayActivity(eventCount: 2, reminderCount: 0)
        XCTAssertEqual(both.columns(for: activities), .events)
        activities[second] = CalendarDayActivity(eventCount: 0, reminderCount: 1)
        XCTAssertEqual(both.columns(for: activities), .all)
        XCTAssertEqual(CalendarDayMarkerVisibility.reminders.columns(for: activities), .reminders)
        XCTAssertEqual(CalendarDayMarkerVisibility.events.columns(for: activities), .events)
        XCTAssertEqual(CalendarDayMarkerVisibility.none.columns(for: activities), .none)
    }

    func testCalendarDayActivityCombinesCountsAndClampsNegatives() {
        let activity = CalendarDayActivity(eventCount: 3, reminderCount: 2)
        let clamped = CalendarDayActivity(eventCount: -1, reminderCount: -2)

        XCTAssertEqual(activity.totalCount, 5)
        XCTAssertFalse(activity.isEmpty)
        XCTAssertEqual(clamped, .zero)
        XCTAssertTrue(clamped.isEmpty)
    }

    func testCalendarDayMarkerScaleUsesFiveLengthBands() {
        XCTAssertEqual(CalendarDayMarkerScale.width(for: 0), 0)
        XCTAssertEqual(CalendarDayMarkerScale.width(for: 1), 4)
        XCTAssertEqual(CalendarDayMarkerScale.width(for: 3), 7)
        XCTAssertEqual(CalendarDayMarkerScale.width(for: 6), 10)
        XCTAssertEqual(CalendarDayMarkerScale.width(for: 9), 13)
        XCTAssertEqual(CalendarDayMarkerScale.width(for: 10), 16)
        XCTAssertEqual(CalendarDayMarkerScale.width(for: 100), 16)
        XCTAssertEqual(CalendarDayMarkerScale.width(for: -1), 0)
    }

    func testMarkerVisibilityTogglesEachKindIndependently() {
        typealias Visibility = CalendarDayMarkerVisibility
        let cases: [(start: Visibility, afterEvents: Visibility, afterReminders: Visibility)] = [
            (.all, .reminders, .events),
            (.events, .none, .all),
            (.reminders, .all, .none),
            (.none, .events, .reminders)
        ]
        for item in cases {
            var visibility = item.start
            visibility.toggle(.events)
            XCTAssertEqual(visibility, item.afterEvents)

            visibility = item.start
            visibility.toggle(.reminders)
            XCTAssertEqual(visibility, item.afterReminders)
        }
    }

    func testMarkerVisibilityRequiresBothAvailableSourceAndEnabledFilter() {
        let cases: [CalendarDayMarkerVisibility] = [.all, .events, .reminders, .none]
        for available in cases {
            XCTAssertEqual(available.filtered(by: .all), available)
            XCTAssertEqual(available.filtered(by: .none), .none)
            XCTAssertEqual(available.filtered(by: .events), available.showsEvents ? .events : .none)
            XCTAssertEqual(available.filtered(by: .reminders), available.showsReminders ? .reminders : .none)
        }
    }

    private func makeDate(year: Int, month: Int, day: Int) -> Date {
        DateComponents(
            calendar: Calendar.gregorianMondayFirst,
            timeZone: TimeZone(secondsFromGMT: 0),
            year: year,
            month: month,
            day: day
        ).date!
    }
}
