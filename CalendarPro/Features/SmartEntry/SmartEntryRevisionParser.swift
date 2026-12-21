import Foundation

enum SmartEntryRevisionParser {
    private struct Intent {
        var patch = SmartEntryRevisionPatch()
        var ambiguousHour: SmartEntryAmbiguousHour?
        var changesEndTime = false
        var explicitTimeMinutes: Int?
        var changesTitle = false
        var relativeDayOffset: Int?
        var relativeMinuteOffset: Int?
    }

    static func parse(
        instruction: String,
        drafts: [SmartEntryDraft],
        selectedIDs: Set<UUID>,
        now: Date,
        calendar: Calendar,
        hourChoice: SmartEntryHourChoice? = nil
    ) -> SmartEntryRevisionOutcome {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .unchanged }

        let selectedDrafts = drafts.filter { selectedIDs.contains($0.id) }
        guard !selectedDrafts.isEmpty else { return .unsupported }

        var intent = parseIntent(text, now: now, calendar: calendar)
        guard hasChanges(intent) else { return .unsupported }

        let targetResolution = resolveTarget(text: text, drafts: selectedDrafts)
        let targetID: UUID
        switch targetResolution {
        case let .single(id):
            targetID = id
        case let .ambiguous(ids):
            return .needsTarget(ids)
        case .none:
            guard selectedDrafts.count == 1 else { return .needsTarget(selectedDrafts.map(\.id)) }
            targetID = selectedDrafts[0].id
        }

        guard let target = selectedDrafts.first(where: { $0.id == targetID }) else { return .unsupported }

        if let dayOffset = intent.relativeDayOffset {
            let baseDay = target.day ?? calendar.startOfDay(for: now)
            intent.patch.day = calendar.date(byAdding: .day, value: dayOffset, to: baseDay)
        }

        if let minuteOffset = intent.relativeMinuteOffset {
            guard let startMinutes = target.startMinutes else { return .unsupported }
            let total = startMinutes + minuteOffset
            let dayDelta = Int(floor(Double(total) / Double(24 * 60)))
            let normalized = ((total % (24 * 60)) + (24 * 60)) % (24 * 60)
            if dayDelta != 0 {
                let baseDay = intent.patch.day ?? target.day ?? calendar.startOfDay(for: now)
                intent.patch.day = calendar.date(byAdding: .day, value: dayDelta, to: baseDay)
            }
            intent.patch.startMinutes = normalized
        }

        if let ambiguous = intent.ambiguousHour {
            guard let hourChoice, let minutes = ambiguous.minutes(for: hourChoice) else {
                return .needsHourChoice(targetID: targetID, ambiguousHour: ambiguous)
            }
            intent.explicitTimeMinutes = minutes
            if !intent.changesEndTime { intent.patch.startMinutes = minutes }
        }

        if intent.changesEndTime, let endMinutes = intent.explicitTimeMinutes {
            guard let startMinutes = target.startMinutes else { return .unsupported }
            let duration: Int
            if endMinutes > startMinutes {
                duration = endMinutes - startMinutes
            } else if endMinutes == startMinutes {
                duration = 24 * 60
            } else {
                duration = 24 * 60 - startMinutes + endMinutes
            }
            guard (1...1440).contains(duration) else { return .unsupported }
            intent.patch.durationMinutes = duration
            intent.patch.startMinutes = nil
        }

        if intent.changesTitle, let title = intent.patch.title {
            guard !title.isEmpty else { return .unsupported }
        }

