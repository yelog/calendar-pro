import Foundation

struct SmartEntryTimeZone {
    let label: String
    let zone: TimeZone

    static func parse(_ text: String) -> Self? {
        let namedZones = [
            ("北京时间", "Asia/Shanghai"), ("东京时间", "Asia/Tokyo"),
            ("美东时间", "America/New_York"), ("纽约时间", "America/New_York"),
            ("美西时间", "America/Los_Angeles"), ("伦敦时间", "Europe/London")
        ]
        for (label, identifier) in namedZones where text.contains(label) {
            if let zone = TimeZone(identifier: identifier) { return Self(label: label, zone: zone) }
        }
        let pattern = #/(?i:UTC|GMT)(?:\s*(?<sign>[+-])(?<hour>\d{1,2})(?::?(?<minute>\d{2}))?)?(?![A-Za-z0-9+-])/#
        guard let match = text.firstMatch(of: pattern) else { return nil }
        let hours = match.output.hour.flatMap { Int($0) } ?? 0
        let minutes = match.output.minute.flatMap { Int($0) } ?? 0
        let sign = match.output.sign == "-" ? -1 : 1
        guard hours <= 14, minutes < 60, let zone = TimeZone(secondsFromGMT: sign * (hours * 3600 + minutes * 60)) else {
            return nil
        }
        return Self(label: String(text[match.range]), zone: zone)
    }
}

enum SmartEntryNumberParser {
    static func number(_ text: some StringProtocol) -> Int? {
        let value = String(text)
        if let number = Int(value) { return number }
        if value == "两" { return 2 }

        let digits = Array("零一二三四五六七八九")
        if value.count == 1, let single = value.first, single != "十" {
            return digits.firstIndex(of: single)
        }

        let parts = value.split(separator: "十", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ $0.count <= 1 }) else { return nil }
        let tensCharacter = parts[0].first ?? "一"
        let onesCharacter = parts[1].first ?? "零"
        guard
            let tens = digits.firstIndex(of: tensCharacter),
            let ones = digits.firstIndex(of: onesCharacter)
        else { return nil }
        return tens * 10 + ones
    }
}

struct SmartEntryParsedTime: Equatable, Sendable {
    let startMinutes: Int?
    let durationMinutes: Int?
    let ambiguousHour: SmartEntryAmbiguousHour?
    let endBeforeStart: Bool
    let matchedText: String
}

enum SmartEntryTimeParser {
    private struct Match {
        let start: String.Index
        let end: String.Index
        let period: String?
        let hour: Int
        let minute: Int
        let uses24HourClock: Bool
    }

