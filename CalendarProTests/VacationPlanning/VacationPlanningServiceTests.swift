import EventKit
import XCTest
@testable import CalendarPro

final class VacationPlanningServiceTests: XCTestCase {
    func testVacationOpportunitiesGenerateExpected2026Summaries() throws {
        let service = VacationPlanningService(
            registry: HolidayProviderRegistry(providers: [MainlandCNProvider()]),
            calendar: .gregorianMondayFirst
        )

        let opportunities = try service.opportunities(
            forYear: 2026,
            activeRegionIDs: ["mainland-cn"],
            enabledHolidaySetIDs: []
        )

        XCTAssertTrue(opportunities.contains { $0.holidayName == "元旦" && $0.summary == "请3休8" })
        XCTAssertTrue(opportunities.contains { $0.holidayName == "春节" && $0.summary == "请5休15" })
        XCTAssertTrue(opportunities.contains { $0.holidayName == "清明节" && $0.summary == "请4休9" })
        XCTAssertTrue(opportunities.contains { $0.holidayName == "劳动节" && $0.summary == "请4休11" })
        XCTAssertTrue(opportunities.contains { $0.holidayName == "端午节" && $0.summary == "请4休9" })
        XCTAssertTrue(opportunities.contains { $0.holidayName == "中秋节、国庆节" && $0.summary == "请3休13" })
    }

    func testVacationOpportunitiesIncludePublished2027Schedule() throws {
        let service = VacationPlanningService(
            registry: HolidayProviderRegistry(providers: [MainlandCNProvider()]),
            calendar: .gregorianMondayFirst
        )

        let opportunities = try service.opportunities(
            forYear: 2027,
            activeRegionIDs: ["mainland-cn"],
            enabledHolidaySetIDs: []
        )

        XCTAssertFalse(opportunities.isEmpty)
        XCTAssertTrue(opportunities.contains { $0.holidayName == "春节" })
        XCTAssertTrue(opportunities.contains { $0.holidayName == "国庆节" })
    }

    func testSpringFestivalOpportunityMarksAdjustmentWorkdayInSegments() throws {
        let service = VacationPlanningService(
            registry: HolidayProviderRegistry(providers: [MainlandCNProvider()]),
            calendar: .gregorianMondayFirst
        )

        let opportunities = try service.opportunities(
            forYear: 2026,
            activeRegionIDs: ["mainland-cn"],
            enabledHolidaySetIDs: []
        )

        let springFestival = try XCTUnwrap(opportunities.first { $0.holidayName == "春节" })
        let adjustmentSegment = try XCTUnwrap(
            springFestival.segments.first {
                Calendar.gregorianMondayFirst.isDate($0.date, inSameDayAs: makeDate(year: 2026, month: 2, day: 28))
            }
        )

        XCTAssertEqual(adjustmentSegment.kind, .adjustmentWorkday)
        XCTAssertEqual(springFestival.leaveDaysRequired, 5)
    }

    func testVacationOpportunitiesAreSortedChronologically() throws {
        let service = VacationPlanningService(
            registry: HolidayProviderRegistry(providers: [MainlandCNProvider()]),
            calendar: .gregorianMondayFirst
        )

        let opportunities = try service.opportunities(
            forYear: 2026,
            activeRegionIDs: ["mainland-cn"],
            enabledHolidaySetIDs: []
        )

        let orderedFocusDates = opportunities.map(\.focusDate)
        XCTAssertEqual(orderedFocusDates, orderedFocusDates.sorted())
        XCTAssertEqual(
            opportunities.map(\.holidayName),
            ["元旦", "春节", "清明节", "劳动节", "端午节", "中秋节、国庆节"]
        )
    }

    func testScrollTargetResolverPrefersOpportunityIntersectingCurrentMonth() throws {
        let service = VacationPlanningService(
            registry: HolidayProviderRegistry(providers: [MainlandCNProvider()]),
            calendar: .gregorianMondayFirst
        )

        let opportunities = try service.opportunities(
            forYear: 2026,
            activeRegionIDs: ["mainland-cn"],
            enabledHolidaySetIDs: []
        )
        let resolver = VacationGuideScrollTargetResolver(
            calendar: .gregorianMondayFirst,
            preferredMonth: 9
        )

        let target = resolver.targetOpportunity(in: opportunities, displayedYear: 2026)

        XCTAssertEqual(target?.holidayName, "中秋节、国庆节")
    }

