import Foundation

enum VacationSegmentKind: String, Equatable {
    case weekend
    case statutoryHoliday
    case leaveRequired
    case adjustmentWorkday
    case bridgeRestDay
}

struct VacationSegment: Equatable, Identifiable {
    let date: Date
    let kind: VacationSegmentKind
    let label: String

    var id: Date { date }
}

struct VacationOpportunity: Equatable, Identifiable {
    let year: Int
    let holidayName: String
    let startDate: Date
    let endDate: Date
    let focusDate: Date
    let leaveDaysRequired: Int
    let continuousRestDays: Int
    let segments: [VacationSegment]
    private(set) var conflictDates: [Date]
    let rankingScore: Int
    let summary: String
    let note: String

    var id: DateInterval { DateInterval(start: startDate, end: endDate) }

    var leaveDates: [Date] {
        segments.filter { $0.kind == .leaveRequired || $0.kind == .adjustmentWorkday }.map(\.date)
    }

    func checkingConflicts(against busyDays: Set<Date>) -> Self {
        var plan = self
        plan.conflictDates = leaveDates.filter(busyDays.contains)
        return plan
    }

    func canPlan(from day: Date) -> Bool {
        guard let first = leaveDates.first else { return false }
        return first >= day
    }

    static let placeholderTitle = "请假（待确认）"

    func placeholderRequests(calendarIdentifier: String, calendar: Calendar) throws -> [CalendarEventCreationRequest] {
        let calendar = CalendarItemDateResolver.snapshot(calendar)
        return try leaveDates.map { date in
            guard let day = calendar.dateInterval(of: .day, for: date), day.start == date else {
                throw CalendarEventScheduleError.invalidAllDayRange
            }
            return CalendarEventCreationRequest(
                title: Self.placeholderTitle,
                calendarIdentifier: calendarIdentifier,
                startDate: day.start,
                endDate: day.end,
                isAllDay: true,
                notes: nil,
                calendar: calendar
            )
        }
    }
}

struct VacationOptions: Identifiable, Equatable {
    // The holiday block is stable even when the budget or a meeting changes the best trip.
    let id: Date
    let recommended: VacationOpportunity
    let alternatives: [VacationOpportunity]

    var plans: [VacationOpportunity] { [recommended] + alternatives }

    func plan(selectedID: DateInterval?) -> VacationOpportunity {
        plans.first { $0.id == selectedID } ?? recommended
    }
}

/// A preview checks every visible alternative so changing the selected row
/// never mixes conflict counts from two different calendar selections.
struct VacationConflictCheck: Equatable {
    let targetID: String
    let calendarIDs: [String]
    let range: DateInterval
    let calendar: Calendar
    let eventRevision: Int

    init?(
        options: VacationOptions, calendar: Calendar, eventRevision: Int,
        sourceIDs: [String], targetID: String, writableIDs: [String]
    ) {
        guard !targetID.isEmpty, writableIDs.contains(targetID) else { return nil }
        let dates = options.plans.flatMap(\.leaveDates)
        guard let start = dates.min(), let last = dates.max(),
              let end = calendar.dateInterval(of: .day, for: last)?.end else { return nil }

        self.targetID = targetID
        calendarIDs = sourceIDs.contains(targetID) ? sourceIDs : sourceIDs + [targetID]
        range = DateInterval(start: start, end: end)
        self.calendar = calendar
        self.eventRevision = eventRevision
    }
}

struct WorkdaySummary: Equatable {
    enum Failure: LocalizedError, Equatable {
        case unavailable(Int)
        case reversedRange
        case invalidOffset

        var errorDescription: String? {
            switch self {
            case .unavailable(let year): "\(year) 年的节假日数据不可用，暂时无法准确计算。"
            case .reversedRange: "结束日期不能早于开始日期。"
            case .invalidOffset: "请输入大于零的工作日数。"
            }
        }
    }

    let totalDays: Int
    var workdays = 0
    var adjustmentWorkdays = 0
    var holidays = 0
}
