import XCTest
@testable import CalendarPro

final class CalendarDayFactoryTests: XCTestCase {
    func testVisibleMonthSummarizesTruncatedHolidayUntilAllDatesAreVisible() {
        let factory = CalendarDayFactory.makePreview()
        let april = makeDate(year: 2026, month: 4, day: 9)
        var preferences = MenuBarPreferences.previewShort
        let month = factory.makeVisibleMonth(for: april, preferences: preferences, selectedDate: april)
        XCTAssertEqual(month.days.count, 35)
        XCTAssertEqual(month.days.last?.date, makeDate(year: 2026, month: 5, day: 3))
        XCTAssertEqual(month.days.filter(\.isSelected).map(\.date), [april])
        XCTAssertEqual(month.summaries, [
            CalendarHolidaySummary(
                name: "劳动节",
                start: makeDate(year: 2026, month: 5, day: 1),
                end: makeDate(year: 2026, month: 5, day: 5),
                dayCount: 5,
                workdays: [makeDate(year: 2026, month: 5, day: 9)]
            )
        ])

        preferences.fixedSixWeeks = true
        let full = factory.makeVisibleMonth(for: april, preferences: preferences)
        XCTAssertEqual(full.days.count, 42)
        XCTAssertTrue(full.summaries.isEmpty)
    }

    func testHolidaySummaryRespectsWorkRegionAndEnabledSets() {
        let factory = CalendarDayFactory.makePreview()
        let april = makeDate(year: 2026, month: 4, day: 9)
        var preferences = MenuBarPreferences.previewShort
        preferences.activeRegionIDs = ["hong-kong", "mainland-cn"]
        XCTAssertTrue(factory.makeVisibleMonth(for: april, preferences: preferences).summaries.isEmpty)

        preferences.activeRegionIDs.reverse()
        preferences.enabledHolidayIDs = ["statutory-holidays"]
        let holidaysOnly = factory.makeVisibleMonth(for: april, preferences: preferences)
        XCTAssertEqual(holidaysOnly.summaries.map(\.name), ["劳动节"])
        XCTAssertEqual(holidaysOnly.summaries.first?.workdays, [])

        preferences.enabledHolidayIDs = ["adjustment-workdays"]
        XCTAssertTrue(factory.makeVisibleMonth(for: april, preferences: preferences).summaries.isEmpty)
    }

    func testHolidaySummaryUsesLocalDatesAndOnlyMissingWorkdays() throws {
        var calendar = Calendar.gregorianMondayFirst
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let factory = CalendarDayFactory(calendar: calendar)
        func date(_ month: Int, _ day: Int) -> Date {
            calendar.date(from: DateComponents(year: 2025, month: month, day: day))!
        }

        // The grid starts January 27. February 8 is also a workday, already in view.
        let february = factory.makeVisibleMonth(for: date(2, 1), preferences: .previewShort)
        XCTAssertEqual(february.summaries, [
            CalendarHolidaySummary(
                name: "春节", start: date(1, 28), end: date(2, 4),
                dayCount: 8, workdays: [date(1, 26)]
            )
        ])
    }

    func testHolidaySummaryIncludesAllHiddenShiftsEvenBeyondSixWeeks() {
        var calendar = Calendar.gregorianMondayFirst
        calendar.firstWeekday = 1
        let factory = CalendarDayFactory(calendar: calendar)
        let september = makeDate(year: 2022, month: 9, day: 1)
        var preferences = MenuBarPreferences.previewShort
        let month = factory.makeVisibleMonth(for: september, preferences: preferences)
        XCTAssertEqual(month.summaries.map(\.name), ["国庆节"])
        XCTAssertEqual(month.summaries.first?.workdays, [
            makeDate(year: 2022, month: 10, day: 8),
            makeDate(year: 2022, month: 10, day: 9)
        ])

        preferences.fixedSixWeeks = true
        let full = factory.makeVisibleMonth(for: september, preferences: preferences)
        XCTAssertEqual(full.days.last?.date, makeDate(year: 2022, month: 10, day: 8))
        XCTAssertEqual(full.summaries.first?.workdays, [makeDate(year: 2022, month: 10, day: 9)])
    }

