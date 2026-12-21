import Foundation

enum SmartEntryTimeResolution: Equatable {
    case valid(Date)
    case nonexistent
    case repeated(first: Date, second: Date)
}

enum SmartEntryValidator {
    static func issues(
        for draft: SmartEntryDraft,
        catalog: SmartEntrySourceCatalog,
        calendar: Calendar
    ) -> [SmartEntryValidationIssue] {
        var issues: [SmartEntryValidationIssue] = []

        if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(.missingTitle)
        }

        if draft.day != nil {
            if draft.requiresDateConfirmation {
                issues.append(.confirmDate)
            }
        } else if draft.unresolvedMessageDate {
            issues.append(.missingMessageDate)
        } else {
            issues.append(.missingDate)
        }

        let needsTime = draft.kind == .event || draft.includesTime
        if let ambiguousHour = draft.ambiguousHour {
            issues.append(.ambiguousHour(ambiguousHour))
        } else if needsTime {
            if let minutes = draft.startMinutes, (0...1439).contains(minutes) {
                if let day = draft.day {
                    switch resolveTime(day: day, minutes: minutes, calendar: calendar) {
                    case .valid:
                        break
                    case let .repeated(first, second):
                        if draft.dstChoice == nil {
                            issues.append(.ambiguousDaylightSaving(
                                firstOffset: calendar.timeZone.secondsFromGMT(for: first),
                                secondOffset: calendar.timeZone.secondsFromGMT(for: second)
                            ))
                        }
                    case .nonexistent:
                        issues.append(.invalidTime)
                    }
                }
            } else {
                issues.append(.missingStartTime)
            }
        }

        if draft.kind == .event, draft.startMinutes != nil, draft.ambiguousHour == nil {
            guard let duration = draft.durationMinutes, (1...1440).contains(duration) else {
                issues.append(.invalidDuration)
                return issuesWithSource(issues, draft: draft, catalog: catalog)
            }
        }

