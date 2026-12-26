import XCTest
@testable import CalendarPro

@MainActor
final class CalendarPopoverViewModelTests: XCTestCase {
    func testNextMonthAdvancesAcrossYearBoundary() {
        let viewModel = CalendarPopoverViewModel(displayedMonth: makeDate(year: 2026, month: 12, day: 1))

        viewModel.showNextMonth(using: .gregorianMondayFirst)

        XCTAssertEqual(
            Calendar.gregorianMondayFirst.dateComponents([.year, .month], from: viewModel.displayedMonth),
            DateComponents(year: 2027, month: 1)
        )
    }

    func testPreviousMonthRetreatsAcrossYearBoundary() {
        let viewModel = CalendarPopoverViewModel(displayedMonth: makeDate(year: 2026, month: 1, day: 1))

        viewModel.showPreviousMonth(using: .gregorianMondayFirst)

        XCTAssertEqual(
            Calendar.gregorianMondayFirst.dateComponents([.year, .month], from: viewModel.displayedMonth),
            DateComponents(year: 2025, month: 12)
        )
    }

    func testWeekdaySymbolsRespectCalendarFirstWeekday() {
        var sundayFirst = Calendar(identifier: .gregorian)
        sundayFirst.locale = Locale(identifier: "en_US_POSIX")
        sundayFirst.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        sundayFirst.firstWeekday = 1

        let viewModel = CalendarPopoverViewModel(displayedMonth: makeDate(year: 2026, month: 3, day: 1))
        let symbols = viewModel.weekdaySymbols(using: sundayFirst)

        XCTAssertEqual(symbols.first, "日")
    }

    func testInitialSelectedDateIsNil() {
        let viewModel = CalendarPopoverViewModel()
        XCTAssertNil(viewModel.selectedDate)
    }

    func testSelectDate() {
        let viewModel = CalendarPopoverViewModel()
        let date = makeDate(year: 2026, month: 3, day: 29)
        viewModel.selectDate(date)
        XCTAssertEqual(viewModel.selectedDate, date)
    }

    func testSelectDateClearsSelectedEvent() {
        let viewModel = CalendarPopoverViewModel()

        viewModel.selectEvent(identifier: "event-1")
        viewModel.selectDate(makeDate(year: 2026, month: 3, day: 29))

        XCTAssertNil(viewModel.selectedEventIdentifier)
    }

    func testClearSelectedDate() {
        let viewModel = CalendarPopoverViewModel()
        viewModel.selectDate(makeDate(year: 2026, month: 3, day: 29))
        viewModel.clearSelectedDate()
        XCTAssertNil(viewModel.selectedDate)
    }

    func testSelectEventStoresIdentifier() {
        let viewModel = CalendarPopoverViewModel()

        viewModel.selectEvent(identifier: "event-1")

        XCTAssertEqual(viewModel.selectedEventIdentifier, "event-1")
    }

    func testToggleEventSelectionSelectsIdentifier() {
        let viewModel = CalendarPopoverViewModel()

        let shouldPresent = viewModel.toggleEventSelection(identifier: "event-1")

        XCTAssertTrue(shouldPresent)
        XCTAssertEqual(viewModel.selectedEventIdentifier, "event-1")
    }

    func testToggleEventSelectionClearsIdentifierWhenTappingSameEvent() {
        let viewModel = CalendarPopoverViewModel()
        _ = viewModel.toggleEventSelection(identifier: "event-1")

        let shouldPresent = viewModel.toggleEventSelection(identifier: "event-1")

        XCTAssertFalse(shouldPresent)
        XCTAssertNil(viewModel.selectedEventIdentifier)
    }

    func testClearSelectedEvent() {
        let viewModel = CalendarPopoverViewModel()

        viewModel.selectEvent(identifier: "event-1")
        viewModel.clearSelectedEvent()

        XCTAssertNil(viewModel.selectedEventIdentifier)
    }

    func testInitialSelectionModeIsCalendar() {
        let viewModel = CalendarPopoverViewModel()
        XCTAssertEqual(viewModel.selectionMode, .calendar)
    }

    func testEnterYearSelection() {
        let viewModel = CalendarPopoverViewModel()

        viewModel.enterYearSelection()

        XCTAssertEqual(viewModel.selectionMode, .year)
    }

