import XCTest
@testable import CalendarPro

final class CalendarDayFactoryTests: XCTestCase {
    func testSecondaryRegionHolidayDoesNotOverrideWorkRegion() throws {
        var preferences = MenuBarPreferences.default
        preferences.activeRegionIDs = ["mainland-cn", "hong-kong"]
        let factory = CalendarDayFactory.makePreview()
        let date = makeDate(year: 2027, month: 9, day: 16)
        let mainland = try factory.makeDay(for: date, preferences: preferences)
        XCTAssertFalse(mainland.badges.contains { $0.kind == .publicHoliday })
        XCTAssertTrue(mainland.supplementalBadges.contains { $0.kind == .publicHoliday && $0.text.contains(" · ") })

        preferences.activeRegionIDs.reverse()
        let grid = try factory.makeMonthGrid(for: date, preferences: preferences)
        let hongKong = try XCTUnwrap(grid.first { $0.solarText == "16" && $0.isInDisplayedMonth })
        XCTAssertTrue(hongKong.badges.contains { $0.kind == .publicHoliday })
        XCTAssertFalse(hongKong.supplementalBadges.contains { $0.kind == .publicHoliday })
        let festival = try XCTUnwrap(grid.first { $0.solarText == "15" && $0.isInDisplayedMonth })
        XCTAssertFalse(festival.badges.contains { $0.kind == .statutoryHoliday })
        XCTAssertTrue(festival.supplementalBadges.contains { $0.kind == .statutoryHoliday })
    }

    func testDayFactoryAddsHolidayBadgeAndLunarText() throws {
        let factory = CalendarDayFactory.makePreview()
        let day = try factory.makeDay(
            for: makeDate(year: 2026, month: 2, day: 17),
            displayedMonth: makeDate(year: 2026, month: 2, day: 1)
        )

        XCTAssertEqual(day.lunarText, "春节")
        XCTAssertFalse(day.badges.isEmpty)
        XCTAssertTrue(day.badges.contains { $0.kind == .statutoryHoliday })
    }

    func testMonthGridDecoratesPublished2027StatutoryScheduleAndAdjustmentWorkday() throws {
        var preferences = MenuBarPreferences.default
        preferences.activeRegionIDs = ["mainland-cn"]
        let factory = CalendarDayFactory.makePreview()
        let februaryDays = try factory.makeMonthGrid(
            for: makeDate(year: 2027, month: 2, day: 1),
            preferences: preferences
        )

        let springFestival = try XCTUnwrap(
            februaryDays.first {
                $0.solarText == "5" && $0.isInDisplayedMonth
            }
        )
        let adjustmentWorkday = try XCTUnwrap(
            februaryDays.first {
                $0.solarText == "14" && $0.isInDisplayedMonth
            }
        )

        XCTAssertTrue(springFestival.badges.contains { $0.kind == .statutoryHoliday && $0.text == "春节" })
        XCTAssertTrue(adjustmentWorkday.badges.contains { $0.kind == .workingAdjustmentDay })
    }

    func testMonthGridDecoratesHongKongPublicHolidayWhenRegionEnabled() throws {
        var preferences = MenuBarPreferences.default
        preferences.activeRegionIDs = ["hong-kong"]
        let factory = CalendarDayFactory.makePreview()
        let days = try factory.makeMonthGrid(for: makeDate(year: 2026, month: 10, day: 1), preferences: preferences)

        let nationalDay = try XCTUnwrap(days.first { $0.solarText == "1" && $0.isInDisplayedMonth })
        XCTAssertTrue(nationalDay.badges.contains { $0.kind == .publicHoliday })
        XCTAssertEqual(nationalDay.subtitleText, "National Day")
    }

    func testMonthGridShowsTraditionalFestivalNameOnlyOnActualFestivalDateAcrossHolidayBreak() throws {
        var preferences = MenuBarPreferences.default
        preferences.activeRegionIDs = ["mainland-cn"]
        let factory = CalendarDayFactory.makePreview()
        let days = try factory.makeMonthGrid(for: makeDate(year: 2026, month: 6, day: 1), preferences: preferences)

        let festivalDay = try XCTUnwrap(days.first { $0.solarText == "19" && $0.isInDisplayedMonth })
        let holidayBridgeDay = try XCTUnwrap(days.first { $0.solarText == "20" && $0.isInDisplayedMonth })
        let holidaySunday = try XCTUnwrap(days.first { $0.solarText == "21" && $0.isInDisplayedMonth })

        XCTAssertEqual(festivalDay.subtitleText, "端午节")
        XCTAssertEqual(holidayBridgeDay.subtitleText, holidayBridgeDay.lunarText)
        XCTAssertEqual(holidaySunday.subtitleText, holidaySunday.lunarText)
        XCTAssertTrue(holidayBridgeDay.badges.contains { $0.kind == .statutoryHoliday && $0.text == "端午节" })
        XCTAssertTrue(holidaySunday.badges.contains { $0.kind == .statutoryHoliday && $0.text == "端午节" })
    }