    func testScrollTargetResolverFallsForwardToNearestFutureOpportunity() throws {
        let service = VacationPlanningService(
            registry: HolidayProviderRegistry(providers: [MainlandCNProvider()]),
            calendar: .gregorianMondayFirst
        )

        let opportunities = try service.opportunities(
            forYear: 2026,
            activeRegionIDs: ["mainland-cn"],
            enabledHolidaySetIDs: []
        )
        let resolver = VacationGuideScrollTargetResolver(
            calendar: .gregorianMondayFirst,
            preferredMonth: 8
        )

        let target = resolver.targetOpportunity(in: opportunities, displayedYear: 2026)

        XCTAssertEqual(target?.holidayName, "中秋节、国庆节")
    }

    func testServiceReturnsEmptyWhenMainlandChinaIsNotActive() throws {
        let service = VacationPlanningService(
            registry: HolidayProviderRegistry(providers: [MainlandCNProvider()]),
            calendar: .gregorianMondayFirst
        )

        let opportunities = try service.opportunities(
            forYear: 2026,
            activeRegionIDs: ["us"],
            enabledHolidaySetIDs: []
        )

        XCTAssertTrue(opportunities.isEmpty)
    }

    func testServiceReturnsEmptyWhenStatutoryHolidaysAreDisabled() throws {
        let service = VacationPlanningService(
            registry: HolidayProviderRegistry(providers: [MainlandCNProvider()]),
            calendar: .gregorianMondayFirst
        )

        let opportunities = try service.opportunities(
            forYear: 2026,
            activeRegionIDs: ["mainland-cn"],
            enabledHolidaySetIDs: ["adjustment-workdays"]
        )

        XCTAssertTrue(opportunities.isEmpty)
    }

    func testSmallBudgetStillOffersOptionsOnEitherSideOfAWeekdayHoliday() throws {
        let service = VacationPlanningService(registry: .default, calendar: .gregorianMondayFirst, maxLeaveDays: 1)
        let groups = try service.options(forYear: 2027, activeRegionIDs: ["mainland-cn"], enabledHolidaySetIDs: [])
        let moon = try XCTUnwrap(groups.first { $0.recommended.holidayName == "中秋节" })

        XCTAssertEqual(moon.plans.map(\.summary), ["请1休2", "请1休2"])
        XCTAssertEqual(moon.plans.flatMap(\.leaveDates), [14, 16].map { makeDate(year: 2027, month: 9, day: $0) })
    }

    func testSelectingAnAlternativeUpdatesLeaveDatesAndPlaceholdersEvenWithTheSameSummary() throws {
        let calendar = Calendar.gregorianMondayFirst
        let service = VacationPlanningService(registry: .default, calendar: calendar, maxLeaveDays: 1)
        let groups = try service.options(forYear: 2027, activeRegionIDs: ["mainland-cn"], enabledHolidaySetIDs: [])
        let moon = try XCTUnwrap(groups.first { $0.recommended.holidayName == "中秋节" })
        let alternative = try XCTUnwrap(moon.alternatives.first)

        XCTAssertEqual(moon.plan(selectedID: nil), moon.recommended)
        let selected = moon.plan(selectedID: alternative.id)
        XCTAssertEqual(selected.leaveDates, [makeDate(year: 2027, month: 9, day: 16)])
        let requests = try selected.placeholderRequests(calendarIdentifier: "work", calendar: calendar)
        XCTAssertEqual(requests.map(\.startDate), selected.leaveDates)
        let refreshed = VacationOptions(id: moon.id, recommended: moon.recommended, alternatives: [])
        XCTAssertEqual(refreshed.plan(selectedID: alternative.id), moon.recommended)
    }