    static func parse(_ text: String) -> SmartEntryParsedTime? {
        guard !text.isEmpty else { return nil }
        let text = SmartEntryTimeZone.parse(text).map { text.replacingOccurrences(of: $0.label, with: " ") } ?? text

        let regex = #/(?<period>凌晨|早上|上午|中午|下午|傍晚|晚上|AM|PM|am|pm)?\s*(?<hour>[0-9]{1,2}|[零一二两三四五六七八九十]{1,3})\s*(?:(?:点|时)(?:(?<half>半)|(?<minute>[0-9零一二三四五六七八九十]{1,3})\s*分?)?|[:：](?<colonMinute>[0-9]{1,2})(?:\s*(?<suffix>AM|PM|am|pm))?|(?<periodOnly>AM|PM|am|pm)\b)/#
        let parsedMatches = text.matches(of: regex).compactMap { match -> Match? in
            guard let hour = SmartEntryNumberParser.number(match.output.hour) else { return nil }
            let minute: Int
            if let half = match.output.half, !half.isEmpty {
                minute = 30
            } else if let rawMinute = match.output.minute {
                guard let value = SmartEntryNumberParser.number(rawMinute), (0...59).contains(value) else { return nil }
                minute = value
            } else if let rawMinute = match.output.colonMinute {
                guard let value = Int(rawMinute), (0...59).contains(value) else { return nil }
                minute = value
            } else {
                minute = 0
            }
            return Match(
                start: match.range.lowerBound,
                end: match.range.upperBound,
                period: (match.output.period ?? match.output.suffix ?? match.output.periodOnly).map(String.init),
                hour: hour,
                minute: minute,
                uses24HourClock: match.output.colonMinute != nil && match.output.hour.count == 2
            )
        }

        guard let first = parsedMatches.first,
              let firstResolved = resolve(first) else { return nil }

        var second: Match?
        if parsedMatches.count > 1 {
            let candidate = parsedMatches[1]
            let gap = String(text[first.end..<candidate.start])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if gap.range(of: #"^(?:[-–—~～]|到|至)$"#, options: .regularExpression) != nil {
                second = candidate
            }
        }

        var secondResolved: Resolved?
        if let second {
            secondResolved = resolve(second, inheritedPeriod: second.period == nil ? first.period : nil)
        }

        var duration = durationMinutes(from: first, resolvedStart: firstResolved, second: second, resolvedEnd: secondResolved)
        var endBeforeStart = false

        if firstResolved.ambiguous, let second,
           let secondResolved,
           let secondResolvedMinutes = secondResolved.minutes,
           !secondResolved.ambiguous {
            let firstMinutes = inferFirstAmbiguousHour(
                hour12: firstResolved.hour12,
                minute: first.minute,
                before: secondResolvedMinutes
            )
            if let firstMinutes, firstMinutes < secondResolvedMinutes {
                return SmartEntryParsedTime(
                    startMinutes: firstMinutes,
                    durationMinutes: secondResolvedMinutes - firstMinutes,
                    ambiguousHour: nil,
                    endBeforeStart: false,
                    matchedText: String(text[first.start..<second.end])
                )
            }
        }

        if let firstResolvedMinutes = firstResolved.minutes, let secondResolvedMinutes = secondResolved?.minutes {
            if secondResolvedMinutes > firstResolvedMinutes {
                duration = secondResolvedMinutes - firstResolvedMinutes
            } else {
                duration = nil
                endBeforeStart = true
            }
        }

        if firstResolved.ambiguous {
            let ambiguous = SmartEntryAmbiguousHour(
                hour12: firstResolved.hour12,
                minute: first.minute,
                durationMinutes: duration
            )
            let upper = second?.end ?? first.end
            return SmartEntryParsedTime(
                startMinutes: nil,
                durationMinutes: duration,
                ambiguousHour: ambiguous,
                endBeforeStart: endBeforeStart,
                matchedText: String(text[first.start..<upper])
            )
        }

        let upper = second?.end ?? first.end
        return SmartEntryParsedTime(
            startMinutes: firstResolved.minutes,
            durationMinutes: duration,
            ambiguousHour: nil,
            endBeforeStart: endBeforeStart,
            matchedText: String(text[first.start..<upper])
        )
    }

    static func parseClockTime(_ text: String?) -> (hours: Int, minutes: Int)? {
        guard let text else { return nil }
        let regex = #/^\s*(?<hour>[0-9]{1,2})\s*[:：]\s*(?<minute>[0-9]{1,2})\s*$/#
        guard
            let match = text.firstMatch(of: regex),
            let hour = Int(match.output.hour),
            let minute = Int(match.output.minute),
            (0...23).contains(hour),
            (0...59).contains(minute)
        else { return nil }
        return (hour, minute)
    }

    private struct Resolved {
        let minutes: Int?
        let ambiguous: Bool
        let hour12: Int
    }

