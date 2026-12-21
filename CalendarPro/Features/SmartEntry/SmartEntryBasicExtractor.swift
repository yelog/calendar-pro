import Foundation

enum SmartEntryBasicExtractor {
    private static let eventCues = [
        "开会", "会议", "评审", "面谈", "面试", "预约", "就诊", "看诊", "上课",
        "课程", "航班", "车次", "出发", "聚餐", "活动", "演出", "体检", "签到",
        "举行", "开始", "培训", "考试", "答辩", "讨论", "会"
    ]
    private static let reminderCues = [
        "前提交", "前完成", "前交", "前回复", "前确认", "前付款", "前缴纳",
        "截止", "记得", "待办", "提醒我", "取件", "别忘了", "要交", "需提交"
    ]
    private static let cancellationCues = [
        "不用发了", "不用了", "不需要", "取消", "作废了", "不用交", "不用去", "不必提交"
    ]
    private static let noiseCues = [
        "验证码", "校验码", "订单号", "支付金额", "付款金额", "优惠券", "促销", "退订", "广告"
    ]
    private static let ignoredPrefixTokens = [
        "请在", "请于", "记得", "提醒我", "别忘了", "请", "于", "在", "开", "举行", "举办", "进行", "有"
    ]

    static func extract(_ text: String) -> SmartEntryExtraction {
        let segments = splitSegments(text)
        var items: [SmartEntryExtractedItem] = []

        for segment in segments {
            if segment.wholeMatch(of: #/(?:\d{4}\s*(?:年|[-/.])\s*)?\d{1,2}\s*(?:月|[-/.])\s*\d{1,2}\s*日?\s*(?:(?:周|星期|礼拜)[一二三四五六日天])?\s*\d{1,2}[:：]\d{2}/#) != nil { continue }
            guard let item = extractItem(from: segment) else { continue }
            items.append(item)
        }

        return SmartEntryExtraction(messageDate: nil, items: items, overflowCount: max(0, items.count - 3))
    }

    private static func extractItem(from originalSegment: String) -> SmartEntryExtractedItem? {
        let segment = originalSegment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard segment.count >= 2 else { return nil }
        if shouldIgnore(segment) { return nil }

        let dateMatch = dateToken(in: segment)
        let dateText = dateMatch?.token
        let time = SmartEntryTimeParser.parse(segment)
        let timeText = time?.matchedText
        let deadlineAfterTime = isFollowedByDeadline(segment: segment, timeText: timeText)
        let hasEventCue = eventCues.contains(where: segment.contains)
        let hasReminderCue = reminderCues.contains(where: segment.contains) || deadlineAfterTime

        guard dateText != nil || time != nil || hasReminderCue else { return nil }

        let kind: SmartEntryKind
        if hasReminderCue {
            kind = .reminder
        } else if hasEventCue {
            kind = .event
        } else {
            kind = time?.durationMinutes != nil ? .event : .reminder
        }

        let includesTime = time != nil
        var working = SmartEntryTimeZone.parse(segment).map { segment.replacingOccurrences(of: $0.label, with: " ") } ?? segment
        if let dateText, let range = working.range(of: dateText) {
            working.removeSubrange(range)
        }
        if let timeText, let range = working.range(of: timeText.trimmingCharacters(in: .whitespaces)) {
            var removalEnd = range.upperBound
            var cursor = removalEnd
            while cursor < working.endIndex, working[cursor].isWhitespace {
                cursor = working.index(after: cursor)
            }
            if cursor < working.endIndex, working[cursor] == "前" {
                removalEnd = working.index(after: cursor)
            }
            working.removeSubrange(range.lowerBound..<removalEnd)
        }

        var notes = ""
        let locationRegex = #/在\s*(?<location>[^\s，,。；;]{2,12}?)(?=开|举|进|做|看|见|评审|提交|参加|集合|举办|上课|会议)/#
        if let locationMatch = working.firstMatch(of: locationRegex) {
            notes = String(locationMatch.output.location)
            working.removeSubrange(locationMatch.range)
        }

        let durationRegex = #/(?:持续|约|大概|大约|时长)?\s*(?:半|[0-9]{1,3}|[零一二两三四五六七八九十]{1,3})\s*(?:个?小时|分钟)/#
        if let durationMatch = working.firstMatch(of: durationRegex) {
            working.removeSubrange(durationMatch.range)
        }

        let title = cleanTitle(working, kind: kind, deadline: hasReminderCue || deadlineAfterTime)
        guard !title.isEmpty else { return nil }

        let explicitDuration = time?.durationMinutes ?? SmartEntryDurationParser.parse(
            timeText.map { segment.replacingOccurrences(of: $0, with: "") } ?? segment
        )
        return SmartEntryExtractedItem(
            kind: kind.rawValue,
            title: title,
            dateText: dateText,
            timeText: timeText,
            durationMinutes: kind == .event ? explicitDuration : nil,
            includesTime: kind == .event ? true : includesTime,
            ambiguousHour12: time?.ambiguousHour?.hour12,
            notes: notes.isEmpty ? nil : notes,
            sourceText: segment,
            cancelled: false
        )
    }

    private static func splitSegments(_ text: String) -> [String] {
        var segments: [String] = []
        var current = ""
        let delimiters: Set<Character> = ["。", "；", ";", "！", "!", "？", "?"]

        for character in text {
            if character.isNewline {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { segments.append(trimmed) }
                current = ""
            } else if delimiters.contains(character) {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { segments.append(trimmed) }
                current = ""
            } else {
                current.append(character)
            }
        }
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { segments.append(trimmed) }
        return segments
    }

    static func shouldIgnore(_ segment: String) -> Bool {
        if cancellationCues.contains(where: segment.contains) { return true }
        if !noiseCues.contains(where: segment.contains) { return false }
        return !["提醒我", "记得", "预约", "取件", "开会", "请于", "请在"].contains(where: segment.contains)
    }

    static func dateToken(in text: String) -> (token: String, range: Range<String.Index>)? {
        let regex = #/(?<token>(?:(?:[0-9]{4}\s*年\s*)?[0-9]{1,2}\s*月\s*[0-9]{1,2}\s*日|[0-9]{4}[-/][0-9]{1,2}[-/][0-9]{1,2})(?:\s*(?:周|星期|礼拜)[一二三四五六日天])?|大后天|后天|明天|今天|昨天|(?:下下|下|本|这)?(?:周|星期|礼拜)[一二三四五六日天])/#
        guard let match = text.firstMatch(of: regex) else { return nil }
        return (String(match.output.token), match.range)
    }

    private static func isFollowedByDeadline(segment: String, timeText: String?) -> Bool {
        guard let timeText, let range = segment.range(of: timeText) else { return false }
        var cursor = range.upperBound
        while cursor < segment.endIndex, segment[cursor].isWhitespace {
            cursor = segment.index(after: cursor)
        }
        guard cursor < segment.endIndex, segment[cursor] == "前" else { return false }
        return true
    }

    private static func cleanTitle(_ input: String, kind: SmartEntryKind, deadline: Bool) -> String {
        var value = input
        let bracketRegex = #/【[^】]{1,24}】|\[[^\]]{1,24}\]/#
        if let bracketMatch = value.firstMatch(of: bracketRegex) {
            value.removeSubrange(bracketMatch.range)
        }
        let durationRegex = #/(?:持续|约|大概|大约|时长)\s*(?:半|[0-9]{1,3}|[零一二两三四五六七八九十]{1,3})\s*(?:个?小时|分钟)/#
        if let durationMatch = value.firstMatch(of: durationRegex) {
            value.removeSubrange(durationMatch.range)
        }

        value = value.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))

        if deadline, value.hasPrefix("前") {
            value.removeFirst()
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var changed = true
        while changed {
            changed = false
            for prefix in ignoredPrefixTokens where value.hasPrefix(prefix) {
                if prefix == "开" && (value.hasPrefix("开会") || value.hasPrefix("开始")) { continue }
                value.removeFirst(prefix.count)
                value = value.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
                changed = true
                break
            }
        }

        if value.hasPrefix("前") {
            value.removeFirst()
        }
        if kind == .reminder, value.hasPrefix("前") {
            value.removeFirst()
        }
        return value.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
    }
}