    func testMonthGridShowsFixedGregorianHolidayNameOnlyOnActualHolidayDateAcrossHolidayBreak() throws {
        var preferences = MenuBarPreferences.default
        preferences.activeRegionIDs = ["mainland-cn"]
        let factory = CalendarDayFactory.makePreview()
        let days = try factory.makeMonthGrid(for: makeDate(year: 2026, month: 1, day: 1), preferences: preferences)

        let newYearsDay = try XCTUnwrap(days.first { $0.solarText == "1" && $0.isInDisplayedMonth })
        let holidayBridgeDay = try XCTUnwrap(days.first { $0.solarText == "2" && $0.isInDisplayedMonth })

        XCTAssertEqual(newYearsDay.subtitleText, "元旦")
        XCTAssertEqual(holidayBridgeDay.subtitleText, holidayBridgeDay.lunarText)
        XCTAssertTrue(holidayBridgeDay.badges.contains { $0.kind == .statutoryHoliday && $0.text == "元旦" })
    }

    func testMonthGridDecoratesMainlandGregorianObservanceFestival() throws {
        var preferences = MenuBarPreferences.default
        preferences.activeRegionIDs = ["mainland-cn"]
        let factory = CalendarDayFactory.makePreview()
        let days = try factory.makeMonthGrid(for: makeDate(year: 2026, month: 5, day: 1), preferences: preferences)

        let mothersDay = try XCTUnwrap(days.first { $0.solarText == "10" && $0.isInDisplayedMonth })

        XCTAssertTrue(mothersDay.badges.contains { $0.kind == .festival && $0.text == "母亲节" })
    }

    func testMonthGridKeepsSupplementalFestivalWhenSolarTermIsPrimarySubtitle() throws {
        var preferences = MenuBarPreferences.default
        preferences.activeRegionIDs = ["mainland-cn"]
        let factory = CalendarDayFactory.makePreview()
        let days = try factory.makeMonthGrid(for: makeDate(year: 2026, month: 6, day: 1), preferences: preferences)

        let fathersDay = try XCTUnwrap(days.first { $0.solarText == "21" && $0.isInDisplayedMonth })

        XCTAssertEqual(fathersDay.subtitleText, "夏至")
        XCTAssertTrue(fathersDay.badges.contains { $0.kind == .festival && $0.text == "父亲节" })
        XCTAssertEqual(fathersDay.supplementalBadges.map(\.text), ["父亲节"])
        XCTAssertEqual(CalendarDayDisplayMetadata.supplementalIndicatorText(for: fathersDay), "+1")
        XCTAssertEqual(
            CalendarDayDisplayMetadata.selectedDayMetadataTexts(for: fathersDay, offText: "休", workText: "班"),
            ["夏至", "父亲节", "休"]
        )
    }

    func testSelectedDayMetadataChipsClassifyDateInfoForPresentation() throws {
        var preferences = MenuBarPreferences.default
        preferences.activeRegionIDs = ["mainland-cn"]
        let factory = CalendarDayFactory.makePreview()
        let days = try factory.makeMonthGrid(for: makeDate(year: 2026, month: 6, day: 1), preferences: preferences)

        let fathersDay = try XCTUnwrap(days.first { $0.solarText == "21" && $0.isInDisplayedMonth })
        let chips = CalendarDayDisplayMetadata.selectedDayMetadataChips(
            for: fathersDay,
            offText: "休",
            workText: "班"
        )

        XCTAssertEqual(chips.map(\.text), ["夏至", "父亲节", "休"])
        XCTAssertEqual(chips.map(\.style), [.primary, .supplemental, .dayOff])
    }

    func testSelectedDayMetadataUsesWorkdayStyleForAdjustmentWorkday() throws {
        var preferences = MenuBarPreferences.default
        preferences.activeRegionIDs = ["mainland-cn"]
        let factory = CalendarDayFactory.makePreview()
        let day = try factory.makeDay(
            for: makeDate(year: 2026, month: 10, day: 10),
            displayedMonth: makeDate(year: 2026, month: 10, day: 1),
            preferences: preferences
        )
        let chips = CalendarDayDisplayMetadata.selectedDayMetadataChips(
            for: day,
            offText: "休",
            workText: "班"
        )

        XCTAssertEqual(chips.map(\.text), ["班"])
        XCTAssertEqual(chips.map(\.style), [.workday])
    }

