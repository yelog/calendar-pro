import Foundation

struct CalendarMonthDisplay {
    let days: [CalendarDay]
    let summaries: [CalendarHolidaySummary]
}

struct CalendarHolidaySummary: Equatable {
    let name: String
    let start: Date
    let end: Date
    let dayCount: Int
    /// Only the related adjustment workdays outside the visible grid.
    let workdays: [Date]
}

struct CalendarDayFactory {
    let monthService: MonthCalendarService
    let lunarService: LunarService
    let holidayResolver: HolidayResolver
    let calendar: Calendar

    init(
        calendar: Calendar = .autoupdatingCurrent,
        registry: HolidayProviderRegistry = .default,
        now: @escaping () -> Date = Date.init
    ) {
        self.calendar = calendar
        monthService = MonthCalendarService(calendar: calendar, now: now)
        lunarService = LunarService()
        holidayResolver = HolidayResolver(registry: registry, calendar: calendar)
    }

    func makeDay(
        for date: Date,
        displayedMonth: Date? = nil,
        preferences: MenuBarPreferences = .default,
        selectedDate: Date? = nil
    ) throws -> CalendarDay {
        let holidays = try holidayResolver.holidays(
            on: date,
            activeRegionIDs: preferences.activeRegionIDs,
            enabledHolidaySetIDs: preferences.enabledHolidayIDs
        )
        return makeDay(for: date, displayedMonth: displayedMonth, preferences: preferences, selectedDate: selectedDate, holidays: holidays)
    }

    /// Decorate a day from a previously resolved holiday map without loading another year's data per cell.
    func makeDay(
        for date: Date,
        displayedMonth: Date? = nil,
        preferences: MenuBarPreferences,
        selectedDate: Date? = nil,
        holidays: [HolidayOccurrence]
    ) -> CalendarDay {
        let lunarDescriptor = lunarService.describe(date: date, timeZone: calendar.timeZone)
        let badges = holidays.filter { $0.regionID == preferences.workRegionID }.map(\.dayBadge)
        let lunarText = lunarDescriptor.displayText(style: lunarDisplayStyle(from: preferences))
        let subtitle = subtitleText(for: date, lunarText: lunarText, lunarSemantic: lunarDescriptor.displaySemantic, badges: badges)

        return CalendarDay(
            date: date,
            isInDisplayedMonth: calendar.isDate(date, equalTo: displayedMonth ?? date, toGranularity: .month),
            isToday: calendar.isDate(date, inSameDayAs: monthService.now()),
            isSelected: selectedDate != nil && calendar.isDate(date, inSameDayAs: selectedDate!),
            isWeekend: calendar.isDateInWeekend(date),
            solarText: String(calendar.component(.day, from: date)),
            lunarText: lunarText,
            lunarTextSemantic: lunarDescriptor.displaySemantic,
            subtitleText: subtitle,
            supplementalBadges: supplementalBadges(primarySubtitleText: subtitle, badges: badges)
                + regionalNotes(holidays, workRegionID: preferences.workRegionID),
            badges: badges
        )
    }

    func makeMonthGrid(
        for month: Date,
        preferences: MenuBarPreferences = .default,
        selectedDate: Date? = nil
    ) throws -> [CalendarDay] {
        try resolvedMonth(for: month, preferences: preferences, selectedDate: selectedDate).days
    }

    func makeVisibleMonth(
        for month: Date,
        preferences: MenuBarPreferences,
        selectedDate: Date? = nil
    ) -> CalendarMonthDisplay {
        guard let resolved = try? resolvedMonth(for: month, preferences: preferences, selectedDate: selectedDate) else {
            let days = MonthCalendarService.visibleDays(
                monthService.makeMonthGrid(for: month), fixedSixWeeks: preferences.fixedSixWeeks
            )
            return CalendarMonthDisplay(days: days, summaries: [])
        }
        let days = MonthCalendarService.visibleDays(resolved.days, fixedSixWeeks: preferences.fixedSixWeeks)
        let summaries = holidaySummaries(for: days, holidays: resolved.holidays, workRegionID: preferences.workRegionID)
        return CalendarMonthDisplay(days: days, summaries: summaries)
    }

    private func resolvedMonth(
        for month: Date,
        preferences: MenuBarPreferences,
        selectedDate: Date?
    ) throws -> (days: [CalendarDay], holidays: [Date: [HolidayOccurrence]]) {
        let baseDays = monthService.makeMonthGrid(for: month)
        // If the grid starts on Jan 1, a break or its adjustment can start in December.
        var lookupDates = baseDays.map(\.date)
        if let first = lookupDates.first, let previous = calendar.date(byAdding: .day, value: -1, to: first) {
            lookupDates.append(previous)
        }
        let holidayMap = try holidayResolver.holidaysByDay(
            for: lookupDates,
            activeRegionIDs: preferences.activeRegionIDs,
            enabledHolidaySetIDs: preferences.enabledHolidayIDs
        )

        let days = baseDays.map { day in
            let lunarDescriptor = lunarService.describe(date: day.date, timeZone: calendar.timeZone)
            let holidays = holidayMap[calendar.startOfDay(for: day.date)] ?? []
            let resolvedBadges = holidays.filter { $0.regionID == preferences.workRegionID }.map(\.dayBadge)
            let lunarText = lunarDescriptor.displayText(style: lunarDisplayStyle(from: preferences))
            let subtitle = subtitleText(
                for: day.date, lunarText: lunarText, lunarSemantic: lunarDescriptor.displaySemantic, badges: resolvedBadges
            )

            return CalendarDay(
                date: day.date,
                isInDisplayedMonth: day.isInDisplayedMonth,
                isToday: day.isToday,
                isSelected: selectedDate != nil && calendar.isDate(day.date, inSameDayAs: selectedDate!),
                isWeekend: calendar.isDateInWeekend(day.date),
                solarText: day.solarText,
                lunarText: lunarText,
                lunarTextSemantic: lunarDescriptor.displaySemantic,
                subtitleText: subtitle,
                supplementalBadges: supplementalBadges(primarySubtitleText: subtitle, badges: resolvedBadges)
                    + regionalNotes(holidays, workRegionID: preferences.workRegionID),
                badges: resolvedBadges
            )
        }
        return (days, holidayMap)
    }