    func testEnterMonthSelection() {
        let viewModel = CalendarPopoverViewModel()

        viewModel.enterMonthSelection()

        XCTAssertEqual(viewModel.selectionMode, .month)
    }

    func testDismissPickerReturnsToCalendarMode() {
        let viewModel = CalendarPopoverViewModel()
        viewModel.enterYearSelection()

        viewModel.dismissPicker()

        XCTAssertEqual(viewModel.selectionMode, .calendar)
    }

    func testSelectYearChangesDisplayedMonth() {
        let viewModel = CalendarPopoverViewModel(displayedMonth: makeDate(year: 2025, month: 3, day: 15))

        viewModel.selectYear(2030, calendar: .gregorianMondayFirst)

        XCTAssertEqual(viewModel.displayedYear, 2030)
        XCTAssertEqual(viewModel.displayedMonthNumber, 3)
        XCTAssertEqual(viewModel.selectionMode, .month)
    }

    func testSelectMonthChangesDisplayedMonth() {
        let viewModel = CalendarPopoverViewModel(displayedMonth: makeDate(year: 2026, month: 3, day: 1))

        viewModel.selectMonth(12, calendar: .gregorianMondayFirst)

        XCTAssertEqual(viewModel.displayedYear, 2026)
        XCTAssertEqual(viewModel.displayedMonthNumber, 12)
        XCTAssertEqual(viewModel.selectionMode, .calendar)
    }

    func testShowMonthContainingDateMovesDisplayedMonthAndReturnsToCalendarMode() {
        let viewModel = CalendarPopoverViewModel(displayedMonth: makeDate(year: 2026, month: 1, day: 1))
        viewModel.enterYearSelection()

        viewModel.showMonth(containing: makeDate(year: 2026, month: 10, day: 7), calendar: .gregorianMondayFirst)

        XCTAssertEqual(viewModel.displayedYear, 2026)
        XCTAssertEqual(viewModel.displayedMonthNumber, 10)
        XCTAssertEqual(viewModel.selectionMode, .calendar)
    }

    func testDisplayedYearReturnsCurrentYear() {
        let viewModel = CalendarPopoverViewModel(displayedMonth: makeDate(year: 2026, month: 5, day: 10))

        XCTAssertEqual(viewModel.displayedYear, 2026)
    }

    func testDisplayedMonthNumberReturnsCurrentMonth() {
        let viewModel = CalendarPopoverViewModel(displayedMonth: makeDate(year: 2026, month: 5, day: 10))

        XCTAssertEqual(viewModel.displayedMonthNumber, 5)
    }

    func testCurrentYearReturnsTodaysYear() {
        let viewModel = CalendarPopoverViewModel()
        let expectedYear = Calendar.current.component(.year, from: Date())

        XCTAssertEqual(viewModel.currentYear, expectedYear)
    }

    func testCurrentMonthNumberReturnsTodaysMonth() {
        let viewModel = CalendarPopoverViewModel()
        let expectedMonth = Calendar.current.component(.month, from: Date())

        XCTAssertEqual(viewModel.currentMonthNumber, expectedMonth)
    }

    func testCurrentYearAndMonthUseInjectedClock() {
        let currentDate = MutableBox(makeDate(year: 2030, month: 6, day: 15))
        let viewModel = CalendarPopoverViewModel(now: { currentDate.value })

        XCTAssertEqual(viewModel.currentYear, 2030)
        XCTAssertEqual(viewModel.currentMonthNumber, 6)
    }

    func testEventCountFormatterReturnsLoadingTextWhileFetching() {
        XCTAssertEqual(
            CalendarPopoverEventCountFormatter.text(isLoadingEvents: true, itemCount: 10),
            "加载中"
        )
    }

    func testEventCountFormatterReturnsZeroItemsTextForEmptyState() {
        XCTAssertEqual(
            CalendarPopoverEventCountFormatter.text(isLoadingEvents: false, itemCount: 0),
            "0 项"
        )
    }

    func testEventCountFormatterReturnsCombinedItemCount() {
        XCTAssertEqual(
            CalendarPopoverEventCountFormatter.text(isLoadingEvents: false, itemCount: 7),
            "7 项"
        )
    }

