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