        return issuesWithSource(issues, draft: draft, catalog: catalog)
    }

    static func resolve(
        _ draft: SmartEntryDraft,
        catalog: SmartEntrySourceCatalog,
        calendar: Calendar
    ) -> SmartEntryResolvedItem? {
        guard issues(for: draft, catalog: catalog, calendar: calendar).isEmpty else {
            return nil
        }
        guard let day = draft.day, let sourceIdentifier = draft.sourceIdentifier else { return nil }

        let startDate: Date
        let endDate: Date?

        if draft.kind == .reminder, !draft.includesTime {
            startDate = calendar.startOfDay(for: day)
            endDate = nil
        } else {
            guard let minutes = draft.startMinutes,
                  case let .valid(resolvedStart) = resolveTime(
                    day: day,
                    minutes: minutes,
                    calendar: calendar,
                    repeatedChoice: draft.dstChoice
                  ) else {
                return nil
            }
            startDate = resolvedStart
            if draft.kind == .event, let duration = draft.durationMinutes {
                endDate = resolvedStart.addingTimeInterval(TimeInterval(duration * 60))
            } else {
                endDate = nil
            }
        }

        let normalizedNotes = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return SmartEntryResolvedItem(
            draftID: draft.id,
            kind: draft.kind,
            title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
            notes: normalizedNotes.isEmpty ? nil : normalizedNotes,
            calendarIdentifier: sourceIdentifier,
            startDate: startDate,
            endDate: endDate,
            includesTime: draft.kind == .event || draft.includesTime
        )
    }

    static func resolveTime(
        day: Date,
        minutes: Int,
        calendar: Calendar,
        repeatedChoice: SmartEntryDSTChoice? = nil
    ) -> SmartEntryTimeResolution {
        guard (0...1439).contains(minutes) else { return .nonexistent }
        let hour = minutes / 60
        let minute = minutes % 60
        let normalizedDay = calendar.startOfDay(for: day)

        guard
            let first = calendar.date(
                bySettingHour: hour,
                minute: minute,
                second: 0,
                of: normalizedDay,
                matchingPolicy: .strict,
                repeatedTimePolicy: .first,
                direction: .forward
            ),
            isValidWallClock(first, day: normalizedDay, hour: hour, minute: minute, calendar: calendar)
        else {
            return .nonexistent
        }

        guard
            let last = calendar.date(
                bySettingHour: hour,
                minute: minute,
                second: 0,
                of: normalizedDay,
                matchingPolicy: .strict,
                repeatedTimePolicy: .last,
                direction: .forward
            ),
            isValidWallClock(last, day: normalizedDay, hour: hour, minute: minute, calendar: calendar)
        else {
            return .valid(first)
        }

        guard first != last else { return .valid(first) }
        switch repeatedChoice {
        case .first:
            return .valid(first)
        case .second:
            return .valid(last)
        case nil:
            return .repeated(first: first, second: last)
        }
    }

    static func conflicts(
        for draft: SmartEntryDraft,
        resolved: SmartEntryResolvedItem,
        existing: [SmartEntryExistingItem],
        calendar: Calendar
    ) -> [SmartEntryConflict] {
        let normalizedDraftTitle = normalizedTitle(draft.title)
        var conflicts: [SmartEntryConflict] = []

        for item in existing where item.kind == draft.kind {
            switch draft.kind {
            case .event:
                let resolvedEnd = resolved.endDate ?? resolved.startDate.addingTimeInterval(60)
                let overlaps: Bool
                if !item.includesTime {
                    overlaps = calendar.isDate(item.startDate, inSameDayAs: resolved.startDate)
                } else {
                    let itemEnd = item.endDate ?? item.startDate.addingTimeInterval(60)
                    overlaps = resolved.startDate < itemEnd && resolvedEnd > item.startDate
                }
                guard overlaps else { continue }

                let isDuplicate = !normalizedDraftTitle.isEmpty
                    && normalizedDraftTitle == normalizedTitle(item.title)
                conflicts.append(SmartEntryConflict(
                    kind: isDuplicate ? .duplicate : .overlap,
                    existingTitle: item.title,
                    existingCalendarTitle: item.calendarTitle,
                    existingStartDate: item.startDate,
                    existingEndDate: item.endDate
                ))
            case .reminder:
                guard !normalizedDraftTitle.isEmpty,
                      normalizedDraftTitle == normalizedTitle(item.title),
                      calendar.isDate(item.startDate, inSameDayAs: resolved.startDate)
                else { continue }
                if draft.includesTime, item.includesTime,
                   abs(item.startDate.timeIntervalSince(resolved.startDate)) > 60 {
                    continue
                }
                conflicts.append(SmartEntryConflict(
                    kind: .duplicate,
                    existingTitle: item.title,
                    existingCalendarTitle: item.calendarTitle,
                    existingStartDate: item.startDate,
                    existingEndDate: nil
                ))
            }
        }

        return conflicts.sorted { lhs, rhs in
            if lhs.kind != rhs.kind { return lhs.kind == .duplicate }
            return lhs.existingStartDate < rhs.existingStartDate
        }
    }

    static func apply(
        _ patch: SmartEntryRevisionPatch,
        to draft: inout SmartEntryDraft,
        calendar: Calendar
    ) {
        if let day = patch.day {
            draft.markProtected(.date)
            draft.day = calendar.startOfDay(for: day)
            draft.unresolvedMessageDate = false
            draft.requiresDateConfirmation = false
            draft.dstChoice = nil
        }
        if let kind = patch.kind {
            draft.kind = kind
            if kind == .reminder {
                draft.durationMinutes = nil
                draft.usesDefaultDuration = false
                draft.includesTime = draft.startMinutes != nil
            } else {
                draft.includesTime = true
                if draft.durationMinutes == nil {
                    draft.durationMinutes = 60
                    draft.usesDefaultDuration = true
                }
            }
        }
        if let startMinutes = patch.startMinutes {
            draft.includesTime = true
            draft.startMinutes = startMinutes
            draft.ambiguousHour = nil
            draft.dstChoice = nil
            if draft.kind == .event, draft.durationMinutes == nil {
                draft.durationMinutes = 60
                draft.usesDefaultDuration = true
            }
        }
        if let duration = patch.durationMinutes, draft.kind == .event {
            draft.durationMinutes = min(max(duration, 1), 1440)
            draft.usesDefaultDuration = false
        }
        if let title = patch.title {
            draft.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let notes = patch.notes {
            draft.notes = notes
        }
    }

    static func normalizedTitle(_ title: String) -> String {
        let folded = title.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "zh_Hans")
        )
        return folded
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }

    private static func issuesWithSource(
        _ issues: [SmartEntryValidationIssue],
        draft: SmartEntryDraft,
        catalog: SmartEntrySourceCatalog
    ) -> [SmartEntryValidationIssue] {
        var result = issues
        let source = catalog.source(withIdentifier: draft.sourceIdentifier)
        if !catalog.isWritableSource(source, for: draft.kind) {
            result.append(.missingSource(draft.kind))
        }
        return result
    }

    private static func isValidWallClock(
        _ date: Date,
        day: Date,
        hour: Int,
        minute: Int,
        calendar: Calendar
    ) -> Bool {
        guard calendar.isDate(date, inSameDayAs: day) else { return false }
        let components = calendar.dateComponents([.hour, .minute, .second], from: date)
        return components.hour == hour && components.minute == minute && components.second == 0
    }
}
