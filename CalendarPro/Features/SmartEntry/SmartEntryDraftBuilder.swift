import Foundation

enum SmartEntryDraftBuilder {
    private static let maximumDraftCount = 3

    static func build(
        extraction: SmartEntryExtraction,
        context: SmartEntryBuildContext,
        existingDrafts: [SmartEntryDraft] = []
    ) -> SmartEntryBuildResult {
        let calendar = context.calendar
        let messageDate = context.userProvidedMessageDate.map { calendar.startOfDay(for: $0) }
            ?? SmartEntryDateParser.extractMessageDate(from: context.sourceText, now: context.now, calendar: calendar)
        let activeItems = extraction.items.filter { item in
            guard item.cancelled != true else { return false }
            if let excerpt = item.sourceText, context.sourceText.contains(excerpt) {
                return !SmartEntryBasicExtractor.shouldIgnore(excerpt)
            }
            return context.sourceText.split { $0.isNewline || "。；;".contains($0) }.contains {
                !SmartEntryBasicExtractor.shouldIgnore(String($0))
            }
        }
        let overflow = max(
            extraction.overflowCount ?? 0,
            max(0, activeItems.count - maximumDraftCount)
        )
        let selectedItems = Array(activeItems.prefix(maximumDraftCount))
        var drafts: [SmartEntryDraft] = []

        for (index, item) in selectedItems.enumerated() {
            let existing = existingDrafts.first { $0.sourceIndex == index }
            let draft = makeDraft(
                from: item,
                index: index,
                messageDate: messageDate,
                context: context,
                existing: existing,
                calendar: calendar
            )
            drafts.append(draft)
        }

        return SmartEntryBuildResult(
            drafts: drafts,
            overflowCount: overflow,
            messageDate: messageDate
        )
    }

    static func makeManualDraft(
        selectedDate: Date,
        kind: SmartEntryKind,
        catalog: SmartEntrySourceCatalog,
        calendar: Calendar
    ) -> SmartEntryDraft {
        let day = calendar.startOfDay(for: selectedDate)
        let source = catalog.sources(for: kind).first
        return SmartEntryDraft(
            sourceIndex: 0,
            kind: kind,
            title: "",
            day: day,
            includesTime: kind == .event,
            startMinutes: kind == .event ? 9 * 60 : nil,
            durationMinutes: kind == .event ? 60 : nil,
            usesDefaultDuration: kind == .event,
            sourceIdentifier: source?.id,
            selected: true
        )
    }

