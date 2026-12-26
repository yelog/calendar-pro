import EventKit
import SwiftUI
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

    func testAutomaticOpeningSkipsPastLeaveButKeepsAnOngoingHolidayAndHistory() throws {
        let calendar = Calendar.gregorianMondayFirst
        let service = VacationPlanningService(registry: .default, calendar: calendar)
        let today = makeDate(year: 2027, month: 2, day: 10).addingTimeInterval(12 * 3600)
        let groups = try service.options(
            forYear: 2027, activeRegionIDs: ["mainland-cn"], enabledHolidaySetIDs: [], planningFrom: today
        )
        let resolver = VacationGuideScrollTargetResolver(calendar: calendar, preferredMonth: 2)
        let target = resolver.initialGroup(in: groups, year: 2027, planningFrom: today)
        let spring = try XCTUnwrap(groups.first { $0.id == target })
        XCTAssertEqual(spring.recommended.holidayName, "春节")
        XCTAssertLessThan(spring.recommended.startDate, today)
        XCTAssertTrue(spring.plans.flatMap(\.leaveDates).allSatisfy { $0 >= calendar.startOfDay(for: today) })
        XCTAssertEqual(groups.first?.recommended.holidayName, "元旦")
    }

    func testYearEndMovesForwardOnlyForAnAutomaticOpening() throws {
        let calendar = Calendar.gregorianMondayFirst
        let service = VacationPlanningService(registry: .default, calendar: calendar)
        let today = makeDate(year: 2026, month: 12, day: 25)
        let resolver = VacationGuideScrollTargetResolver(calendar: calendar, preferredMonth: 12)
        let current = try service.options(forYear: 2026, activeRegionIDs: ["mainland-cn"], enabledHolidaySetIDs: [])
        let next = try service.options(forYear: 2027, activeRegionIDs: ["mainland-cn"], enabledHolidaySetIDs: [], planningFrom: today)
        XCTAssertNil(resolver.initialGroup(in: current, year: 2026, planningFrom: today))
        XCTAssertEqual(resolver.initialGroup(in: next, year: 2027, planningFrom: today), next.first?.id)
        XCTAssertEqual(resolver.initialGroup(in: current, year: 2026, planningFrom: nil), current.last?.id)
    }

    func testOnlyEventRevisionsCanRefreshTheSamePlannerInPlace() {
        func request(year: Int = 2027, revision: Int = 1, holidays: Int = 1, ids: [String]? = ["work"]) -> VacationGuideRequest {
            VacationGuideRequest(
                year: year, calendar: .gregorianMondayFirst, planningFrom: nil, workRegionID: "mainland-cn",
                holidaySets: [], holidayRevision: holidays, eventRevision: revision, calendarIDs: ids
            )
        }
        let previous = request()
        XCTAssertNotEqual(previous, request(revision: 2))
        XCTAssertTrue(previous.hasSameScope(as: request(revision: 2)))
        XCTAssertFalse(previous.hasSameScope(as: request(year: 2026)))
        XCTAssertFalse(previous.hasSameScope(as: request(holidays: 2)))
        XCTAssertFalse(previous.hasSameScope(as: request(ids: ["other"])))
        XCTAssertFalse(previous.hasSameScope(as: request(ids: nil)))
    }

    @MainActor
    func testYearEndSkipsObsoleteEventQueryAndChecksNextYearOffMainThread() async throws {
        let calendar = Calendar.gregorianMondayFirst
        let today = makeDate(year: 2026, month: 12, day: 25)
        func request(_ year: Int) -> VacationGuideRequest {
            VacationGuideRequest(
                year: year, calendar: calendar, planningFrom: today, workRegionID: "mainland-cn",
                holidaySets: [], holidayRevision: 0, eventRevision: 0, calendarIDs: ["work"]
            )
        }
        let current = await request(2026).load(allowAdvance: true, makeRegistry: { .default }) { _, _, _ in
            XCTFail("Do not read an expired year's events before advancing")
            return []
        }
        guard case .advanceYear = current else { return XCTFail("Expected to advance") }

        let december = [25, 28, 29].map { makeDate(year: 2026, month: 12, day: $0) }
        // If Jan 4–8 are free the best option is a different ten-day trip, Jan 1–10.
        let january = (4...8).map { makeDate(year: 2027, month: 1, day: $0) }
        let busy = Set(december + january)
        let next = await request(2027).load(allowAdvance: true, makeRegistry: {
            XCTAssertFalse(Thread.isMainThread)
            return .default
        }) { ranges, ids, zone in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(ids, ["work"])
            XCTAssertEqual(zone, calendar)
            XCTAssertTrue(busy.allSatisfy { date in ranges.contains { $0.start <= date && date < $0.end } })
            return busy
        }
        guard case let .list(year, checkedIDs, warning) = next else { return XCTFail("Missing 2027 options") }
        XCTAssertEqual(checkedIDs, ["work"])
        XCTAssertNil(warning)
        let ranges = year.conflictRanges
        let days = ranges.compactMap { calendar.dateComponents([.day], from: $0.start, to: $0.end).day }.reduce(0, +)
        XCTContext.runActivity(named: "2027: \(ranges.count) windows covering \(days) local days") { _ in
            XCTAssertLessThan(days, 180)
        }
        let group = try XCTUnwrap(year.options(maxLeaveDays: 5, planningFrom: today).first)
        XCTAssertEqual(group.recommended.summary, "请1休4")
        XCTAssertEqual(group.alternatives.first?.summary, "请5休10")
        XCTAssertEqual(group.alternatives.first?.conflictDates, december)
        let freeAfter = year.ranked(against: Set(december)).options(maxLeaveDays: 5, planningFrom: today)
        XCTAssertEqual(freeAfter.first?.recommended.leaveDates, january)
    }

    @MainActor
    func testPanelLaysOutBeforeBackgroundPlanningCompletes() async throws {
        let suite = "VacationPanel-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(userDefaults: defaults)
        settings.setTimeZoneIdentifier("Asia/Shanghai")
        settings.menuBarPreferences = .previewShort
        settings.menuBarPreferences.activeRegionIDs = ["mainland-cn"]
        settings.menuBarPreferences.showGridLunar = true
        let today = makeDate(year: 2026, month: 12, day: 25)
        let started = XCTestExpectation(description: "Planner started in background")
        let gate = DispatchGroup()
        gate.enter()
        let view = VacationGuideWindowView(
            settingsStore: settings, eventService: EventService(), referenceMonth: today,
            today: today, planningFrom: today, makeRegistry: {
                // Simulate slow data access without relying on wall-clock performance thresholds.
                if !Thread.isMainThread {
                    started.fulfill()
                    XCTAssertEqual(gate.wait(timeout: .now() + 5), .success)
                }
                return .default
            }, onLocateDate: { _ in }, onClose: {}
        )
        let size = CGSize(width: 460, height: 615)
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        panel.contentViewController = host
        panel.setContentSize(size)
        let content = try XCTUnwrap(panel.contentView)
        func scrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            for child in view.subviews {
                if let scroll = scrollView(in: child) { return scroll }
            }
            return nil
        }
        content.layoutSubtreeIfNeeded()
        let result = await XCTWaiter.fulfillment(of: [started], timeout: 3)
        XCTAssertEqual(result, .completed)
        XCTAssertEqual(content.bounds.size, size)
        XCTAssertNil(scrollView(in: content))
        gate.leave()
        let deadline = ContinuousClock.now + .seconds(3)
        while scrollView(in: content)?.documentView == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
            content.layoutSubtreeIfNeeded()
        }
        let scroll = try XCTUnwrap(scrollView(in: content))
        XCTAssertGreaterThan(try XCTUnwrap(scroll.documentView).bounds.height, scroll.contentSize.height)
        XCTAssertEqual(content.bounds.size, size)
        for appearance in [NSAppearance.Name.darkAqua, .aqua] {
            panel.appearance = NSAppearance(named: appearance)
            await Task.yield()
            content.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: bitmap)
            let image = NSImage(size: size)
            image.addRepresentation(bitmap)
            let attachment = XCTAttachment(image: image)
            attachment.name = "leave-planner-\(appearance.rawValue)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testPlannerDoesNotReportUnavailableSourcesAsConflictFree() async {
        for ids in [nil, [], ["removed"]] as [[String]?] {
            let request = VacationGuideRequest(
                year: 2027, calendar: .gregorianMondayFirst, planningFrom: nil, workRegionID: "mainland-cn",
                holidaySets: [MainlandCNProvider.statutoryHolidaySetID], holidayRevision: 1, eventRevision: 2,
                calendarIDs: ids
            )
            let content = await request.load(allowAdvance: false, makeRegistry: { .default }) { _, selected, _ in
                XCTAssertEqual(selected, ["removed"])
                return nil
            }
            guard case let .list(_, checkedIDs, warning) = content else { return XCTFail("Missing plans") }
            XCTAssertTrue(checkedIDs.isEmpty)
            XCTAssertTrue(warning?.contains("补班") == true)
        }
    }

    func testMergedQueriesCoverAllCandidatesAndReuseTheCheckedYearForEveryBudget() throws {
        let calendar = Calendar.gregorianMondayFirst
        let candidates = try VacationPlanningService(registry: .default, calendar: calendar)
            .candidates(forYear: 2026, activeRegionIDs: ["mainland-cn"], enabledHolidaySetIDs: [])
        let ranges = candidates.conflictRanges
        let days = Set(candidates.groups.flatMap { $0.plans.flatMap(\.leaveDates) })
        XCTAssertFalse(days.isEmpty)
        XCTAssertTrue(days.allSatisfy { date in ranges.contains { $0.start <= date && date < $0.end } })
        XCTAssertTrue(zip(ranges, ranges.dropFirst()).allSatisfy { $0.end < $1.start })
        XCTAssertLessThan(ranges.count, candidates.groups.count, "Merge overlapping September and October queries")
        XCTAssertLessThan(ranges.reduce(0) { $0 + $1.duration }, 180 * 86_400)

        let busy = Set([28, 29].map { makeDate(year: 2026, month: 9, day: $0) })
        let checked = candidates.ranked(against: busy)
        for budget in VacationGuideRequest.budgets {
            let reference = try VacationPlanningService(registry: .default, calendar: calendar, maxLeaveDays: budget)
                .options(forYear: 2026, activeRegionIDs: ["mainland-cn"], enabledHolidaySetIDs: [], busyDays: busy)
            XCTAssertEqual(checked.options(maxLeaveDays: budget, planningFrom: nil), reference)
        }
    }

    func testPlanStartingTodayUsesAppTimeZoneAndStableHolidayID() throws {
        var calendar = Calendar.gregorianMondayFirst
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let today = makeDate(year: 2027, month: 9, day: 14).addingTimeInterval(14 * 3600)
        func moon(budget: Int) throws -> VacationOptions {
            let service = VacationPlanningService(registry: .default, calendar: calendar, maxLeaveDays: budget)
            return try XCTUnwrap(service.options(
                forYear: 2027, activeRegionIDs: ["mainland-cn"], enabledHolidaySetIDs: [], planningFrom: today
            ).first { $0.recommended.holidayName == "中秋节" })
        }
        let one = try moon(budget: 1)
        let five = try moon(budget: 5)
        XCTAssertEqual(one.id, five.id)
        XCTAssertNotEqual(one.recommended.id, five.recommended.id)
        XCTAssertEqual(one.recommended.leaveDates, [calendar.startOfDay(for: today)])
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

    func testComparisonDescribesTradeoffWithoutRecommendingAnUncheckedPlan() throws {
        let service = VacationPlanningService(registry: .default, calendar: .gregorianMondayFirst, maxLeaveDays: 4)
        let groups = try service.options(
            forYear: 2027, activeRegionIDs: ["mainland-cn"], enabledHolidaySetIDs: [],
            busyDays: [makeDate(year: 2027, month: 9, day: 14)]
        )
        let group = try XCTUnwrap(groups.first { $0.recommended.holidayName == "中秋节" })
        let longest = try XCTUnwrap(group.plans.first { $0.continuousRestDays == 9 })
        XCTAssertEqual(group.label(for: group.recommended, canRecommend: true), "推荐")
        XCTAssertNotEqual(group.label(for: group.recommended, canRecommend: false), "推荐")
        XCTAssertEqual(group.label(for: longest, canRecommend: true), "最长")
        XCTAssertNil(group.comparison(for: group.recommended, canRecommend: true))
        XCTAssertEqual(group.comparison(for: longest, canRecommend: true), "相比推荐方案，多请 2 天，多休 4 天")
    }

    func testMiniCalendarMatchesMainGridAcrossNewYearAndHonorsDisplayPreferences() throws {
        var calendar = Calendar.gregorianMondayFirst
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let today = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 22)))
        let factory = CalendarDayFactory(calendar: calendar, now: { today })
        let candidates = try VacationPlanningService(registry: .default, calendar: calendar)
            .candidates(forYear: 2027, activeRegionIDs: ["mainland-cn"], enabledHolidaySetIDs: [])
        let plan = try XCTUnwrap(candidates.groups.first?.plans.first { $0.startDate == calendar.startOfDay(for: today) })
        let layout = VacationCalendarLayout(plan: plan, calendar: calendar)
        var preferences = MenuBarPreferences.previewShort
        preferences.activeRegionIDs = ["mainland-cn"]
        preferences.enabledHolidayIDs = []
        let month = try factory.makeMonthGrid(for: today, preferences: preferences)
        for slot in layout.days {
            let day = slot.calendarDay(using: factory, preferences: preferences, holidays: candidates.holidays[slot.date] ?? [])
            let main = try XCTUnwrap(month.first { $0.date == slot.date })
            XCTAssertEqual(day.isToday, main.isToday)
            XCTAssertEqual(slot.subtitle(for: day, showLunar: true), main.subtitleText)
            XCTAssertEqual(slot.subtitle(for: day, showLunar: false), CalendarDayDisplayMetadata.gridSubtitle(for: main, showsLunar: false))
        }
        let christmas = try XCTUnwrap(layout.days.first { $0.date == calendar.startOfDay(for: today) })
        let holidays = candidates.holidays[christmas.date] ?? []
        XCTAssertEqual(christmas.calendarDay(using: factory, preferences: preferences, holidays: holidays).subtitleText, "圣诞节")
        preferences.enabledHolidayIDs = [MainlandCNProvider.statutoryHolidaySetID]
        XCTAssertNotEqual(christmas.calendarDay(using: factory, preferences: preferences, holidays: holidays).subtitleText, "圣诞节")
    }

    func testMiniCalendarJoinsMakeUpLeaveAndBreaksBandsAtWeekEdges() throws {
        var calendar = Calendar.gregorianMondayFirst
        let service = VacationPlanningService(registry: .default, calendar: calendar)
        let groups = try service.options(
            forYear: 2026, activeRegionIDs: ["mainland-cn"], enabledHolidaySetIDs: [],
            busyDays: Set([28, 29].map { makeDate(year: 2026, month: 9, day: $0) })
        )
        let plan = try XCTUnwrap(groups.first { $0.id == makeDate(year: 2026, month: 10, day: 1) }?.recommended)
        let layout = VacationCalendarLayout(plan: plan, calendar: calendar)
        XCTAssertEqual(layout.weekdays.first, "一")
        XCTAssertEqual(layout.days.count, 14)
        XCTAssertEqual(layout.days.first?.date, makeDate(year: 2026, month: 9, day: 28))
        XCTAssertNil(layout.days[2].kind)
        XCTAssertEqual(layout.days[3].kind, .statutoryHoliday)
        XCTAssertFalse(layout.days[6].joinsNext)
        XCTAssertFalse(layout.days[7].joinsPrevious)
        XCTAssertFalse(layout.days[9].joinsNext)
        XCTAssertTrue(layout.days[11].joinsNext)
        XCTAssertEqual(layout.days[12].kind, .adjustmentWorkday)
        let makeUp = layout.days[12]
        let day = makeUp.calendarDay(using: CalendarDayFactory(calendar: calendar), preferences: .previewShort, holidays: [])
        XCTAssertEqual(makeUp.subtitle(for: day, showLunar: false), "补班")
        XCTAssertTrue(layout.days[12].joinsPrevious)
        XCTAssertFalse(layout.days[12].joinsNext)
        XCTAssertEqual(layout.days.last?.kind, .weekend)

        calendar.firstWeekday = 1
        let sunday = VacationCalendarLayout(plan: plan, calendar: calendar)
        XCTAssertEqual(sunday.weekdays.first, "日")
        XCTAssertEqual(sunday.days.count, 21)
        XCTAssertEqual(sunday.days[4].date, plan.startDate)
        XCTAssertEqual(sunday.days[14].date, plan.endDate)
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
