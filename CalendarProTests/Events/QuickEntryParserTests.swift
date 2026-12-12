import XCTest
@testable import CalendarPro

final class QuickEntryParserTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    func testChineseRelativeDateUsesNowInEditingTimeZoneRatherThanSelectedDay() throws {
        let now = try date(2026, 12, 31, 23, 50)
        let selected = try date(2027, 2, 11)
        let proposal = try XCTUnwrap(QuickEntryParser.parse(
            "明天下午三点和张三开会，持续一小时",
            selectedDate: selected, now: now, calendar: calendar
        ))
        XCTAssertEqual(proposal.title, "和张三开会")
        XCTAssertEqual(proposal.startDate, try date(2027, 1, 1, 15))
        XCTAssertEqual(proposal.duration, 3600)
    }

    func testTimeOnlyKeepsSelectedDateAndOmitsDuration() throws {
        let selected = try date(2027, 8, 9)
        let proposal = try XCTUnwrap(QuickEntryParser.parse(
            "  09:15   Review 2.0  ", selectedDate: selected, calendar: calendar
        ))
        XCTAssertEqual(proposal.startDate, try date(2027, 8, 9, 9, 15))
        XCTAssertEqual(proposal.title, "Review 2.0")
        XCTAssertNil(proposal.duration)
    }

    func testReviewAppliesOnceAndOnlyForSupportedItemTypes() throws {
        let day = try date(2027, 8, 9)
        let original = "09:15 10:00 会议的准备工作"
        func pending(_ title: String, reviewed: String? = nil, kind: CalendarItemCreationKind = .event) -> QuickEntrySuggestion? {
            QuickEntryParser.pendingSuggestion(
                title, reviewedTitle: reviewed, kind: kind, selectedDate: day, now: day, calendar: calendar
            )
        }

        let suggestion = try XCTUnwrap(pending(original))
        XCTAssertEqual(suggestion.title, "10:00 会议的准备工作")
        XCTAssertNil(pending(original, reviewed: original))
        XCTAssertNil(pending(suggestion.title, reviewed: suggestion.title))
        XCTAssertNotNil(pending("09:30 新会议", reviewed: original))
        XCTAssertNotNil(pending(original, kind: .reminder))
        XCTAssertNil(pending("09:15 会议，持续半小时", kind: .reminder))
    }

    func testApplyingTimePreservesExistingDurationUnlessExplicitOrAllDay() throws {
        let day = try date(2027, 8, 9)
        let timed = CalendarEventScheduleDraft(
            startDate: day, endDate: day.addingTimeInterval(2700), isAllDay: false, calendar: calendar
        )
        let allDay = CalendarEventScheduleDraft(
            startDate: day, endDate: try date(2027, 8, 10), isAllDay: true, calendar: calendar
        )
        let start = try date(2027, 8, 9, 23, 30)
        let suggestion = QuickEntrySuggestion(title: "Review", startDate: start, duration: nil)
        let explicit = QuickEntrySuggestion(title: "Review", startDate: start, duration: 900)
        XCTAssertEqual(suggestion.applying(to: timed).endDate, try date(2027, 8, 10, 0, 15))
        XCTAssertFalse(suggestion.applying(to: allDay).isAllDay)
        XCTAssertEqual(suggestion.applying(to: allDay).endDate, try date(2027, 8, 10, 0, 30))
        XCTAssertEqual(explicit.applying(to: timed).endDate, try date(2027, 8, 9, 23, 45))
    }

    func testDateAndDurationFormats() throws {
        let selected = try date(2028, 1, 2)
        for (text, day, duration) in [
            ("2月29日早上八点半发布，持续半小时", try date(2028, 2, 29, 8, 30), 1800.0),
            ("2027-11-03 23：45 发布 持续 45 分钟", try date(2027, 11, 3, 23, 45), 2700.0),
            ("后天中午十二点十分发布，持续两个小时", try date(2028, 1, 4, 12, 10), 7200.0)
        ] {
            let proposal = QuickEntryParser.parse(text, selectedDate: selected, now: selected, calendar: calendar)
            XCTAssertEqual(proposal, QuickEntrySuggestion(title: "发布", startDate: day, duration: duration), text)
        }
    }

    func testRejectsInvalidDatesTimesDurationsAndOrdinaryTitles() throws {
        let selected = try date(2027, 1, 2)
        for text in [
            "处理明天下午三点的会议", "明天", "明天 10:00", "明天三点，持续半小时",
            "2月29日早上八点发布", "2027-13-15 11:00 发布", "23:60 发布", "24:00 发布",
            "10:00 发布 持续 0 分钟", "10:00 发布 持续 55 小时", "10:00:01 处理"
        ] {
            XCTAssertNil(QuickEntryParser.parse(text, selectedDate: selected, calendar: calendar), text)
        }
    }

    func testRejectsNonexistentDaylightSavingTime() throws {
        var western = calendar
        western.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let text = "2026-03-08 02:30 Review"
        XCTAssertNil(QuickEntryParser.parse(text, selectedDate: try date(2026, 3, 1), calendar: western))
    }

    func testSchedulingNoticeUsesEditingDayAndOtherRegionsOnly() throws {
        let factory = CalendarDayFactory(calendar: calendar)
        var preferences = MenuBarPreferences.default
        preferences.activeRegionIDs = ["mainland-cn", "hong-kong"]
        let midAutumn = try date(2027, 9, 15, 23, 59)
        let followingDay = try date(2027, 9, 16, 0, 1)

        XCTAssertTrue(factory.schedulingHolidayNotes(on: midAutumn, preferences: preferences).isEmpty)
        XCTAssertEqual(factory.schedulingHolidayNotes(on: followingDay, preferences: preferences), [
            "\(L("Hong Kong")) · \(L("OFF")) · The day following the Chinese Mid-Autumn Festival"
        ])

        preferences.activeRegionIDs.reverse()
        XCTAssertEqual(factory.schedulingHolidayNotes(on: midAutumn, preferences: preferences), [
            "\(L("Mainland China")) · \(L("OFF")) · 中秋节"
        ])
        XCTAssertTrue(factory.schedulingHolidayNotes(on: followingDay, preferences: preferences).isEmpty)
    }

    func testSchedulingNoticeExcludesDisabledRegionsSetsFestivalsAndAdjustmentDays() throws {
        let factory = CalendarDayFactory(calendar: calendar)
        var preferences = MenuBarPreferences.default
        preferences.activeRegionIDs = ["hong-kong", "mainland-cn"]
        for day in [try date(2027, 2, 14), try date(2026, 5, 10)] {
            XCTAssertTrue(factory.schedulingHolidayNotes(on: day, preferences: preferences).isEmpty)
        }

        let midAutumn = try date(2027, 9, 15)
        preferences.enabledHolidayIDs = ["public-holidays"]
        XCTAssertTrue(factory.schedulingHolidayNotes(on: midAutumn, preferences: preferences).isEmpty)
        preferences.activeRegionIDs = ["hong-kong"]
        preferences.enabledHolidayIDs = []
        XCTAssertTrue(factory.schedulingHolidayNotes(on: midAutumn, preferences: preferences).isEmpty)
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
    }
}