    private static func makeDraft(
        from item: SmartEntryExtractedItem,
        index: Int,
        messageDate: Date?,
        context: SmartEntryBuildContext,
        existing: SmartEntryDraft?,
        calendar: Calendar
    ) -> SmartEntryDraft {
        let kind = resolveKind(item)
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        var notes = item.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let excerpt = item.sourceText.flatMap { !$0.isEmpty && context.sourceText.contains($0) ? $0 : nil }
        let evidence = (excerpt ?? context.sourceText).split(whereSeparator: \.isNewline)
            .filter { SmartEntryDateParser.extractMessageDate(from: String($0), now: context.now, calendar: calendar) == nil }
            .map(String.init)
        let singleClause = evidence.count == 1 && evidence[0].dropLast().range(of: #"[。；;]"#, options: .regularExpression) == nil
            ? evidence.first : nil
        notes = notes.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.contains("://") || context.sourceText.contains($0) }
            .joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if let link = MeetingLinkDetector.findInText(singleClause ?? ""),
           !notes.contains(link.url.absoluteString) {
            let linkLine = LF("Meeting link: %@", link.url.absoluteString)
            notes = notes.isEmpty ? linkLine : "\(notes)\n\(linkLine)"
        }

        let localDate = singleClause.flatMap { SmartEntryBasicExtractor.dateToken(in: $0)?.token }
        let dateExpression = localDate ?? item.dateText.flatMap { phrase in
            context.sourceText.contains(phrase) ? phrase : nil
        }
        let dateResolution = SmartEntryDateParser.parse(
            expression: dateExpression,
            isoDate: context.origin == .screenshot && dateExpression == nil ? nil : item.date,
            now: context.now,
            origin: context.origin,
            messageDate: messageDate,
            calendar: calendar
        )

        let hasTimeCue = item.startTime != nil
            || item.endTime != nil
            || item.timeText != nil
            || item.ambiguousHour12 != nil
        let includesTime = item.includesTime ?? (kind == .event || hasTimeCue)

        var startMinutes: Int?
        var durationMinutes: Int?
        var usesDefaultDuration = false
        var ambiguousHour: SmartEntryAmbiguousHour?

        if kind == .event || includesTime {
            let timeText = item.timeText?.trimmingCharacters(in: .whitespacesAndNewlines)
            let parsedTime = singleClause.flatMap(SmartEntryTimeParser.parse) ?? timeText.flatMap(SmartEntryTimeParser.parse)
            let explicitDuration = item.durationMinutes.flatMap { (1...1440).contains($0) ? $0 : nil }

            if let parsedTime {
                if let ambiguous = parsedTime.ambiguousHour {
                    ambiguousHour = SmartEntryAmbiguousHour(
                        hour12: ambiguous.hour12,
                        minute: ambiguous.minute,
                        durationMinutes: explicitDuration ?? ambiguous.durationMinutes
                    )
                    usesDefaultDuration = explicitDuration == nil && parsedTime.durationMinutes == nil
                } else {
                    startMinutes = parsedTime.startMinutes
                    if kind == .event {
                        if let parsedDuration = parsedTime.durationMinutes {
                            durationMinutes = parsedDuration
                            usesDefaultDuration = false
                        } else if let explicitDuration, !parsedTime.endBeforeStart {
                            durationMinutes = explicitDuration
                            usesDefaultDuration = false
                        } else if !parsedTime.endBeforeStart, parsedTime.startMinutes != nil {
                            durationMinutes = 60
                            usesDefaultDuration = true
                        }
                    }
                }
            } else {
                let clockStart = SmartEntryTimeParser.parseClockTime(item.startTime)
                let clockEnd = SmartEntryTimeParser.parseClockTime(item.endTime)

                if let hour12 = item.ambiguousHour12, (1...12).contains(hour12) {
                    ambiguousHour = SmartEntryAmbiguousHour(
                        hour12: hour12,
                        minute: clockStart?.minutes ?? 0,
                        durationMinutes: explicitDuration ?? durationFrom(start: clockStart, end: clockEnd)
                    )
                    usesDefaultDuration = explicitDuration == nil && clockEnd == nil
                } else if let clockStart {
                    let start = clockStart.hours * 60 + clockStart.minutes
                    startMinutes = start
                    if kind == .event {
                        if let clockEnd {
                            let end = clockEnd.hours * 60 + clockEnd.minutes
                            if end > start {
                                durationMinutes = end - start
                            }
                        } else if let explicitDuration {
                            durationMinutes = explicitDuration
                        } else {
                            durationMinutes = 60
                            usesDefaultDuration = true
                        }
                    }
                } else if kind == .event, includesTime {
                    if let explicitDuration {
                        durationMinutes = explicitDuration
                    }
                }
            }
        }

        var draft = SmartEntryDraft(
            id: existing?.id ?? UUID(),
            sourceIndex: index,
            kind: kind,
            title: title,
            notes: notes,
            sourceExcerpt: excerpt ?? "",
            day: dateResolution.day ?? (hasTimeCue && context.origin == .typedText && dateExpression == nil && item.date == nil
                ? calendar.startOfDay(for: context.selectedDate) : nil),
            includesTime: kind == .event ? true : includesTime,
            startMinutes: startMinutes,
            durationMinutes: kind == .event ? durationMinutes : nil,
            usesDefaultDuration: kind == .event ? usesDefaultDuration : false,
            ambiguousHour: ambiguousHour,
            unresolvedMessageDate: dateResolution.needsMessageDate,
            requiresDateConfirmation: dateResolution.requiresConfirmation,
            sourceIdentifier: context.catalog.sources(for: kind).first?.id,
            selected: existing?.selected ?? true
        )

        if let clause = singleClause, let mention = SmartEntryTimeZone.parse(clause),
           mention.zone != calendar.timeZone, draft.includesTime {
            convertTime(&draft, from: mention, calendar: calendar)
        }
        if let existing {
            mergeProtectedFields(from: existing, into: &draft, catalog: context.catalog)
            if draft.sourceIdentifier == nil, context.catalog.isWritableSource(
                context.catalog.source(withIdentifier: existing.sourceIdentifier),
                for: draft.kind
            ) {
                draft.sourceIdentifier = existing.sourceIdentifier
            }
        }

        return draft
    }