    func testEventCountFormatterReturnsActiveItemText() {
        XCTAssertEqual(
            CalendarPopoverEventCountFormatter.text(
                isLoadingEvents: false,
                itemCount: 10,
                activeTimedItemIndex: 3,
                timedItemCount: 7
            ),
            "定时安排第 3 项，共 7 项"
        )
    }

    func testEventCountFormatterReturnsItemCountWhenNoActiveIndex() {
        XCTAssertEqual(
            CalendarPopoverEventCountFormatter.text(
                isLoadingEvents: false,
                itemCount: 5,
                activeTimedItemIndex: nil,
                timedItemCount: 0
            ),
            "5 项"
        )
    }

    func testPopoverDidCloseRecordsTime() {
        let viewModel = CalendarPopoverViewModel()
        XCTAssertNil(viewModel.lastClosedTime)
        viewModel.popoverDidClose()
        XCTAssertNotNil(viewModel.lastClosedTime)
    }

    func testReminderListIsIndependentOfCalendarNavigationAndClosesWithPopover() {
        let date = makeDate(year: 2026, month: 12, day: 24)
        let viewModel = CalendarPopoverViewModel(displayedMonth: date)
        viewModel.selectDate(date)
        viewModel.presentReminderList()
        XCTAssertEqual(viewModel.page, .calendar)
        XCTAssertTrue(viewModel.isReminderListPresented)
        viewModel.reminderListData = RemindersBoardData(
            reminders: [], snapshot: BoardSnapshot(groups: [], incompleteCount: 0)
        )
        viewModel.selectEvent(identifier: "reminder")
        viewModel.presentReminderList()
        XCTAssertEqual(viewModel.selectedEventIdentifier, "reminder")
        XCTAssertNotNil(viewModel.reminderListData)
        viewModel.dismissReminderList()
        XCTAssertFalse(viewModel.isReminderListPresented)
        XCTAssertNil(viewModel.reminderListData)
        XCTAssertNil(viewModel.selectedEventIdentifier)
        XCTAssertEqual(viewModel.selectedDate, date)

        viewModel.presentReminderList()
        viewModel.popoverDidClose()
        viewModel.markPopoverPresented()
        XCTAssertFalse(viewModel.isReminderListPresented)
        XCTAssertEqual(viewModel.page, .calendar)
        XCTAssertEqual(viewModel.displayedMonth, date)
        XCTAssertEqual(viewModel.selectedDate, date)
    }

    func testMarkPopoverPresentedIncrementsPresentationGeneration() {
        let viewModel = CalendarPopoverViewModel()
        XCTAssertEqual(viewModel.popoverPresentationGeneration, 0)

        viewModel.markPopoverPresented()
        viewModel.markPopoverPresented()

        XCTAssertEqual(viewModel.popoverPresentationGeneration, 2)
    }

    func testCheckAndResetDoesNothingWhenNotClosed() {
        let viewModel = CalendarPopoverViewModel()
        for _ in 0..<2 {
            viewModel.showPreviousMonth(using: Calendar.current)
        }
        viewModel.checkAndResetIfNeeded()
        XCTAssertNotNil(viewModel.displayedMonth)
        let nowMonth = Calendar.current.component(.month, from: Date())
        let displayedMonth = Calendar.current.component(.month, from: viewModel.displayedMonth)
        XCTAssertNotEqual(nowMonth, displayedMonth)
    }

    func testCheckAndResetDoesNothingWithin30Seconds() {
        let viewModel = CalendarPopoverViewModel()
        for _ in 0..<2 {
            viewModel.showPreviousMonth(using: Calendar.current)
        }
        viewModel.popoverDidClose()
        viewModel.lastClosedTime = Date().addingTimeInterval(-29)
        viewModel.checkAndResetIfNeeded()
        let nowMonth = Calendar.current.component(.month, from: Date())
        let displayedMonth = Calendar.current.component(.month, from: viewModel.displayedMonth)
        XCTAssertNotEqual(nowMonth, displayedMonth)
    }

