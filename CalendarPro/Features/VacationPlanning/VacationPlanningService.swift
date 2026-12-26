import Foundation

struct VacationPlanningService {
    private enum PlanningDayKind: Equatable {
        case weekend
        case statutoryHoliday([String])
        case leaveRequired
        case adjustmentWorkday
    }

    private struct PlanningDayStatus {
        let date: Date
        let kind: PlanningDayKind

        var requiresLeave: Bool {
            switch kind {
            case .leaveRequired, .adjustmentWorkday:
                true
            case .weekend, .statutoryHoliday:
                false
            }
        }

        var isHoliday: Bool {
            if case .statutoryHoliday = kind {
                return true
            }
            return false
        }
    }

    private struct HolidayBlock {
        let startIndex: Int
        let endIndex: Int
    }

    let holidayResolver: HolidayResolver
    let calendar: Calendar
    let maxLeaveDays: Int
    let searchPaddingDays: Int

    init(
        registry: HolidayProviderRegistry = .live,
        calendar: Calendar = .autoupdatingCurrent,
        maxLeaveDays: Int = 5,
        searchPaddingDays: Int = 10
    ) {
        self.calendar = calendar
        self.maxLeaveDays = maxLeaveDays
        self.searchPaddingDays = searchPaddingDays
        holidayResolver = HolidayResolver(registry: registry, calendar: calendar)
    }

    func opportunities(
        forYear year: Int,
        activeRegionIDs: [String],
        enabledHolidaySetIDs: [String]
    ) throws -> [VacationOpportunity] {
        try options(
            forYear: year,
            activeRegionIDs: activeRegionIDs,
            enabledHolidaySetIDs: enabledHolidaySetIDs
        ).map(\.recommended)
    }

    func options(
        forYear year: Int,
        activeRegionIDs: [String],
        enabledHolidaySetIDs: [String],
        busyDays: Set<Date> = [],
        planningFrom: Date? = nil
    ) throws -> [VacationOptions] {
        try candidates(forYear: year, activeRegionIDs: activeRegionIDs, enabledHolidaySetIDs: enabledHolidaySetIDs)
            .ranked(against: busyDays)
            .options(maxLeaveDays: maxLeaveDays, planningFrom: planningFrom)
    }

    /// All feasible trips, before conflict ordering, budget filtering and the three-row limit.
    /// The planner can reuse one checked year for every budget from one to five days.
    struct CandidateYear: Sendable {
        let calendar: Calendar
        let holidays: [Date: [HolidayOccurrence]]
        let groups: [(id: Date, plans: [VacationOpportunity])]

        var conflictRanges: [DateInterval] {
            // One query per holiday, including alternatives that a conflict could promote.
            // Nearby holidays can overlap (Mid-Autumn and National Day, for example).
            let windows = groups.compactMap { group -> DateInterval? in
                let dates = group.plans.flatMap(\.leaveDates)
                guard let start = dates.min(), let last = dates.max(),
                      let end = calendar.dateInterval(of: .day, for: last)?.end else { return nil }
                return DateInterval(start: start, end: end)
            }.sorted { $0.start < $1.start }
            var merged: [DateInterval] = []
            for window in windows {
                if let last = merged.last, window.start <= last.end {
                    merged[merged.count - 1] = DateInterval(start: last.start, end: max(last.end, window.end))
                } else {
                    merged.append(window)
                }
            }
            return merged
        }

        func ranked(against busyDays: Set<Date>) -> Self {
            let ranked = groups.map { group in
                let plans = group.plans.map { $0.checkingConflicts(against: busyDays) }
                return (id: group.id, plans: plans.sorted(by: VacationPlanningService.isBetter))
            }
            return Self(calendar: calendar, holidays: holidays, groups: ranked)
        }