    func testPreviewChecksDestinationAndAllVisibleAlternativesWithoutReusingOldResults() throws {
        let calendar = Calendar.gregorianMondayFirst
        let service = VacationPlanningService(registry: .default, calendar: calendar, maxLeaveDays: 1)
        let groups = try service.options(forYear: 2027, activeRegionIDs: ["mainland-cn"], enabledHolidaySetIDs: [])
        let moon = try XCTUnwrap(groups.first { $0.recommended.holidayName == "中秋节" })

        func check(_ target: String, sources: [String] = ["work"], revision: Int = 1) -> VacationConflictCheck? {
            VacationConflictCheck(
                options: moon, calendar: calendar, eventRevision: revision,
                sourceIDs: sources, targetID: target, writableIDs: ["work", "personal"]
            )
        }

        XCTAssertNil(check(""))
        XCTAssertNil(check("read-only"))
        XCTAssertEqual(check("personal", sources: [])?.calendarIDs, ["personal"])
        XCTAssertEqual(check("work")?.calendarIDs, ["work"])
        let combined = try XCTUnwrap(check("personal"))
        XCTAssertEqual(combined.calendarIDs, ["work", "personal"])
        XCTAssertEqual(combined.range.start, makeDate(year: 2027, month: 9, day: 14))
        XCTAssertEqual(combined.range.end, makeDate(year: 2027, month: 9, day: 17))
        XCTAssertNotEqual(check("personal"), check("personal", revision: 2))
        XCTAssertNotEqual(check("personal"), check("work", sources: ["work", "personal"]))
    }

    func testConflictFreeRecommendationKeepsTheLongerAlternative() throws {
        let service = VacationPlanningService(registry: .default, calendar: .gregorianMondayFirst, maxLeaveDays: 4)
        let meeting = makeDate(year: 2027, month: 9, day: 14)
        let groups = try service.options(
            forYear: 2027,
            activeRegionIDs: ["mainland-cn", "hong-kong"],
            enabledHolidaySetIDs: [],
            busyDays: [meeting]
        )
        let moon = try XCTUnwrap(groups.first { $0.recommended.holidayName == "中秋节" })
        XCTAssertEqual(moon.recommended.summary, "请2休5")
        XCTAssertEqual(moon.recommended.leaveDates, [16, 17].map { makeDate(year: 2027, month: 9, day: $0) })
        XCTAssertTrue(moon.recommended.conflictDates.isEmpty)
        XCTAssertTrue(moon.alternatives.contains { $0.summary == "请4休9" && $0.conflictDates == [meeting] })
        XCTAssertTrue(groups.flatMap(\.plans).allSatisfy { $0.leaveDaysRequired <= 4 })
    }

    func testHongKongAsWorkingRegionDoesNotTreatMainlandHolidaysAsDaysOff() throws {
        let service = VacationPlanningService(registry: .default, calendar: .gregorianMondayFirst, maxLeaveDays: 1)
        let plans = try service.opportunities(
            forYear: 2027, activeRegionIDs: ["hong-kong", "mainland-cn"], enabledHolidaySetIDs: []
        )
        let moon = try XCTUnwrap(plans.first { $0.focusDate == makeDate(year: 2027, month: 9, day: 16) })
        XCTAssertEqual(moon.summary, "请1休4")
        XCTAssertEqual(moon.leaveDates, [makeDate(year: 2027, month: 9, day: 17)])
    }

    func testWorkdaySummaryIncludesBothEndpointsAndWeekendAdjustments() throws {
        let service = VacationPlanningService(registry: .default, calendar: .gregorianMondayFirst)
        let first = makeDate(year: 2027, month: 10, day: 1)
        let last = makeDate(year: 2027, month: 10, day: 10)
        let mainland = try service.workdaySummary(from: first, through: last, regionID: "mainland-cn")
        XCTAssertEqual(mainland, WorkdaySummary(totalDays: 10, workdays: 2, adjustmentWorkdays: 1, holidays: 7))
        let hongKong = try service.workdaySummary(from: first, through: last, regionID: "hong-kong")
        XCTAssertEqual(hongKong, WorkdaySummary(totalDays: 10, workdays: 4, adjustmentWorkdays: 0, holidays: 2))
        XCTAssertEqual(try service.workdaySummary(from: first, through: first, regionID: "mainland-cn").totalDays, 1)
        XCTAssertThrowsError(try service.workdaySummary(from: last, through: first, regionID: "mainland-cn")) {
            XCTAssertEqual($0 as? WorkdaySummary.Failure, .reversedRange)
        }
    }