    private static func resolve(_ match: Match, inheritedPeriod: String? = nil) -> Resolved? {
        let period = match.period ?? inheritedPeriod
        guard (0...23).contains(match.hour) else { return nil }

        if let period {
            guard let hour = resolveHour(match.hour, period: period) else { return nil }
            return Resolved(minutes: hour * 60 + match.minute, ambiguous: false, hour12: hour % 12 == 0 ? 12 : hour % 12)
        }

        if match.uses24HourClock || match.hour == 0 || (13...23).contains(match.hour) {
            return Resolved(minutes: match.hour * 60 + match.minute, ambiguous: false, hour12: match.hour % 12 == 0 ? 12 : match.hour % 12)
        }

        if (1...12).contains(match.hour) {
            return Resolved(minutes: nil, ambiguous: true, hour12: match.hour)
        }

        return nil
    }

    private static func resolveHour(_ hour: Int, period: String) -> Int? {
        switch period {
        case "凌晨":
            if hour == 12 { return 0 }
            if (0...11).contains(hour) { return hour }
        case "早上", "上午":
            if hour == 12 { return 0 }
            if (1...11).contains(hour) { return hour }
        case "中午":
            if hour == 1 { return 13 }
            if (11...13).contains(hour) { return hour }
        case "下午", "傍晚":
            if hour == 12 { return 12 }
            if (1...11).contains(hour) { return hour + 12 }
        case "晚上":
            if hour == 12 { return 0 }
            if (1...11).contains(hour) { return hour + 12 }
        case "AM", "am":
            if hour == 12 { return 0 }
            if (1...11).contains(hour) { return hour }
        case "PM", "pm":
            if hour == 12 { return 12 }
            if (1...11).contains(hour) { return hour + 12 }
        default:
            return nil
        }
        return nil
    }

    private static func inferFirstAmbiguousHour(hour12: Int, minute: Int, before endMinutes: Int) -> Int? {
        let candidates = [hour12 % 12 * 60 + minute, (hour12 % 12 + 12) * 60 + minute]
            .filter { $0 < endMinutes }
            .sorted()
        return candidates.last
    }

    private static func durationMinutes(
        from first: Match,
        resolvedStart: Resolved,
        second: Match?,
        resolvedEnd: Resolved?
    ) -> Int? {
        guard let second, let resolvedEnd else { return nil }
        if let startMinutes = resolvedStart.minutes, let endMinutes = resolvedEnd.minutes, endMinutes > startMinutes {
            return endMinutes - startMinutes
        }
        if resolvedStart.ambiguous {
            let startHour12 = first.hour % 12
            let endHour12 = second.hour % 12
            var delta = (endHour12 - startHour12) * 60 + (second.minute - first.minute)
            if delta <= 0 { delta += 12 * 60 }
            return (1...1440).contains(delta) ? delta : nil
        }
        return nil
    }
}

enum SmartEntryDurationParser {
    static func parse(_ text: String) -> Int? {
        guard !text.isEmpty else { return nil }
        if text.contains("一个半小时") { return 90 }
        if text.contains("半小时") { return 30 }

        let regex = #/(?:持续|约|大约|大概|时长|共)?\s*(?<amount>[0-9]{1,4}|[零一二两三四五六七八九十]{1,4})\s*(?<unit>个?小时|分钟|分|h|min)/#
        guard
            let match = text.firstMatch(of: regex),
            let amount = SmartEntryNumberParser.number(match.output.amount)
        else { return nil }

        let unit = String(match.output.unit)
        let minutes = ["小时", "个小时", "h"].contains(unit) ? amount * 60 : amount
        guard (1...1440).contains(minutes) else { return nil }
        return minutes
    }
}

struct SmartEntryDateResolution: Equatable, Sendable {
    let day: Date?
    let needsMessageDate: Bool
    let requiresConfirmation: Bool
}