        func options(maxLeaveDays: Int, planningFrom: Date?) -> [VacationOptions] {
            let earliest = planningFrom.map { calendar.startOfDay(for: $0) }
            var seen = Set<DateInterval>()
            return groups.compactMap { group in
                var plans = group.plans.filter { $0.leaveDaysRequired <= maxLeaveDays }
                // An ongoing break can still be extended. Keep completed holidays for review.
                if let earliest {
                    let upcoming = plans.filter { $0.canPlan(from: earliest) }
                    if !upcoming.isEmpty { plans = upcoming }
                }
                guard let best = plans.first, seen.insert(best.id).inserted else { return nil }
                var alternatives: [VacationOpportunity] = []
                if let longest = plans.max(by: { $0.continuousRestDays < $1.continuousRestDays }),
                   longest.continuousRestDays > best.continuousRestDays {
                    alternatives.append(longest)
                }
                for option in plans.dropFirst() where alternatives.count < 2 && !alternatives.contains(option) {
                    alternatives.append(option)
                }
                return VacationOptions(id: group.id, recommended: best, alternatives: alternatives)
            }
        }
    }

    func candidates(
        forYear year: Int, activeRegionIDs: [String], enabledHolidaySetIDs: [String]
    ) throws -> CandidateYear {
        guard let regionID = activeRegionIDs.first, ["mainland-cn", "hong-kong"].contains(regionID),
              maxLeaveDays > 0 else { return CandidateYear(calendar: calendar, holidays: [:], groups: []) }

        let yearStart = startOfYear(for: year)
        let yearEnd = endOfYear(for: year)
        // Do not turn an unpublished adjacent year into ordinary working days.
        let searchStart = hasData(for: year - 1, regionID: regionID) ? addingDays(-searchPaddingDays, to: yearStart) : yearStart
        let searchEnd = hasData(for: year + 1, regionID: regionID) ? addingDays(searchPaddingDays, to: yearEnd) : yearEnd
        let searchDates = dates(from: searchStart, through: searchEnd)
        let holidayMap = try holidayResolver.holidaysByDay(
            for: searchDates,
            activeRegionIDs: [regionID],
            enabledHolidaySetIDs: enabledHolidaySetIDs
        )
        let statuses = searchDates.map { date in
            makeStatus(for: date, occurrences: holidayMap[calendar.startOfDay(for: date)] ?? [])
        }
        let yearStatuses = statuses.enumerated().filter { element in
            let date = element.element.date
            return date >= yearStart && date <= yearEnd
        }
        let groups = holidayBlocks(from: yearStatuses).map { block in
            (id: statuses[block.startIndex].date, plans: candidates(for: block, within: statuses, targetYear: year))
        }
        return CandidateYear(calendar: calendar, holidays: holidayMap, groups: groups)
    }

    /// Inclusive local dates. Workdays include official weekend adjustments.
    func workdaySummary(from start: Date, through end: Date, regionID: String) throws -> WorkdaySummary {
        let statuses = try workStatuses(from: start, through: end, regionID: regionID)
        var summary = WorkdaySummary(totalDays: statuses.count)
        for status in statuses {
            if status.requiresLeave { summary.workdays += 1 }
            if case .adjustmentWorkday = status.kind { summary.adjustmentWorkdays += 1 }
            if status.isHoliday { summary.holidays += 1 }
        }
        return summary
    }

    /// Excludes the start date. Only require the next year's data if the
    /// requested number of workdays actually crosses the year boundary.
    func workday(_ offset: Int, after start: Date, regionID: String) throws -> Date {
        guard offset > 0 else { throw WorkdaySummary.Failure.invalidOffset }
        var remaining = offset
        var first = addingDays(1, to: calendar.startOfDay(for: start))
        while true {
            let last = endOfYear(for: calendar.component(.year, from: first))
            let statuses = try workStatuses(from: first, through: last, regionID: regionID)
            for status in statuses where status.requiresLeave {
                remaining -= 1
                if remaining == 0 { return status.date }
            }
            first = addingDays(1, to: last)
        }
    }

