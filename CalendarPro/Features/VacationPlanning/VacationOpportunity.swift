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
    let conflictDates: [Date]
    let rankingScore: Int
    let starRating: Int
    let summary: String
    let note: String

    var id: DateInterval { DateInterval(start: startDate, end: endDate) }

    var leaveDates: [Date] {
        segments.filter { $0.kind == .leaveRequired || $0.kind == .adjustmentWorkday }.map(\.date)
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
    let recommended: VacationOpportunity
    let alternatives: [VacationOpportunity]

    var id: DateInterval { recommended.id }
    var plans: [VacationOpportunity] { [recommended] + alternatives }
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