enum SmartEntryDateParser {
    static func extractMessageDate(from text: String, now: Date = Date(), calendar: Calendar) -> Date? {
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(4)

        for line in lines {
            guard line.count <= 60 else { continue }
            let compact = line.trimmingCharacters(in: CharacterSet(charactersIn: "·•—- "))
            let yearFirst = #/^\s*(?<year>[0-9]{4})\s*(?:年|[-/.])\s*(?<month>[0-9]{1,2})\s*(?:月|[-/.])\s*(?<day>[0-9]{1,2})\s*日?\s*(?:(?:周|星期|礼拜)[一二三四五六日天])?\s+(?<hour>[0-9]{1,2})\s*[:：]\s*(?<minute>[0-9]{2})\s*$/#
            if let match = compact.firstMatch(of: yearFirst),
               let year = Int(match.output.year),
               let month = Int(match.output.month),
               let day = Int(match.output.day),
               let hour = Int(match.output.hour),
               let minute = Int(match.output.minute),
               (0...23).contains(hour),
               (0...59).contains(minute),
               let date = makeDate(year: year, month: month, day: day, calendar: calendar),
               parseWeekdayToken(in: line).map({ $0 == isoWeekday(of: date, calendar: calendar) }) ?? true {
                return date
            }

            let monthFirst = #/^\s*(?<month>[0-9]{1,2})\s*月\s*(?<day>[0-9]{1,2})\s*日\s*(?:周|星期|礼拜)[一二三四五六日天]\s+(?<hour>[0-9]{1,2})\s*[:：]\s*(?<minute>[0-9]{2})\s*$/#
            if let match = compact.firstMatch(of: monthFirst),
               let month = Int(match.output.month),
               let day = Int(match.output.day),
               let hour = Int(match.output.hour),
               let minute = Int(match.output.minute),
               (0...23).contains(hour),
               (0...59).contains(minute),
               let year = calendar.dateComponents([.year], from: now).year,
               let date = makeDate(year: year, month: month, day: day, calendar: calendar),
               parseWeekdayToken(in: line) == isoWeekday(of: date, calendar: calendar) {
                return date
            }
        }
        return nil
    }

    static func parse(
        expression: String?,
        isoDate: String?,
        now: Date,
        origin: SmartEntryInputOrigin,
        messageDate: Date?,
        calendar: Calendar
    ) -> SmartEntryDateResolution {
        let trimmedExpression = expression?.trimmingCharacters(in: .whitespacesAndNewlines)
        let requiresMessageDate = origin == .screenshot && messageDate == nil
        let baseDay = calendar.startOfDay(for: messageDate ?? now)

        if let trimmedExpression, !trimmedExpression.isEmpty {
            if let absolute = parseAbsolute(
                trimmedExpression,
                preferredISO: nil,
                referenceDay: baseDay,
                calendar: calendar
            ) {
                let weekdayExpectation = parseWeekdayToken(in: trimmedExpression)
                let actualWeekday = isoWeekday(of: absolute.day, calendar: calendar)
                return SmartEntryDateResolution(
                    day: absolute.day,
                    needsMessageDate: false,
                    requiresConfirmation: (weekdayExpectation != nil && weekdayExpectation != actualWeekday)
                        || (!absolute.hasExplicitYear && !calendar.isDate(absolute.day, equalTo: baseDay, toGranularity: .year))
                )
            }

            if containsRelativeCue(trimmedExpression) {
                if requiresMessageDate {
                    return SmartEntryDateResolution(day: nil, needsMessageDate: true, requiresConfirmation: false)
                }
                if let relative = resolveRelative(trimmedExpression, baseDay: baseDay, calendar: calendar) {
                    return SmartEntryDateResolution(day: relative, needsMessageDate: false, requiresConfirmation: false)
                }
            }
        }

        if let isoDate, let absolute = parseAbsolute(
            isoDate,
            preferredISO: isoDate,
            referenceDay: baseDay,
            calendar: calendar
        ) {
            if let trimmedExpression, containsRelativeCue(trimmedExpression), requiresMessageDate {
                return SmartEntryDateResolution(day: nil, needsMessageDate: true, requiresConfirmation: false)
            }
            return SmartEntryDateResolution(day: absolute.day, needsMessageDate: false, requiresConfirmation: false)
        }

        if let trimmedExpression, containsRelativeCue(trimmedExpression), requiresMessageDate {
            return SmartEntryDateResolution(day: nil, needsMessageDate: true, requiresConfirmation: false)
        }

        return SmartEntryDateResolution(day: nil, needsMessageDate: false, requiresConfirmation: false)
    }