    func testSelectedDaySummaryTitleUsesCompactDateAnchor() {
        let title = CalendarDayDisplayMetadata.selectedDaySummaryTitle(
            for: makeDate(year: 2026, month: 6, day: 21),
            calendar: .gregorianMondayFirst,
            locale: Locale(identifier: "zh-Hans")
        )

        XCTAssertEqual(title, "6月21日 周日")
    }

    func testSelectedDaySummaryTitleCanIncludeYear() {
        let title = CalendarDayDisplayMetadata.selectedDaySummaryTitle(
            for: makeDate(year: 2026, month: 6, day: 21),
            calendar: .gregorianMondayFirst,
            locale: Locale(identifier: "zh-Hans"),
            includesYear: true
        )

        XCTAssertTrue(title.contains("2026"))
        XCTAssertTrue(title.contains("周日"))
    }

    func testSelectedDaySummaryTitleUsesCalendarTimeZone() {
        let date = ISO8601DateFormatter().date(from: "2026-02-16T16:30:00Z")!
        var shanghaiCalendar = Calendar(identifier: .gregorian)
        shanghaiCalendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let shanghaiTitle = CalendarDayDisplayMetadata.selectedDaySummaryTitle(
            for: date,
            calendar: shanghaiCalendar,
            locale: Locale(identifier: "zh-Hans")
        )
        let utcTitle = CalendarDayDisplayMetadata.selectedDaySummaryTitle(
            for: date,
            calendar: utcCalendar,
            locale: Locale(identifier: "zh-Hans")
        )

        XCTAssertNotEqual(shanghaiTitle, utcTitle)
        XCTAssertTrue(shanghaiTitle.contains("2月17日"))
        XCTAssertTrue(utcTitle.contains("2月16日"))
    }

    func testSelectedDayMetadataChipsHideRegularLunarSubtitle() throws {
        let factory = CalendarDayFactory.makePreview()
        let day = try factory.makeDay(
            for: makeDate(year: 2026, month: 2, day: 24),
            displayedMonth: makeDate(year: 2026, month: 2, day: 1)
        )

        XCTAssertTrue(
            CalendarDayDisplayMetadata.selectedDayMetadataChips(
                for: day,
                offText: "休",
                workText: "班"
            ).isEmpty
        )
    }

    func testMonthGridFiltersMainlandGregorianObservanceFestivalWhenSetDisabled() throws {
        var preferences = MenuBarPreferences.default
        preferences.activeRegionIDs = ["mainland-cn"]
        preferences.enabledHolidayIDs = [
            "statutory-holidays",
            "adjustment-workdays"
        ]
        let factory = CalendarDayFactory.makePreview()
        let days = try factory.makeMonthGrid(for: makeDate(year: 2026, month: 5, day: 1), preferences: preferences)

        let mothersDay = try XCTUnwrap(days.first { $0.solarText == "10" && $0.isInDisplayedMonth })

        XCTAssertFalse(mothersDay.badges.contains { $0.text == "母亲节" })
    }

    func testDayFactoryShowsSolarTermTextOnSolarTermDay() throws {
        let factory = CalendarDayFactory.makePreview()
        let day = try factory.makeDay(
            for: makeDate(year: 2026, month: 2, day: 4),
            displayedMonth: makeDate(year: 2026, month: 2, day: 1)
        )

        XCTAssertEqual(day.lunarText, "立春")
        XCTAssertEqual(day.lunarTextSemantic, .solarTerm)
    }

    func testDayFactoryMarksQixiAsFestivalSemantic() throws {
        let factory = CalendarDayFactory.makePreview()
        let day = try factory.makeDay(
            for: makeDate(year: 2026, month: 8, day: 19),
            displayedMonth: makeDate(year: 2026, month: 8, day: 1)
        )

        XCTAssertEqual(day.lunarText, "七夕")
        XCTAssertEqual(day.subtitleText, "七夕")
        XCTAssertEqual(day.lunarTextSemantic, .festival)
    }

    func testDayFactoryMarksRegularLunarTextAsNonSolarTerm() throws {
        let factory = CalendarDayFactory.makePreview()
        let day = try factory.makeDay(
            for: makeDate(year: 2026, month: 2, day: 20),
            displayedMonth: makeDate(year: 2026, month: 2, day: 1)
        )

        XCTAssertEqual(day.lunarText, "初四")
        XCTAssertEqual(day.lunarTextSemantic, .regular)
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
