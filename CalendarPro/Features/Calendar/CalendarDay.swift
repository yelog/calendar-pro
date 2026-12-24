import Foundation

enum BadgeKind: String, Equatable {
    case festival
    case publicHoliday
    case statutoryHoliday
    case workingAdjustmentDay
}

struct DayBadge: Equatable, Identifiable {
    let kind: BadgeKind
    let text: String
    let priority: Int

    var id: String {
        "\(kind.rawValue)-\(text)-\(priority)"
    }
}

struct CalendarDay: Equatable, Identifiable {
    enum WorkStatus {
        case dayOff
        case adjustedWorkday
    }

    let date: Date
    let isInDisplayedMonth: Bool
    let isToday: Bool
    let isSelected: Bool
    let isWeekend: Bool
    let solarText: String
    let lunarText: String?
    let lunarTextSemantic: LunarTextSemantic
    let subtitleText: String?
    let supplementalBadges: [DayBadge]
    let badges: [DayBadge]

    var id: Date { date }

    var workStatus: WorkStatus? {
        if badges.contains(where: { $0.kind == .workingAdjustmentDay }) { return .adjustedWorkday }
        if badges.contains(where: { $0.kind == .publicHoliday || $0.kind == .statutoryHoliday }) { return .dayOff }
        return nil
    }
}

struct CalendarDayActivity: Equatable {
    static let zero = CalendarDayActivity(eventCount: 0, reminderCount: 0)

    let eventCount: Int
    let reminderCount: Int

    init(eventCount: Int, reminderCount: Int) {
        self.eventCount = max(0, eventCount)
        self.reminderCount = max(0, reminderCount)
    }

    var totalCount: Int {
        eventCount + reminderCount
    }

    var isEmpty: Bool {
        totalCount == 0
    }
}

enum CalendarDayMarkerVisibility: String, Equatable {
    case none
    case all
    case events
    case reminders

    init(events: Bool, reminders: Bool) {
        switch (events, reminders) {
        case (true, true): self = .all
        case (true, false): self = .events
        case (false, true): self = .reminders
        case (false, false): self = .none
        }
    }

    var showsEvents: Bool {
        self == .all || self == .events
    }

    var showsReminders: Bool {
        self == .all || self == .reminders
    }

    func filtered(by selection: Self) -> Self {
        Self(
            events: showsEvents && selection.showsEvents,
            reminders: showsReminders && selection.showsReminders
        )
    }

    /// Keep the same columns across the grid, centering a lone activity type.
    func columns(for activities: [Date: CalendarDayActivity]) -> Self {
        Self(
            events: showsEvents && activities.values.contains { $0.eventCount > 0 },
            reminders: showsReminders && activities.values.contains { $0.reminderCount > 0 }
        )
    }

    mutating func toggle(_ kind: CalendarDayMarkerVisibility) {
        switch kind {
        case .events:
            self = Self(events: !showsEvents, reminders: showsReminders)
        case .reminders:
            self = Self(events: showsEvents, reminders: !showsReminders)
        case .all, .none:
            break
        }
    }
}

enum CalendarDayDisplayMetadata {
    struct Chip: Equatable, Identifiable {
        enum Style: String, Equatable {
            case primary
            case supplemental
            case dayOff
            case workday
        }

        let text: String
        let style: Style

        var id: String {
            "\(style.rawValue)-\(text)"
        }
    }

    static func supplementalIndicatorText(for day: CalendarDay) -> String? {
        guard !day.supplementalBadges.isEmpty else { return nil }
        return "+\(day.supplementalBadges.count)"
    }

    static func gridSubtitle(for day: CalendarDay, showsLunar: Bool) -> String? {
        guard !showsLunar, day.subtitleText == day.lunarText else { return day.subtitleText }
        return day.badges.first { $0.text == day.subtitleText || $0.kind == .festival }?.text
    }

    static func selectedDaySummaryTitle(
        for date: Date,
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent,
        includesYear: Bool = false
    ) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.calendar = calendar
        dateFormatter.locale = locale
        dateFormatter.timeZone = calendar.timeZone
        dateFormatter.setLocalizedDateFormatFromTemplate(includesYear ? "yMMMd" : "MMMd")

        let weekdayFormatter = DateFormatter()
        weekdayFormatter.calendar = calendar
        weekdayFormatter.locale = locale
        weekdayFormatter.timeZone = calendar.timeZone
        weekdayFormatter.setLocalizedDateFormatFromTemplate("EEE")

        return "\(dateFormatter.string(from: date)) \(weekdayFormatter.string(from: date))"
    }

    static func selectedDayMetadataTexts(
        for day: CalendarDay,
        offText: String,
        workText: String
    ) -> [String] {
        selectedDayMetadataChips(for: day, offText: offText, workText: workText).map(\.text)
    }

    static func selectedDayMetadataChips(
        for day: CalendarDay,
        offText: String,
        workText: String
    ) -> [Chip] {
        var chips: [Chip] = []

        if let subtitleText = day.subtitleText,
           shouldIncludePrimarySubtitle(day, subtitleText: subtitleText) {
            appendUnique(Chip(text: subtitleText, style: .primary), to: &chips)
        }

        for badge in day.supplementalBadges {
            appendUnique(Chip(text: badge.text, style: .supplemental), to: &chips)
        }

        switch day.workStatus {
        case .dayOff:
            appendUnique(Chip(text: offText, style: .dayOff), to: &chips)
        case .adjustedWorkday:
            appendUnique(Chip(text: workText, style: .workday), to: &chips)
        case nil:
            break
        }

        return chips
    }

    private static func shouldIncludePrimarySubtitle(_ day: CalendarDay, subtitleText: String) -> Bool {
        if day.lunarTextSemantic == .solarTerm, day.lunarText == subtitleText {
            return true
        }

        return day.badges.contains { badge in
            guard badge.text == subtitleText else { return false }
            switch badge.kind {
            case .festival, .publicHoliday, .statutoryHoliday:
                return true
            case .workingAdjustmentDay:
                return false
            }
        }
    }

    private static func appendUnique(_ chip: Chip, to chips: inout [Chip]) {
        guard !chip.text.isEmpty, !chips.contains(where: { $0.text == chip.text }) else { return }
        chips.append(chip)
    }
}