    static func parseSimpleDate(_ text: String, now: Date, calendar: Calendar) -> Date? {
        parse(
            expression: text,
            isoDate: nil,
            now: now,
            origin: .typedText,
            messageDate: nil,
            calendar: calendar
        ).day
    }

    private static func parseAbsolute(
        _ text: String,
        preferredISO: String?,
        referenceDay: Date,
        calendar: Calendar
    ) -> (day: Date, hasExplicitYear: Bool)? {
        let withYear = #/(?<year>[0-9]{4})\s*(?:年|[-/.])\s*(?<month>[0-9]{1,2})\s*(?:月|[-/.])\s*(?<day>[0-9]{1,2})\s*日?/#
        if let match = text.firstMatch(of: withYear),
           let year = Int(match.output.year),
           let month = Int(match.output.month),
           let day = Int(match.output.day),
           let date = makeDate(year: year, month: month, day: day, calendar: calendar) {
            return (date, true)
        }

        let monthDay = #/(?<month>[0-9]{1,2})\s*月\s*(?<day>[0-9]{1,2})\s*日?/#
        if let match = text.firstMatch(of: monthDay),
           let month = Int(match.output.month),
           let day = Int(match.output.day) {
            let preferredYear = preferredISO.flatMap { parseISOYear($0, calendar: calendar) }
            var year = preferredYear ?? calendar.component(.year, from: referenceDay)
            if preferredYear == nil,
               let candidate = makeDate(year: year, month: month, day: day, calendar: calendar),
               candidate.timeIntervalSince(referenceDay) < -180 * 86_400 {
                year += 1
            }
            if let date = makeDate(year: year, month: month, day: day, calendar: calendar) {
                return (date, false)
            }
        }

        if let preferredISO,
           let iso = parseISOYearMonthDay(preferredISO, calendar: calendar) {
            return (iso, true)
        }

        return nil
    }

    private static func parseISOYear(_ text: String, calendar: Calendar) -> Int? {
        let regex = #/^\s*(?<year>[0-9]{4})[-/][0-9]{1,2}[-/][0-9]{1,2}/#
        return text.firstMatch(of: regex).flatMap { Int($0.output.year) }
    }

    private static func parseISOYearMonthDay(_ text: String, calendar: Calendar) -> Date? {
        let regex = #/^\s*(?<year>[0-9]{4})\s*[-/.年]\s*(?<month>[0-9]{1,2})\s*[-/.月]\s*(?<day>[0-9]{1,2})/#
        guard
            let match = text.firstMatch(of: regex),
            let year = Int(match.output.year),
            let month = Int(match.output.month),
            let day = Int(match.output.day)
        else { return nil }
        return makeDate(year: year, month: month, day: day, calendar: calendar)
    }

    private static func containsRelativeCue(_ text: String) -> Bool {
        let chineseCues = ["今天", "明天", "后天", "大后天", "昨天", "下周", "本周", "这周", "这个星期", "周", "星期", "礼拜"]
        if chineseCues.contains(where: text.contains) { return true }
        let lower = text.lowercased()
        let englishCues = [
            "today", "tomorrow", "yesterday", "next ", "this ",
            "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"
        ]
        return englishCues.contains(where: lower.contains)
    }