    func testWorkdaySummaryDoesNotCountMainlandChristmasFestivalsAsDaysOff() throws {
        let service = VacationPlanningService(registry: .default, calendar: .gregorianMondayFirst)
        let summary = try service.workdaySummary(
            from: makeDate(year: 2026, month: 12, day: 24),
            through: makeDate(year: 2026, month: 12, day: 25),
            regionID: "mainland-cn"
        )

        XCTAssertEqual(summary, WorkdaySummary(totalDays: 2, workdays: 2))
    }

    func testWorkdaySummaryRefusesToGuessMissingYear() {
        let service = VacationPlanningService(registry: .default, calendar: .gregorianMondayFirst)
        XCTAssertThrowsError(try service.workdaySummary(
            from: makeDate(year: 2099, month: 12, day: 31),
            through: makeDate(year: 2100, month: 1, day: 1),
            regionID: "mainland-cn"
        )) {
            XCTAssertEqual($0 as? WorkdaySummary.Failure, .unavailable(2099))
        }
    }

    func testWorkdayOffsetSkipsHolidaysIncludesAdjustmentAndCrossesYear() throws {
        let service = VacationPlanningService(registry: .default, calendar: .gregorianMondayFirst)
        let start = makeDate(year: 2027, month: 9, day: 30)
        XCTAssertEqual(
            try service.workday(2, after: start, regionID: "mainland-cn"),
            makeDate(year: 2027, month: 10, day: 9)
        )
        XCTAssertEqual(
            try service.workday(1, after: makeDate(year: 2026, month: 12, day: 31), regionID: "mainland-cn"),
            makeDate(year: 2027, month: 1, day: 4)
        )
        XCTAssertThrowsError(try service.workday(0, after: start, regionID: "mainland-cn"))
    }

    func testPlaceholdersCoverOnlyLeaveAndAdjustmentDaysInAppTimeZone() throws {
        var calendar = Calendar.gregorianMondayFirst
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let service = VacationPlanningService(registry: .default, calendar: calendar)
        let plans = try service.opportunities(forYear: 2026, activeRegionIDs: ["mainland-cn"], enabledHolidaySetIDs: [])
        let spring = try XCTUnwrap(plans.first { $0.holidayName == "春节" })
        let requests = try spring.placeholderRequests(calendarIdentifier: "work", calendar: calendar)
        XCTAssertEqual(requests.map { calendar.component(.day, from: $0.startDate) }, [24, 25, 26, 27, 28])
        for request in requests {
            XCTAssertEqual(request.calendarIdentifier, "work")
            XCTAssertTrue(request.isAllDay)
            XCTAssertEqual(request.calendar.timeZone, calendar.timeZone)
            XCTAssertEqual(request.startDate, calendar.startOfDay(for: request.startDate))
            XCTAssertEqual(request.endDate, calendar.date(byAdding: .day, value: 1, to: request.startDate))
        }
    }

    @MainActor
    func testConflictScopeRequiresAccessAndVisibleCalendarsInActiveView() {
        var preferences = MenuBarPreferences.previewShort
        preferences.eventListMode = .day
        preferences.showEvents = true
        preferences.showCalendarEvents = false
        preferences.showReminders = true
        preferences.showUpcomingSection = true
        preferences.enabledCalendarIDs = ["personal"]
        preferences.upcomingEnabledCalendarIDs = ["work"]
        func scope(_ status: EKAuthorizationStatus = .fullAccess) -> [String]? {
            VacationGuideWindowView.conflictCalendarIDs(
                for: preferences, authorization: status, availableIDs: ["personal", "work"]
            )
        }
        XCTAssertNil(scope())
        preferences.showCalendarEvents = true
        XCTAssertNil(scope(.notDetermined))
        XCTAssertNil(scope(.denied))
        XCTAssertNil(scope(.writeOnly))
        XCTAssertEqual(scope(), ["personal"])
        preferences.eventListMode = .overview
        XCTAssertEqual(scope(), ["work"])
        preferences.upcomingEnabledCalendarIDs = ["removed"]
        XCTAssertNil(scope())
        preferences.upcomingEnabledCalendarIDs = []
        XCTAssertEqual(scope(), ["personal", "work"])
    }