        guard hasChanges(intent) else { return .unsupported }
        return .patch(targetID: targetID, patch: intent.patch)
    }

    static func normalizedSummary(before: SmartEntryDraft, after: SmartEntryDraft, calendar: Calendar) -> String {
        var parts: [String] = []
        if before.title != after.title {
            parts.append(LF("Title: %@ → %@", before.title, after.title))
        }
        if before.kind != after.kind {
            parts.append(LF("Type: %@ → %@", before.kind.title, after.kind.title))
        }
        if before.startMinutes != after.startMinutes || before.includesTime != after.includesTime {
            parts.append(LF("Time: %@ → %@", afterTimeText(before), afterTimeText(after)))
        }
        if before.durationMinutes != after.durationMinutes {
            let minutes = after.durationMinutes ?? 0
            parts.append(LF("Duration updated to %d minutes", minutes))
        }
        if before.day != after.day, let afterDay = after.day {
            let format = Date.FormatStyle(date: .numeric, time: .omitted, locale: AppLocalization.locale,
                                          calendar: calendar, timeZone: calendar.timeZone)
            let original = before.day?.formatted(format) ?? L("not set")
            parts.append(original + " → " + afterDay.formatted(format))
        }
        if before.notes != after.notes {
            parts.append(L("Notes updated"))
        }
        return parts.joined(separator: " · ")
    }

    private enum TargetResolution {
        case single(UUID)
        case ambiguous([UUID])
        case none
    }

    private static func resolveTarget(text: String, drafts: [SmartEntryDraft]) -> TargetResolution {
        let normalizedInstruction = SmartEntryValidator.normalizedTitle(text)
        var exactMatches: [UUID] = []
        for draft in drafts {
            let title = SmartEntryValidator.normalizedTitle(draft.title)
            guard title.count >= 2 else { continue }
            if normalizedInstruction.contains(title) {
                exactMatches.append(draft.id)
            }
        }
        if exactMatches.count == 1 { return .single(exactMatches[0]) }
        if exactMatches.count > 1 { return .ambiguous(exactMatches) }

        let subject = subjectBeforeVerb(in: text)
        if let subject, !subject.isEmpty {
            let normalizedSubject = SmartEntryValidator.normalizedTitle(subject)
            let subjectMatches = drafts.filter { draft in
                let title = SmartEntryValidator.normalizedTitle(draft.title)
                guard !title.isEmpty, !normalizedSubject.isEmpty else { return false }
                return title.contains(normalizedSubject) || normalizedSubject.contains(title)
            }.map(\.id)
            if subjectMatches.count == 1 { return .single(subjectMatches[0]) }
            if subjectMatches.count > 1 { return .ambiguous(subjectMatches) }
        }

        return .none
    }

    private static func subjectBeforeVerb(in text: String) -> String? {
        let verbs = ["改到", "改成", "改至", "改为", "推迟", "延后", "提前", "换到", "调到", "调整到"]
        guard let range = verbs.compactMap({ text.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) else {
            return nil
        }
        var subject = String(text[..<range.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "把将让，,：: "))
        if subject.isEmpty { return nil }
        if subject.hasPrefix("把") || subject.hasPrefix("将") || subject.hasPrefix("让") {
            subject.removeFirst()
        }
        return subject
    }

    private static func parseIntent(_ text: String, now: Date, calendar: Calendar) -> Intent {
        var intent = Intent()

        if let title = parseTitleChange(text) {
            intent.patch.title = title
            intent.changesTitle = true
            return intent
        }

        if text.contains("提醒事项") || text.contains("改成提醒") || text.contains("改为提醒")
            || text.contains("变成提醒") || text.contains("转成提醒") {
            intent.patch.kind = .reminder
        } else if text.contains("改成日程") || text.contains("改为日程")
            || text.contains("变成日程") || text.contains("转成日程") {
            intent.patch.kind = .event
        }

        if let day = parseDayChange(text, now: now, calendar: calendar) {
            intent.patch.day = day
        }

        if let (dayOffset, minuteOffset) = parseRelativeShift(text) {
            intent.relativeDayOffset = dayOffset
            intent.relativeMinuteOffset = minuteOffset
        }

        if let duration = parseDurationChange(text) {
            intent.patch.durationMinutes = duration
        }

        if let parsedTime = parseTimeChange(text), let time = SmartEntryTimeParser.parse(parsedTime) {
            intent.changesEndTime = containsEndTimeCue(text)
            if let ambiguous = time.ambiguousHour {
                intent.ambiguousHour = ambiguous
            } else if let startMinutes = time.startMinutes {
                intent.explicitTimeMinutes = startMinutes
                if !intent.changesEndTime {
                    intent.patch.startMinutes = startMinutes
                }
            }
            if let timeDuration = time.durationMinutes, intent.patch.durationMinutes == nil, !intent.changesEndTime {
                intent.patch.durationMinutes = timeDuration
            }
        }

        return intent
    }

    private static func hasChanges(_ intent: Intent) -> Bool {
        intent.ambiguousHour != nil
            || intent.relativeDayOffset != nil
            || intent.relativeMinuteOffset != nil
            || intent.changesEndTime && intent.explicitTimeMinutes != nil
            || intent.patch.day != nil
            || intent.patch.startMinutes != nil
            || intent.patch.durationMinutes != nil
            || intent.patch.title != nil
            || intent.patch.kind != nil
            || intent.patch.notes != nil
    }

    private static func parseTitleChange(_ text: String) -> String? {
        let patterns = [
            #/(?:标题|名称|名字)\s*(?:改为|改成|换成|设为|叫)\s*[:：]?\s*(?<value>.+)$/#,
            #/(?:改标题|改名|重命名为)\s*[:：]?\s*(?<value>.+)$/#
        ]
        for pattern in patterns {
            if let match = text.firstMatch(of: pattern) {
                let value = String(match.output.value)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "“”\"'。"))
                if !value.isEmpty { return value }
            }
        }
        return nil
    }

    private static func parseDayChange(_ text: String, now: Date, calendar: Calendar) -> Date? {
        guard containsDateCue(text) else { return nil }
        if let parsed = SmartEntryDateParser.parseSimpleDate(text, now: now, calendar: calendar) {
            return parsed
        }
        let regex = #/(?:改到|改为|换到|调到|挪到|移到|到)\s*(?<expr>.+)$/#
        guard let match = text.firstMatch(of: regex) else { return nil }
        return SmartEntryDateParser.parseSimpleDate(String(match.output.expr), now: now, calendar: calendar)
    }

    private static func containsDateCue(_ text: String) -> Bool {
        let cues = [
            "今天", "明天", "后天", "大后天", "昨天", "下周", "本周", "这周",
            "周", "星期", "礼拜", "月", "年", "-", "/", "monday", "tuesday",
            "wednesday", "thursday", "friday", "saturday", "sunday", "tomorrow", "today"
        ]
        let lower = text.lowercased()
        return cues.contains(where: lower.contains)
    }

    private static func parseDurationChange(_ text: String) -> Int? {
        guard text.contains("时长") || text.contains("持续") || text.contains("改为")
            || text.contains("改成") || text.contains("缩短")
            || text.contains("延长") else { return nil }
        return SmartEntryDurationParser.parse(text)
    }

    private static func parseTimeChange(_ text: String) -> String? {
        if let time = SmartEntryTimeParser.parse(text) {
            return time.matchedText
        }
        return nil
    }

    private static func containsEndTimeCue(_ text: String) -> Bool {
        text.contains("结束")
    }

    private static func parseRelativeShift(_ text: String) -> (dayOffset: Int?, minuteOffset: Int?)? {
        let regex = #/(?<direction>提前|推迟|延后|往后推)\s*(?<amount>半|[0-9]{1,3}|[零一二两三四五六七八九十]{1,3})\s*(?<unit>天|个?小时|分钟)/#
        guard let match = text.firstMatch(of: regex) else { return nil }
        let rawAmount = match.output.amount
        let isHalf = rawAmount == "半"
        let amount = isHalf ? 1 : (SmartEntryNumberParser.number(rawAmount) ?? 0)
        guard amount > 0 else { return nil }
        let unit = String(match.output.unit)
        let sign = String(match.output.direction).contains("提前") ? -1 : 1
        if unit == "天" {
            guard !isHalf else { return nil }
            return (sign * amount, nil)
        }
        let minutes: Int
        if isHalf {
            minutes = 30
        } else {
            minutes = ["小时", "个小时"].contains(unit) ? amount * 60 : amount
        }
        return (nil, sign * minutes)
    }

    private static func afterTimeText(_ draft: SmartEntryDraft) -> String {
        guard let minutes = draft.startMinutes else { return L("not set") }
        return String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
}