    private static func resolveRelative(_ text: String, baseDay: Date, calendar: Calendar) -> Date? {
        if text.contains("大后天") {
            return calendar.date(byAdding: .day, value: 3, to: baseDay)
        }
        if text.contains("后天") {
            return calendar.date(byAdding: .day, value: 2, to: baseDay)
        }
        if text.contains("明天") || text.lowercased().contains("tomorrow") {
            return calendar.date(byAdding: .day, value: 1, to: baseDay)
        }
        if text.contains("今天") || text.lowercased().contains("today") {
            return baseDay
        }
        if text.contains("昨天") || text.lowercased().contains("yesterday") {
            return calendar.date(byAdding: .day, value: -1, to: baseDay)
        }

        let chineseWeekday = #/(?<prefix>下下|下|本|这|这个)?\s*(?:周|星期|礼拜)\s*(?<weekday>[一二三四五六日天])/#
        if let match = text.firstMatch(of: chineseWeekday), let weekday = weekdayNumber(match.output.weekday) {
            return resolveWeekday(
                weekday: weekday,
                prefix: match.output.prefix.map(String.init),
                baseDay: baseDay,
                calendar: calendar
            )
        }

        let lower = text.lowercased()
        let englishWeekday = #/(?<prefix>next|this)?\s*(?<weekday>monday|tuesday|wednesday|thursday|friday|saturday|sunday)/#
        if let match = lower.firstMatch(of: englishWeekday), let weekday = englishWeekdayNumber(match.output.weekday) {
            return resolveWeekday(
                weekday: weekday,
                prefix: match.output.prefix.map(String.init),
                baseDay: baseDay,
                calendar: calendar
            )
        }
        return nil
    }

    private static func resolveWeekday(
        weekday: Int,
        prefix: String?,
        baseDay: Date,
        calendar: Calendar
    ) -> Date? {
        let monday = mondayStartOfWeek(for: baseDay, calendar: calendar)
        switch prefix {
        case "下", "next":
            return calendar.date(byAdding: .day, value: 7 + weekday - 1, to: monday)
        case "下下":
            return calendar.date(byAdding: .day, value: 14 + weekday - 1, to: monday)
        case "本", "这", "这个", "this":
            return calendar.date(byAdding: .day, value: weekday - 1, to: monday)
        default:
            if let candidate = calendar.date(byAdding: .day, value: weekday - 1, to: monday),
               candidate >= baseDay {
                return candidate
            }
            return calendar.date(byAdding: .day, value: 7 + weekday - 1, to: monday)
        }
    }

    private static func mondayStartOfWeek(for date: Date, calendar: Calendar) -> Date {
        let day = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: day)
        let isoWeekday = weekday == 1 ? 7 : weekday - 1
        return calendar.date(byAdding: .day, value: -(isoWeekday - 1), to: day) ?? day
    }

    private static func parseWeekdayToken(in text: String) -> Int? {
        let regex = #/(?:周|星期|礼拜)\s*(?<weekday>[一二三四五六日天])/#
        return text.firstMatch(of: regex).flatMap { weekdayNumber($0.output.weekday) }
    }

    private static func weekdayNumber(_ character: some StringProtocol) -> Int? {
        switch String(character) {
        case "一": return 1
        case "二": return 2
        case "三": return 3
        case "四": return 4
        case "五": return 5
        case "六": return 6
        case "日", "天": return 7
        default: return nil
        }
    }

    private static func englishWeekdayNumber(_ value: some StringProtocol) -> Int? {
        switch String(value).lowercased() {
        case "monday": return 1
        case "tuesday": return 2
        case "wednesday": return 3
        case "thursday": return 4
        case "friday": return 5
        case "saturday": return 6
        case "sunday": return 7
        default: return nil
        }
    }

    private static func isoWeekday(of date: Date, calendar: Calendar) -> Int {
        let weekday = calendar.component(.weekday, from: date)
        return weekday == 1 ? 7 : weekday - 1
    }

    private static func makeDate(year: Int, month: Int, day: Int, calendar: Calendar) -> Date? {
        guard (1900...2200).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        guard let date = calendar.date(from: components) else { return nil }
        let resolved = calendar.dateComponents([.year, .month, .day], from: date)
        guard resolved.year == year, resolved.month == month, resolved.day == day else { return nil }
        return calendar.startOfDay(for: date)
    }
}