    func testMidnightClockChangePreservesWorkdaysHolidaysAndPlaceholderDates() throws {
        var calendar = Calendar.gregorianMondayFirst
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Africa/Cairo"))
        let service = VacationPlanningService(registry: .default, calendar: calendar)
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        let end = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31)))
        let summary = try service.workdaySummary(from: start, through: end, regionID: "mainland-cn")
        let reference = try VacationPlanningService(registry: .default, calendar: .gregorianMondayFirst)
            .workdaySummary(
                from: makeDate(year: 2026, month: 1, day: 1),
                through: makeDate(year: 2026, month: 12, day: 31),
                regionID: "mainland-cn"
            )
        XCTAssertEqual(summary, reference)
        XCTAssertEqual(summary.totalDays, 365)
        let plans = try service.opportunities(forYear: 2026, activeRegionIDs: ["mainland-cn"], enabledHolidaySetIDs: [])
        let laborDay = try XCTUnwrap(plans.first { $0.holidayName == "劳动节" })
        XCTAssertEqual(try laborDay.placeholderRequests(calendarIdentifier: "work", calendar: calendar).count, 4)
    }

    @MainActor
    func testLeaveReservationSkipsOnlyMatchingAllDayEventsInTargetCalendar() throws {
        let store = EKEventStore()
        let target = EKCalendar(for: .event, eventStore: store)
        let other = EKCalendar(for: .event, eventStore: store)
        var calendar = Calendar.gregorianMondayFirst
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Africa/Cairo"))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 4, day: 23)))
        let next = try XCTUnwrap(calendar.dateInterval(of: .day, for: start)?.end)
        let request = CalendarEventCreationRequest(
            title: VacationOpportunity.placeholderTitle, calendarIdentifier: target.calendarIdentifier,
            startDate: start, endDate: next, isAllDay: true, notes: nil, calendar: calendar
        )
        let event = EKEvent(eventStore: store)
        event.calendar = target
        EventService.applyLeavePlaceholder(request, to: event)
        XCTAssertTrue(event.isAllDay)
        XCTAssertTrue(EventService.event(event, isOn: start, calendar: calendar))
        XCTAssertFalse(EventService.event(event, isOn: next, calendar: calendar))
        XCTAssertTrue(EventService.missingLeaveRequests([request], existing: [event]).isEmpty)
        event.calendar = other
        XCTAssertEqual(EventService.missingLeaveRequests([request], existing: [event]), [request])
        event.calendar = target
        event.title = "其他全天事项"
        XCTAssertEqual(EventService.missingLeaveRequests([request], existing: [event]), [request])
        event.title = request.title
        event.isAllDay = false
        XCTAssertEqual(EventService.missingLeaveRequests([request], existing: [event]), [request])
    }

    @MainActor
    func testBusyDaysIncludeFirstHourAfterShortDayButExcludeHiddenCalendar() throws {
        var calendar = Calendar.gregorianMondayFirst
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Santiago"))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 6)))
        let next = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 7)))
        let range = DateInterval(start: start, end: next.addingTimeInterval(3600))
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        event.calendar = EKCalendar(for: .event, eventStore: store)
        event.timeZone = calendar.timeZone
        event.startDate = start
        event.endDate = next.addingTimeInterval(1800)
        let days = EventService.busyDays(
            for: [event], in: range, enabledCalendarIDs: [event.calendar.calendarIdentifier], calendar: calendar
        )
        XCTAssertEqual(days, [start, next])
        XCTAssertTrue(EventService.busyDays(
            for: [event], in: range, enabledCalendarIDs: ["another"], calendar: calendar
        ).isEmpty)
        event.startDate = next
        XCTAssertFalse(EventService.event(event, isOn: start, calendar: calendar))
    }

    @MainActor
    func testBusyDaysClipToWindowAndExcludeMidnightEnd() {
        let calendar = Calendar.gregorianMondayFirst
        let range = DateInterval(start: makeDate(year: 2027, month: 9, day: 13), end: makeDate(year: 2027, month: 9, day: 18))
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        event.timeZone = calendar.timeZone
        event.startDate = range.start.addingTimeInterval(-3600)
        event.endDate = makeDate(year: 2027, month: 9, day: 15)
        let days = EventService.busyDays(for: [event], in: range, enabledCalendarIDs: [], calendar: calendar)
        XCTAssertEqual(days, [range.start, makeDate(year: 2027, month: 9, day: 14)])
        event.isAllDay = true
        XCTAssertTrue(EventService.busyDays(for: [event], in: range, enabledCalendarIDs: [], calendar: calendar).isEmpty)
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