    private static func convertTime(
        _ draft: inout SmartEntryDraft, from mention: SmartEntryTimeZone, calendar: Calendar
    ) {
        guard let day = draft.day, let minutes = draft.startMinutes else {
            draft.originalZonedTime = LF("Check the original time zone (%@) and enter the time in the app’s zone.", mention.label)
            draft.requiresDateConfirmation = true
            return
        }
        var source = calendar
        source.timeZone = mention.zone
        let sourceDay = CalendarItemDateResolver.rebase(day, from: calendar, to: source)
        guard case let .valid(instant) = SmartEntryValidator.resolveTime(day: sourceDay, minutes: minutes, calendar: source) else {
            draft.originalZonedTime = LF("Check the original time zone (%@) and enter the time in the app’s zone.", mention.label)
            draft.startMinutes = nil
            return
        }
        let original = day.formatted(Date.FormatStyle(date: .numeric, time: .omitted, locale: AppLocalization.locale,
                                                     calendar: calendar, timeZone: calendar.timeZone))
        draft.originalZonedTime = original + " " + String(format: "%02d:%02d", minutes / 60, minutes % 60) + " " + mention.label
        draft.day = calendar.startOfDay(for: instant)
        draft.startMinutes = calendar.component(.hour, from: instant) * 60 + calendar.component(.minute, from: instant)
    }

    private static func mergeProtectedFields(
        from existing: SmartEntryDraft,
        into draft: inout SmartEntryDraft,
        catalog: SmartEntrySourceCatalog
    ) {
        if existing.protectedFields.contains(.title) {
            draft.title = existing.title
        }
        if existing.protectedFields.contains(.kind) {
            draft.kind = existing.kind
            if draft.kind == .reminder {
                draft.durationMinutes = nil
            }
        }
        if existing.protectedFields.contains(.date) {
            draft.day = existing.day
            draft.unresolvedMessageDate = false
            draft.requiresDateConfirmation = false
        }
        if existing.protectedFields.contains(.time) {
            draft.startMinutes = existing.startMinutes
            draft.includesTime = existing.includesTime
            draft.ambiguousHour = existing.ambiguousHour
            draft.dstChoice = existing.dstChoice
        }
        if existing.protectedFields.contains(.duration), draft.kind == .event {
            draft.durationMinutes = existing.durationMinutes
            draft.usesDefaultDuration = existing.usesDefaultDuration
        }
        if existing.protectedFields.contains(.notes) {
            draft.notes = existing.notes
        }
        if existing.protectedFields.contains(.source), catalog.isWritableSource(
            catalog.source(withIdentifier: existing.sourceIdentifier),
            for: draft.kind
        ) {
            draft.sourceIdentifier = existing.sourceIdentifier
        }
        draft.protectedFields = existing.protectedFields
    }

    private static func resolveKind(_ item: SmartEntryExtractedItem) -> SmartEntryKind {
        switch item.kind?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "reminder", "task", "todo":
            return .reminder
        case "event", "calendar", "appointment":
            return .event
        default:
            break
        }

        let combined = [item.title, item.sourceText, item.timeText]
            .compactMap { $0 }
            .joined(separator: " ")
        let reminderCues = ["截止", "前提交", "前完成", "前交", "记得", "提醒我", "待办", "取件", "缴费"]
        if reminderCues.contains(where: combined.contains),
           !["会议", "评审", "面谈", "预约", "课程", "上课", "航班", "车次"].contains(where: combined.contains) {
            return .reminder
        }
        return item.timeText?.contains("前") == true ? .reminder : .event
    }

    private static func durationFrom(
        start: (hours: Int, minutes: Int)?,
        end: (hours: Int, minutes: Int)?
    ) -> Int? {
        guard let start, let end else { return nil }
        let startMinutes = start.hours * 60 + start.minutes
        let endMinutes = end.hours * 60 + end.minutes
        guard endMinutes > startMinutes else { return nil }
        return endMinutes - startMinutes
    }

}