    func testCheckAndResetAfter30Seconds() {
        let viewModel = CalendarPopoverViewModel()
        for _ in 0..<2 {
            viewModel.showPreviousMonth(using: Calendar.current)
        }
        viewModel.enterYearSelection()
        viewModel.popoverDidClose()
        viewModel.lastClosedTime = Date().addingTimeInterval(-31)
        viewModel.checkAndResetIfNeeded()
        let nowMonth = Calendar.current.component(.month, from: Date())
        let displayedMonth = Calendar.current.component(.month, from: viewModel.displayedMonth)
        XCTAssertEqual(nowMonth, displayedMonth)
        XCTAssertEqual(viewModel.selectionMode, .calendar)
        XCTAssertNotNil(viewModel.selectedDate)
        XCTAssertTrue(Calendar.current.isDate(viewModel.selectedDate!, inSameDayAs: Date()))
        XCTAssertNil(viewModel.lastClosedTime)
    }

    func testCheckAndResetUsesInjectedClockForTodaySelection() {
        let currentDate = MutableBox(makeDate(year: 2030, month: 6, day: 15))
        let viewModel = CalendarPopoverViewModel(
            displayedMonth: makeDate(year: 2026, month: 1, day: 1),
            now: { currentDate.value }
        )

        viewModel.lastClosedTime = currentDate.value.addingTimeInterval(-31)
        viewModel.checkAndResetIfNeeded()

        XCTAssertTrue(Calendar.gregorianMondayFirst.isDate(viewModel.displayedMonth, equalTo: currentDate.value, toGranularity: .month))
        XCTAssertNotNil(viewModel.selectedDate)
        XCTAssertTrue(Calendar.gregorianMondayFirst.isDate(viewModel.selectedDate!, inSameDayAs: currentDate.value))
        XCTAssertNil(viewModel.lastClosedTime)
    }

    func testSyncCurrentDaySelectionAfterDayChangeMovesOldTodayToNewToday() {
        let currentDate = MutableBox(makeDate(year: 2030, month: 6, day: 15))
        let viewModel = CalendarPopoverViewModel(
            displayedMonth: currentDate.value,
            now: { currentDate.value }
        )
        viewModel.selectCurrentDate()

        currentDate.value = makeDate(year: 2030, month: 6, day: 16)
        viewModel.syncCurrentDaySelectionIfNeeded(calendar: .gregorianMondayFirst)

        XCTAssertNotNil(viewModel.selectedDate)
        XCTAssertTrue(Calendar.gregorianMondayFirst.isDate(viewModel.selectedDate!, inSameDayAs: currentDate.value))
        XCTAssertTrue(Calendar.gregorianMondayFirst.isDate(viewModel.displayedMonth, equalTo: currentDate.value, toGranularity: .month))
    }

    func testSyncCurrentDaySelectionAfterDayChangeKeepsUserSelectedHistoricalDate() {
        let currentDate = MutableBox(makeDate(year: 2030, month: 6, day: 15))
        let historicalDate = makeDate(year: 2030, month: 6, day: 10)
        let viewModel = CalendarPopoverViewModel(
            displayedMonth: currentDate.value,
            now: { currentDate.value }
        )
        viewModel.selectDate(historicalDate)

        currentDate.value = makeDate(year: 2030, month: 6, day: 16)
        viewModel.syncCurrentDaySelectionIfNeeded(calendar: .gregorianMondayFirst)

        XCTAssertNotNil(viewModel.selectedDate)
        XCTAssertTrue(Calendar.gregorianMondayFirst.isDate(viewModel.selectedDate!, inSameDayAs: historicalDate))
    }

    func testSyncCurrentDaySelectionAfterDayChangeSelectsTodayWhenSelectionIsEmpty() {
        let currentDate = MutableBox(makeDate(year: 2030, month: 6, day: 15))
        let viewModel = CalendarPopoverViewModel(
            displayedMonth: makeDate(year: 2030, month: 5, day: 1),
            now: { currentDate.value }
        )

        viewModel.syncCurrentDaySelectionIfNeeded(calendar: .gregorianMondayFirst)

        XCTAssertNotNil(viewModel.selectedDate)
        XCTAssertTrue(Calendar.gregorianMondayFirst.isDate(viewModel.selectedDate!, inSameDayAs: currentDate.value))
        XCTAssertTrue(Calendar.gregorianMondayFirst.isDate(viewModel.displayedMonth, equalTo: currentDate.value, toGranularity: .month))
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

private final class MutableBox<Value> {
    var value: Value

    init(_ value: Value) {
        self.value = value
    }
}
