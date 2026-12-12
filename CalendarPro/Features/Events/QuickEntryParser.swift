import Foundation

/// An optional suggestion for a new item's title field. Applying it never saves the item.
struct QuickEntrySuggestion: Equatable {
    let title: String
    let startDate: Date
    let duration: TimeInterval?

    func applying(to schedule: CalendarEventScheduleDraft) -> CalendarEventScheduleDraft {
        let currentDuration = schedule.endDate.timeIntervalSince(schedule.startDate)
        let defaultDuration = schedule.isAllDay || currentDuration <= 0 ? 3600 : currentDuration
        return CalendarEventScheduleDraft(
            startDate: startDate,
            endDate: startDate.addingTimeInterval(duration ?? defaultDuration),
            isAllDay: false,
            calendar: schedule.calendar
        )
    }
}

enum QuickEntryParser {
    static func pendingSuggestion(
        _ title: String,
        reviewedTitle: String?,
        kind: CalendarItemCreationKind,
        selectedDate: Date,
        now: Date = Date(),
        calendar: Calendar
    ) -> QuickEntrySuggestion? {
        guard title != reviewedTitle,
              let suggestion = parse(title, selectedDate: selectedDate, now: now, calendar: calendar),
              kind == .event || suggestion.duration == nil else { return nil }
        return suggestion
    }

    static func parse(
        _ input: String,
        selectedDate: Date,
        now: Date = Date(),
        calendar: Calendar
    ) -> QuickEntrySuggestion? {
        // Only parse a leading time. Dates mentioned inside ordinary titles stay intact.
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 2048,
              let prefix = text.prefixMatch(
                of: /(?<day>今天|明天|后天|[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}|[0-9]{1,2}月[0-9]{1,2}日)?\s*(?<period>凌晨|早上|上午|中午|下午|晚上)?\s*(?<hour>[0-9零一二两三四五六七八九十]{1,3})(?:[:：](?<minute>[0-9]{2})|点(?<part>半|[0-9零一二三四五六七八九十]{1,3}分)?)(?![0-9:：])/
              ),
              let day = resolveDay(prefix.day, selectedDate: selectedDate, now: now, calendar: calendar),
              let rawHour = number(prefix.hour),
              let hour = resolveHour(rawHour, period: prefix.period) else { return nil }

        let minute: Int
        if let value = prefix.minute {
            guard let parsed = Int(value) else { return nil }
            minute = parsed
        } else if let part = prefix.part {
            guard let parsed = part == "半" ? 30 : number(part.dropLast()) else { return nil }
            minute = parsed
        } else {
            minute = 0
        }

        // A strict match can advance to a later day during a daylight-saving gap.
        guard (0...59).contains(minute),
              let start = calendar.date(
                bySettingHour: hour, minute: minute, second: 0, of: day, matchingPolicy: .strict
              ), calendar.isDate(start, inSameDayAs: day) else { return nil }

        var title = text[prefix.range.upperBound...].trimmingCharacters(in: .whitespaces)
        var duration: TimeInterval?
        if let suffix = title.firstMatch(
            of: /[，,]?\s*持续\s*(?<amount>半|[0-9零一二两三四五六七八九十]{1,4})\s*(?<unit>个?小时|分钟)$/
        ) {
            let minutes: Int
            if suffix.amount == "半", suffix.unit == "小时" {
                minutes = 30
            } else {
                guard let amount = number(suffix.amount) else { return nil }
                minutes = amount * (suffix.unit == "分钟" ? 1 : 60)
            }
            guard (1...1440).contains(minutes) else { return nil }
            duration = TimeInterval(minutes * 60)
            title = title[..<suffix.range.lowerBound].trimmingCharacters(in: .whitespaces)
        }
        guard !title.isEmpty else { return nil }
        return QuickEntrySuggestion(title: title, startDate: start, duration: duration)
    }

    private static func resolveDay(_ token: Substring?, selectedDate: Date, now: Date, calendar: Calendar) -> Date? {
        guard let token else { return selectedDate }
        switch token {
        case "今天": return now
        case "明天": return calendar.date(byAdding: .day, value: 1, to: now)
        case "后天": return calendar.date(byAdding: .day, value: 2, to: now)
        default:
            let parts = token.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            guard parts.count == 2 || parts.count == 3 else { return nil }
            let year = parts.count == 3 ? parts[0] : calendar.component(.year, from: selectedDate)
            let month = parts[parts.count - 2]
            let day = parts[parts.count - 1]
            let components = DateComponents(year: year, month: month, day: day)
            guard components.isValidDate(in: calendar) else { return nil }
            return calendar.date(from: components)
        }
    }

    private static func resolveHour(_ hour: Int, period: Substring?) -> Int? {
        guard let period else { return (0...23).contains(hour) ? hour : nil }
        switch period {
        case "下午": return (1...12).contains(hour) ? hour % 12 + 12 : nil
        case "晚上": return (1...11).contains(hour) ? hour + 12 : nil
        case "中午": return hour == 1 ? 13 : (11...13).contains(hour) ? hour : nil
        case "凌晨": return hour == 12 ? 0 : (0...6).contains(hour) ? hour : nil
        default: return (1...11).contains(hour) ? hour : nil
        }
    }

    private static func number(_ text: Substring) -> Int? {
        if let value = Int(text) { return value }
        if text == "两" { return 2 }
        let digits = Array("零一二三四五六七八九")
        if text.count == 1, let single = text.first, single != "十" { return digits.firstIndex(of: single) }
        let parts = text.split(separator: "十", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ $0.count <= 1 }) else { return nil }
        let tens = parts[0].first ?? "一"
        let ones = parts[1].first ?? "零"
        guard let leading = digits.firstIndex(of: tens), let trailing = digits.firstIndex(of: ones) else { return nil }
        return leading * 10 + trailing
    }
}