    func testHolidaySummaryKeepsConsecutiveNationalDayAndMidAutumnTogether() throws {
        let month = CalendarDayFactory.makePreview().makeVisibleMonth(
            for: makeDate(year: 2025, month: 9, day: 1), preferences: .previewShort
        )
        XCTAssertEqual(month.summaries.count, 1)
        let summary = try XCTUnwrap(month.summaries.first)
        XCTAssertTrue(summary.name.contains("国庆节"))
        XCTAssertTrue(summary.name.contains("中秋节"))
        XCTAssertEqual(summary.dayCount, 8)
        XCTAssertEqual(summary.workdays, [makeDate(year: 2025, month: 10, day: 11)])
    }

    func testNewYearsDayDoesNotUsePriorYearsAdjustment() {
        let month = CalendarDayFactory.makePreview().makeVisibleMonth(
            for: makeDate(year: 2026, month: 12, day: 1), preferences: .previewShort
        )
        XCTAssertEqual(month.days.last?.date, makeDate(year: 2027, month: 1, day: 3))
        XCTAssertTrue(month.summaries.isEmpty)
    }

    func testJanuaryStartingOnMondayIncludesPriorDecemberFromTheSameScheduleOnly() throws {
        let cache = HolidayCacheStore(baseURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: cache.baseURL) }
        // Simulate a feed with two identically named adjustments in one civil year.
        let records = """
        [
          {"date":"2023-01-07","name":"元旦调休上班","kind":"workingAdjustmentDay","holidaySetID":"adjustment-workdays","isAdjustmentWorkday":true},
          {"date":"2023-12-30","name":"元旦调休上班","kind":"workingAdjustmentDay","holidaySetID":"adjustment-workdays","isAdjustmentWorkday":true,"sourceScheduleYear":2024},
          {"date":"2023-12-31","name":"元旦","kind":"statutoryHoliday","holidaySetID":"statutory-holidays","sourceScheduleYear":2024}
        ]
        """
        try cache.saveHolidayData(Data(records.utf8), regionID: "mainland-cn", year: 2023)
        let registry = HolidayProviderRegistry(providers: [MainlandCNProvider(cacheStore: cache)])
        let factory = CalendarDayFactory(calendar: .gregorianMondayFirst, registry: registry)
        let january = makeDate(year: 2024, month: 1, day: 1)
        let month = factory.makeVisibleMonth(for: january, preferences: .previewShort)
        XCTAssertEqual(month.days.first?.date, january)
        XCTAssertEqual(month.summaries, [
            CalendarHolidaySummary(
                name: "元旦", start: makeDate(year: 2023, month: 12, day: 31), end: january,
                dayCount: 2, workdays: [makeDate(year: 2023, month: 12, day: 30)]
            )
        ])
    }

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
        XCTAssertEqual(CalendarGridSubtitleStyle(day: nationalDay, subtitle: nationalDay.subtitleText), .festival)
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
        XCTAssertEqual(CalendarGridSubtitleStyle(day: newYearsDay, subtitle: newYearsDay.subtitleText), .festival)
        XCTAssertEqual(CalendarGridSubtitleStyle(day: holidayBridgeDay, subtitle: holidayBridgeDay.subtitleText), .regular)
    }

    func testMonthGridDecoratesMainlandGregorianObservanceFestival() throws {
        var preferences = MenuBarPreferences.default
        preferences.activeRegionIDs = ["mainland-cn"]
        let factory = CalendarDayFactory.makePreview()
        let days = try factory.makeMonthGrid(for: makeDate(year: 2026, month: 5, day: 1), preferences: preferences)

        let mothersDay = try XCTUnwrap(days.first { $0.solarText == "10" && $0.isInDisplayedMonth })

        XCTAssertTrue(mothersDay.badges.contains { $0.kind == .festival && $0.text == "母亲节" })
    }

    func testNovemberGridStylesFestivalsAndSolarTermsSeparatelyFromLunarDates() throws {
        let factory = CalendarDayFactory.makePreview()
        let month = factory.makeVisibleMonth(
            for: makeDate(year: 2026, month: 11, day: 1), preferences: .previewShort
        )

        for (monthNumber, dayNumber, expectedText, expectedStyle, isInMonth) in [
            (10, 31, "万圣夜", CalendarGridSubtitleStyle.festival, false),
            (11, 7, "立冬", .solarTerm, true),
            (11, 21, "十三", .regular, true),
            (11, 22, "小雪", .solarTerm, true),
            (11, 26, "感恩节", .festival, true)
        ] {
            let date = makeDate(year: 2026, month: monthNumber, day: dayNumber)
            let day = try XCTUnwrap(month.days.first { $0.date == date })
            let subtitle = CalendarDayDisplayMetadata.gridSubtitle(for: day, showsLunar: true)

            XCTAssertEqual(day.isInDisplayedMonth, isInMonth, expectedText)
            XCTAssertEqual(subtitle, expectedText)
            XCTAssertEqual(CalendarGridSubtitleStyle(day: day, subtitle: subtitle), expectedStyle, expectedText)
            XCTAssertNil(day.workStatus, expectedText)
        }
    }

    func testWeatherReplacesOnlyOrdinaryLunarSubtitlesAndKeepsFestivalAndSolarTermNames() throws {
        let factory = CalendarDayFactory.makePreview()
        for (month, number, expected) in [(11, 21, nil), (11, 22, "小雪"), (11, 26, "感恩节"), (1, 1, "元旦")] {
            let date = makeDate(year: 2026, month: month, day: number)
            let day = try factory.makeDay(for: date, preferences: .previewShort)
            let subtitle = CalendarDayDisplayMetadata.gridSubtitle(for: day, showsLunar: true)
            let style = CalendarGridSubtitleStyle(day: day, subtitle: subtitle)
            XCTAssertEqual(style.visibleSubtitle(subtitle, for: day, hasWeather: true), expected)
            XCTAssertEqual(style.visibleSubtitle(subtitle, for: day, hasWeather: false), subtitle)
        }
    }

    func testWeatherKeepsFestivalSubtitlesWhenLunarIsHidden() throws {
        let factory = CalendarDayFactory.makePreview()
        let date = makeDate(year: 2026, month: 12, day: 25)
        let day = try factory.makeDay(for: date, preferences: .previewShort)
        let subtitle = CalendarDayDisplayMetadata.gridSubtitle(for: day, showsLunar: false)
        let style = CalendarGridSubtitleStyle(day: day, subtitle: subtitle)
        XCTAssertEqual(style.visibleSubtitle(subtitle, for: day, hasWeather: true), "圣诞节")
    }

    func testGregorianFestivalsKeepTheirNamesAlongsideDaysOffAndAdjustmentWorkdays() throws {
        let factory = CalendarDayFactory.makePreview()
        let preferences = MenuBarPreferences.previewShort
        for (month, day, festival, status, statusLabel) in [
            (2, 14, "情人节", CalendarDay.WorkStatus.adjustedWorkday, "班"),
            (5, 4, "青年节", .dayOff, "休")
        ] {
            let date = makeDate(year: 2026, month: month, day: day)
            let days = try factory.makeMonthGrid(for: date, preferences: preferences)
            let cell = try XCTUnwrap(days.first { $0.date == date })
            let single = try factory.makeDay(for: date, preferences: preferences)

            XCTAssertEqual(single, cell)
            XCTAssertEqual(cell.subtitleText, festival)
            XCTAssertEqual(cell.workStatus, status)
            XCTAssertEqual(CalendarGridSubtitleStyle(day: cell, subtitle: cell.subtitleText), .festival)
            XCTAssertEqual(
                CalendarDayDisplayMetadata.selectedDayMetadataTexts(for: cell, offText: "休", workText: "班"),
                [festival, statusLabel]
            )
        }
    }

    func testMainlandChristmasFallsOnTheSameCivilDatesAcrossTimeZones() throws {
        for zone in ["Asia/Shanghai", "America/Los_Angeles"] {
            var calendar = Calendar.gregorianMondayFirst
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            let factory = CalendarDayFactory(calendar: calendar)
            let month = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1)))
            let days = try factory.makeMonthGrid(for: month, preferences: .previewShort)

            for (day, festival) in [(24, "平安夜"), (25, "圣诞节")] {
                let cell = try XCTUnwrap(days.first { $0.isInDisplayedMonth && $0.solarText == String(day) })
                XCTAssertEqual(cell.subtitleText, festival, zone)
                XCTAssertEqual(CalendarDayDisplayMetadata.gridSubtitle(for: cell, showsLunar: false), festival)
                XCTAssertNil(cell.workStatus)
            }
        }
    }

    func testSameDayCommemorativeFestivalsRemainInTheSelectedDateSummary() throws {
        let cache = HolidayCacheStore(baseURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: cache.baseURL) }
        let records = """
        [
          {"date":"2026-12-24","name":"示例纪念日","kind":"festival","holidaySetID":"commemorative-festivals"}
        ]
        """
        try cache.saveHolidayData(Data(records.utf8), regionID: "mainland-cn", year: 2026)
        let registry = HolidayProviderRegistry(providers: [MainlandCNProvider(cacheStore: cache)])
        let factory = CalendarDayFactory(calendar: .gregorianMondayFirst, registry: registry)
        let date = makeDate(year: 2026, month: 12, day: 24)
        let cell = try factory.makeDay(for: date, preferences: .previewShort)

        XCTAssertEqual(cell.subtitleText, "平安夜")
        XCTAssertEqual(cell.supplementalBadges.map(\.text), ["示例纪念日"])
        XCTAssertNil(cell.workStatus)
        XCTAssertEqual(
            CalendarDayDisplayMetadata.selectedDayMetadataTexts(for: cell, offText: "休", workText: "班"),
            ["平安夜", "示例纪念日"]
        )
    }

    func testPublicHolidayRemainsPrimaryWhenGregorianFestivalFallsOnTheSameDay() throws {
        var preferences = MenuBarPreferences.previewShort
        preferences.activeRegionIDs = ["hong-kong", "mainland-cn"]
        let factory = CalendarDayFactory.makePreview()
        let date = makeDate(year: 2026, month: 12, day: 25)
        let christmas = try factory.makeDay(for: date, preferences: preferences)

        XCTAssertEqual(christmas.subtitleText, "Christmas Day")
        XCTAssertEqual(christmas.workStatus, .dayOff)
        XCTAssertTrue(christmas.supplementalBadges.contains { $0.kind == .festival && $0.text.hasSuffix(" · 圣诞节") })

        preferences.activeRegionIDs.reverse()
        let mainland = try factory.makeDay(for: date, preferences: preferences)
        XCTAssertEqual(mainland.subtitleText, "圣诞节")
        XCTAssertNil(mainland.workStatus)
        XCTAssertTrue(mainland.supplementalBadges.contains { $0.kind == .publicHoliday })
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
        let subtitleWithoutLunar = CalendarDayDisplayMetadata.gridSubtitle(for: fathersDay, showsLunar: false)
        XCTAssertEqual(subtitleWithoutLunar, "父亲节")
        XCTAssertEqual(CalendarGridSubtitleStyle(day: fathersDay, subtitle: fathersDay.subtitleText), .solarTerm)
        XCTAssertEqual(CalendarGridSubtitleStyle(day: fathersDay, subtitle: subtitleWithoutLunar), .festival)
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
        XCTAssertEqual(CalendarGridSubtitleStyle(day: day, subtitle: day.subtitleText), .festival)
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