    private func holidaySummaries(
        for days: [CalendarDay],
        holidays: [Date: [HolidayOccurrence]],
        workRegionID: String?
    ) -> [CalendarHolidaySummary] {
        guard let workRegionID, let first = days.first, let last = days.last else { return [] }
        let visible = first.date...last.date

        // The resolver returns the whole year's data keyed by local civil dates.
        // Consecutive days off can span several names, e.g. National Day and Mid-Autumn.
        typealias Entry = (date: Date, holiday: HolidayOccurrence)
        var breaks: [[Entry]] = []
        var shifts: [Entry] = []
        for date in holidays.keys.sorted() {
            guard let holiday = holidays[date]?.first(where: {
                $0.regionID == workRegionID && $0.kind != .festival
            }) else { continue }
            if holiday.kind == .workingAdjustmentDay {
                if !visible.contains(date) { shifts.append((date, holiday)) }
            } else if let previous = breaks.last?.last,
                      calendar.dateInterval(of: .day, for: previous.date)?.end == date {
                breaks[breaks.count - 1].append((date, holiday))
            } else {
                breaks.append([(date, holiday)])
            }
        }

        return breaks.compactMap { block in
            guard let start = block.first?.date, let end = block.last?.date,
                  visible.overlaps(start...end) else { return nil }
            // Mainland data names the holiday explicitly. Never guess a link by proximity.
            let workdays = shifts.filter { shift in
                block.contains { day in
                    shift.holiday.scheduleYear == day.holiday.scheduleYear
                        && shift.holiday.name == day.holiday.name + "调休上班"
                }
            }.map(\.date)
            guard !visible.contains(start) || !visible.contains(end) || !workdays.isEmpty else { return nil }
            var names: [String] = []
            for day in block where !names.contains(day.holiday.name) { names.append(day.holiday.name) }
            return CalendarHolidaySummary(
                name: names.joined(separator: LocaleFeatureAvailability.isChineseLocale ? "、" : ", "),
                start: start, end: end, dayCount: block.count, workdays: workdays
            )
        }
    }

    func regionalNotes(_ holidays: [HolidayOccurrence], workRegionID: String?) -> [DayBadge] {
        holidays.compactMap { holiday in
            guard holiday.regionID != workRegionID,
                  let region = holidayResolver.registry.provider(for: holiday.regionID)?.descriptor.displayName
            else { return nil }
            let description: String
            switch holiday.kind {
            case .publicHoliday, .statutoryHoliday: description = L("OFF")
            case .workingAdjustmentDay: description = L("WRK")
            case .festival: description = holiday.name
            }
            return DayBadge(kind: holiday.kind.badgeKind, text: "\(region) · \(description)", priority: holiday.kind.priority)
        }
    }

    private func subtitleText(
        for date: Date, lunarText: String, lunarSemantic: LunarTextSemantic, badges: [DayBadge]
    ) -> String {
        for badge in badges {
            if badge.kind == .publicHoliday
                || (badge.kind == .statutoryHoliday && shouldShowStatutoryHolidayName(badge.text, on: date, lunarText: lunarText)) {
                return badge.text
            }
        }

        guard lunarSemantic == .regular else { return lunarText }
        return badges.first { $0.kind == .festival }?.text ?? lunarText
    }

    private func supplementalBadges(primarySubtitleText: String?, badges: [DayBadge]) -> [DayBadge] {
        badges.filter { badge in
            guard badge.kind == .festival else { return false }
            return badge.text != primarySubtitleText
        }
    }

    private func shouldShowStatutoryHolidayName(_ holidayName: String, on date: Date, lunarText: String) -> Bool {
        if holidayName == lunarText || holidayName == "\(lunarText)节" {
            return true
        }

        let components = calendar.dateComponents([.month, .day], from: date)
        guard let month = components.month, let day = components.day else {
            return false
        }

        switch holidayName {
        case "元旦":
            return month == 1 && day == 1
        case "劳动节":
            return month == 5 && day == 1
        case "国庆节":
            return month == 10 && day == 1
        default:
            return false
        }
    }

    private func lunarDisplayStyle(from preferences: MenuBarPreferences) -> LunarDisplayStyle {
        let lunarTokenStyle = preferences.tokens.first(where: { $0.token == .lunar })?.style ?? .short
        switch lunarTokenStyle {
        case .short:
            return .day
        case .chineseMonthDay:
            return .monthDay
        case .full:
            return .yearMonthDay
        default:
            return .day
        }
    }

    static func makePreview() -> CalendarDayFactory {
        CalendarDayFactory(calendar: .gregorianMondayFirst, registry: .default)
    }
}