    private func workStatuses(from start: Date, through end: Date, regionID: String) throws -> [PlanningDayStatus] {
        let first = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end)
        guard first <= last else { throw WorkdaySummary.Failure.reversedRange }
        for year in calendar.component(.year, from: first)...calendar.component(.year, from: last) {
            guard hasData(for: year, regionID: regionID) else { throw WorkdaySummary.Failure.unavailable(year) }
        }
        let range = dates(from: first, through: last)
        let holidays = try holidayResolver.holidaysByDay(
            for: range,
            activeRegionIDs: [regionID],
            enabledHolidaySetIDs: []
        )
        return range.map { makeStatus(for: $0, occurrences: holidays[$0] ?? []) }
    }

    private func hasData(for year: Int, regionID: String) -> Bool {
        switch holidayResolver.registry.provider(for: regionID)?.datasetAvailability(forYear: year) {
        case .cache, .bundled: true
        case .missing, .invalid, nil: false
        }
    }

    private func candidates(
        for block: HolidayBlock,
        within statuses: [PlanningDayStatus],
        targetYear: Int
    ) -> [VacationOpportunity] {
        let minStartIndex = max(0, block.startIndex - searchPaddingDays)
        let maxEndIndex = min(statuses.count - 1, block.endIndex + searchPaddingDays)
        var options: [VacationOpportunity] = []

        for startIndex in minStartIndex...block.startIndex {
            // Keep every adjoining free day. A small leave budget may only
            // allow extending the holiday by one weekday, without a weekend.
            if startIndex > 0 && !statuses[startIndex - 1].requiresLeave { continue }
            var leaveDays = 0

            for index in startIndex...maxEndIndex {
                if statuses[index].requiresLeave {
                    leaveDays += 1
                }

                if index < block.endIndex {
                    continue
                }

                if leaveDays > maxLeaveDays {
                    break
                }

                guard leaveDays > 0 else {
                    continue
                }

                if index + 1 < statuses.count && !statuses[index + 1].requiresLeave { continue }

                let windowStatuses = Array(statuses[startIndex...index])
                if let candidate = makeCandidate(from: windowStatuses, targetYear: targetYear) {
                    options.append(candidate)
                }
            }
        }

        return options
    }

    private func makeCandidate(
        from windowStatuses: [PlanningDayStatus],
        targetYear: Int
    ) -> VacationOpportunity? {
        guard let firstStatus = windowStatuses.first, let lastStatus = windowStatuses.last else { return nil }

        let startDate = firstStatus.date
        let endDate = lastStatus.date

        let leaveDaysRequired = windowStatuses.filter(\.requiresLeave).count
        let holidayNames = combinedHolidayNames(in: windowStatuses)

        guard leaveDaysRequired > 0, !holidayNames.isEmpty else {
            return nil
        }

        let focusDate = firstHolidayDate(in: windowStatuses, targetYear: targetYear) ?? startDate
        let adjustmentWorkdayCount = windowStatuses.filter {
            if case .adjustmentWorkday = $0.kind {
                return true
            }
            return false
        }.count
        let holidayDayCount = windowStatuses.filter(\.isHoliday).count
        let continuousRestDays = windowStatuses.count
        let rankingScore = (continuousRestDays * 12) + (holidayDayCount * 2) - (leaveDaysRequired * 14) - (adjustmentWorkdayCount * 2)

        return VacationOpportunity(
            year: targetYear,
            holidayName: holidayNames.joined(separator: "、"),
            startDate: startDate,
            endDate: endDate,
            focusDate: focusDate,
            leaveDaysRequired: leaveDaysRequired,
            continuousRestDays: continuousRestDays,
            segments: windowStatuses.map(makeSegment(from:)),
            conflictDates: [],
            rankingScore: rankingScore,
            summary: "请\(leaveDaysRequired)休\(continuousRestDays)",
            note: note(
                continuousRestDays: continuousRestDays,
                leaveDaysRequired: leaveDaysRequired,
                holidayCount: holidayNames.count
            )
        )
    }

    private static func isBetter(lhs: VacationOpportunity, rhs: VacationOpportunity) -> Bool {
        if lhs.conflictDates.count != rhs.conflictDates.count {
            return lhs.conflictDates.count < rhs.conflictDates.count
        }

        if lhs.rankingScore != rhs.rankingScore {
            return lhs.rankingScore > rhs.rankingScore
        }

        if lhs.continuousRestDays != rhs.continuousRestDays {
            return lhs.continuousRestDays > rhs.continuousRestDays
        }

        if lhs.leaveDaysRequired != rhs.leaveDaysRequired {
            return lhs.leaveDaysRequired < rhs.leaveDaysRequired
        }

        return lhs.startDate < rhs.startDate
    }

    private func holidayBlocks(
        from yearStatuses: [(offset: Int, element: PlanningDayStatus)]
    ) -> [HolidayBlock] {
        var blocks: [HolidayBlock] = []
        var currentStart: Int?
        var currentEnd: Int?

        for entry in yearStatuses {
            let isHoliday = entry.element.isHoliday

            if isHoliday {
                if currentStart == nil {
                    currentStart = entry.offset
                }
                currentEnd = entry.offset
                continue
            }

            if let startIndex = currentStart, let endIndex = currentEnd {
                blocks.append(HolidayBlock(startIndex: startIndex, endIndex: endIndex))
                currentEnd = nil
                currentStart = nil
            }
        }

        if let startIndex = currentStart, let endIndex = currentEnd {
            blocks.append(HolidayBlock(startIndex: startIndex, endIndex: endIndex))
        }

        return blocks
    }

    private func makeStatus(
        for date: Date,
        occurrences: [HolidayOccurrence]
    ) -> PlanningDayStatus {
        let holidayNames = occurrences
            .filter { $0.kind == .statutoryHoliday || $0.kind == .publicHoliday }
            .map(\.name)

        if !holidayNames.isEmpty {
            return PlanningDayStatus(date: date, kind: .statutoryHoliday(stableUnique(holidayNames)))
        }

        if occurrences.contains(where: { $0.kind == .workingAdjustmentDay }) {
            return PlanningDayStatus(date: date, kind: .adjustmentWorkday)
        }

        if [1, 7].contains(calendar.component(.weekday, from: date)) {
            return PlanningDayStatus(date: date, kind: .weekend)
        }

        return PlanningDayStatus(date: date, kind: .leaveRequired)
    }

    private func combinedHolidayNames(in statuses: [PlanningDayStatus]) -> [String] {
        stableUnique(
            statuses.flatMap { status in
                if case let .statutoryHoliday(names) = status.kind {
                    return names
                }
                return []
            }
        )
    }

    private func firstHolidayDate(in statuses: [PlanningDayStatus], targetYear: Int) -> Date? {
        statuses.first { status in
            guard status.isHoliday else { return false }
            return calendar.component(.year, from: status.date) == targetYear
        }?.date
    }

    private func makeSegment(from status: PlanningDayStatus) -> VacationSegment {
        let label: String
        let kind: VacationSegmentKind

        switch status.kind {
        case .weekend:
            label = "周"
            kind = .weekend
        case .statutoryHoliday:
            label = "假"
            kind = .statutoryHoliday
        case .leaveRequired:
            label = "请"
            kind = .leaveRequired
        case .adjustmentWorkday:
            label = "班"
            kind = .adjustmentWorkday
        }

        return VacationSegment(date: status.date, kind: kind, label: label)
    }

    private func note(
        continuousRestDays: Int,
        leaveDaysRequired: Int,
        holidayCount: Int
    ) -> String {
        if holidayCount > 1 || continuousRestDays >= 12 {
            return "适合返乡或长线旅行"
        }

        if continuousRestDays >= 10 {
            return "适合安排一段中长线出行"
        }

        if leaveDaysRequired <= 3 {
            return "适合短途出行或错峰休整"
        }

        return "适合提前规划年假使用"
    }

    private func stableUnique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var unique: [String] = []

        for value in values where !seen.contains(value) {
            seen.insert(value)
            unique.append(value)
        }

        return unique
    }

    private func startOfYear(for year: Int) -> Date {
        DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: year,
            month: 1,
            day: 1
        ).date ?? Date()
    }

    private func endOfYear(for year: Int) -> Date {
        DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: year,
            month: 12,
            day: 31
        ).date ?? Date()
    }

    private func dates(from startDate: Date, through endDate: Date) -> [Date] {
        var dates: [Date] = []
        var current = calendar.startOfDay(for: startDate)
        let end = calendar.startOfDay(for: endDate)

        while current <= end {
            dates.append(current)
            current = addingDays(1, to: current)
        }

        return dates
    }

    private func addingDays(_ value: Int, to date: Date) -> Date {
        // Some clocks jump from 23:59 to 01:00. Do not carry 01:00 into
        // every subsequent date, which would break holiday and conflict keys.
        calendar.startOfDay(for: calendar.date(byAdding: .day, value: value, to: date) ?? date)
    }
}
