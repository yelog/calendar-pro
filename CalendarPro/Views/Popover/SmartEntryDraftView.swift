import SwiftUI

struct SmartEntryHourButtons: View {
    let hour: SmartEntryAmbiguousHour
    let action: (SmartEntryHourChoice) -> Void

    var body: some View {
        HStack {
            if let first = hour.firstMinutes, let second = hour.secondMinutes {
                Button(LF("AM · %@", clock(first))) { action(.first) }
                    .accessibilityIdentifier("smart-entry-am")
                Button(LF("PM · %@", clock(second))) { action(.second) }
                    .accessibilityIdentifier("smart-entry-pm")
            }
        }
        .monospacedDigit()
    }
}

private func clock(_ minutes: Int) -> String {
    String(format: "%02d:%02d", (minutes / 60) % 24, minutes % 60)
}

struct SmartEntryDraftView: View {
    @ObservedObject var model: SmartEntryPanelModel
    let draft: SmartEntryDraft
    @State private var expanded = false

    private var calendar: Calendar { model.calendar }
    private var tint: Color { draft.kind == .event ? .blue : .purple }
    private var source: SmartEntrySource? { model.catalog.source(withIdentifier: draft.sourceIdentifier) }
    private var issues: [SmartEntryValidationIssue] { model.issues(for: draft) }
    private var editing: Bool {
        expanded || model.drafts.count == 1 || issues.contains(.missingTitle)
            || issues.contains(.missingDate) || issues.contains(.missingStartTime)
            || issues.contains(.invalidDuration) || issues.contains(.invalidTime)
            || issues.contains(.confirmDate) || issues.contains(.missingSource(draft.kind))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let record = model.createdRecord(for: draft.id) {
                created(record)
            } else {
                selection
                VStack(alignment: .leading, spacing: 6) {
                    if editing {
                        fields
                    } else {
                        Button { expanded = true } label: {
                            summary
                        }
                        .buttonStyle(.plain)
                    }
                    if let original = draft.originalZonedTime {
                        Label(original, systemImage: "globe").font(.caption).foregroundStyle(.secondary)
                    }
                    if let day = draft.day {
                        SmartEntryHolidayNote(day: day, calendar: calendar, settings: model.settingsStore)
                    }
                    if !draft.unresolvedMessageDate, let ambiguity = draft.ambiguousHour {
                        warning(model.issueDescription(.ambiguousHour(ambiguity)))
                        SmartEntryHourButtons(hour: ambiguity) { model.resolveAmbiguousHour($0, for: draft.id) }
                    }
                    if draft.requiresDateConfirmation, let day = draft.day {
                        Button(L("Confirm Date")) { model.setDay(day, for: draft.id) }
                    }
                    if let issue = issues.first(where: {
                        switch $0 {
                        case .ambiguousHour, .missingMessageDate, .missingSource: false
                        default: true
                        }
                    }) {
                        warning(model.issueDescription(issue))
                        if case .ambiguousDaylightSaving = issue {
                            HStack {
                                Button(L("First occurrence")) { model.resolveDaylightSaving(.first, for: draft.id) }
                                Button(L("Second occurrence")) { model.resolveDaylightSaving(.second, for: draft.id) }
                            }
                            .controlSize(.small)
                        }
                    }
                    if let conflict = model.conflicts[draft.id]?.first {
                        if conflict.kind == .duplicate {
                            warning(L("Possible duplicate. Select it only to create another copy."))
                        } else {
                            let start = time(conflict.existingStartDate)
                            let range = conflict.existingEndDate.map { start + "–" + time($0) } ?? start
                            warning(LF("Overlaps an event at %@", range))
                        }
                    }
                    if let error = model.creationErrors[draft.id] {
                        Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red).font(.caption)
                    }
                }
                .padding(.leading, 24)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("smart-entry-draft-\(draft.sourceIndex)")
    }

    private var selection: some View {
        HStack(spacing: 6) {
            Toggle(draft.title, isOn: Binding(
                get: { draft.selected }, set: { model.setSelected($0, for: draft.id) }
            ))
            .labelsHidden().toggleStyle(.checkbox)
            .accessibilityLabel(draft.title.isEmpty ? draft.kind.title : draft.title)
            .accessibilityIdentifier("smart-entry-selected-\(draft.sourceIndex)")
            if editing {
                Image(systemName: draft.kind.symbolName).foregroundStyle(tint)
                Picker(L("Type"), selection: Binding(get: { draft.kind }, set: { model.setKind($0, for: draft.id) })) {
                    ForEach(SmartEntryKind.allCases) { kind in Text(kind.title).tag(kind) }
                }
                .labelsHidden().pickerStyle(.segmented).controlSize(.small).fixedSize()
                Spacer(minLength: 2)
                if expanded && model.drafts.count > 1 {
                    Button(L("Done")) { expanded = false }.buttonStyle(.link)
                }
            } else {
                Button { expanded = true } label: {
                    HStack(spacing: 4) {
                        Label(draft.kind.title, systemImage: draft.kind.symbolName)
                            .foregroundStyle(tint).fontWeight(.medium).fixedSize()
                        Spacer(minLength: 2)
                        Text(source?.displayTitle ?? L("Select Source")).lineLimit(1).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .font(.system(size: 12))
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(draft.title).font(.system(size: 15, weight: .medium)).lineLimit(2)
            HStack(spacing: 8) {
                if let day = draft.day { Text(dayText(day)) }
                if let start = draft.startMinutes, draft.includesTime {
                    Text(draft.kind == .event ? clock(start) + "–" + endLabel : LF("Due %@", clock(start)))
                        .monospacedDigit()
                }
            }
            if draft.usesDefaultDuration { durationHint }
            if !draft.notes.isEmpty {
                Text(draft.notes).foregroundStyle(.secondary).font(.caption).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var fields: some View {
        TextField(L("Title"), text: Binding(get: { draft.title }, set: { model.setTitle($0, for: draft.id) }), axis: .vertical)
            .lineLimit(1...3)
            .font(.system(size: 15, weight: .medium))
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("smart-entry-title-\(draft.sourceIndex)")
        if !draft.unresolvedMessageDate {
            HStack {
                CalendarComposerDateButton(title: L("Date"), date: draft.day ?? model.selectedDate, calendar: calendar) {
                    model.setDay($0, for: draft.id)
                }
                if draft.day == nil {
                    Button(L("Confirm")) { model.setDay(model.selectedDate, for: draft.id) }.controlSize(.small)
                }
            }
            if draft.kind == .reminder {
                Toggle(L("Include time"), isOn: Binding(
                    get: { draft.includesTime }, set: { model.setIncludesTime($0, for: draft.id) }
                ))
                .toggleStyle(.checkbox)
            }
            if draft.includesTime, draft.ambiguousHour == nil {
                HStack(spacing: 6) {
                    Text(draft.kind == .event ? L("Starts") : L("Due")).foregroundStyle(.secondary)
                    timePicker(end: false)
                    if draft.kind == .event, draft.startMinutes != nil {
                        Text("–")
                        timePicker(end: true)
                        if endsNextDay { Text("+1").font(.caption) }
                    } else if draft.startMinutes == nil {
                        Button(L("Confirm")) { model.setStartTime(clockDate(540), for: draft.id) }.controlSize(.small)
                    }
                }
                .monospacedDigit()
                if draft.usesDefaultDuration { durationHint }
            }
        }
        let options = model.catalog.sources(for: draft.kind)
        if options.isEmpty {
            if let title = model.sourceConnectButtonTitle(for: draft.kind) {
                Button(title) { model.connectSource(for: draft.kind) }.buttonStyle(.link)
            } else {
                warning(model.sourceAccessDescription(for: draft.kind))
            }
        } else {
            Picker(draft.kind == .event ? L("Calendar") : L("List"), selection: Binding(
                get: { source?.id }, set: { model.setSource($0, for: draft.id) }
            )) {
                if source == nil { Text(L("Select Source")).tag(String?.none) }
                ForEach(options) { option in Text(option.displayTitle).tag(Optional(option.id)) }
            }
            .controlSize(.small)
        }
        TextField(L("Notes"), text: Binding(get: { draft.notes }, set: { model.setNotes($0, for: draft.id) }), axis: .vertical)
            .lineLimit(1...4).textFieldStyle(.roundedBorder).font(.callout)
    }

    private var durationHint: some View {
        Text(L("Assuming 1 hour")).font(.caption).foregroundStyle(.secondary)
    }

    private var endMinutes: Int { (draft.startMinutes ?? 540) + (draft.durationMinutes ?? 60) }
    private var endsNextDay: Bool { endMinutes >= 1440 }
    private var endLabel: String { clock(endMinutes) + (endsNextDay ? " +1" : "") }

    private func timePicker(end: Bool) -> some View {
        let title = end ? L("Ends") : L("Starts")
        let minutes = end ? endMinutes : draft.startMinutes ?? 540
        return CalendarComposerTimeButton(title: title, date: clockDate(minutes), calendar: calendar) { hour, minute in
            let value = clockDate(hour * 60 + minute)
            if end { model.setEndTime(value, for: draft.id) } else { model.setStartTime(value, for: draft.id) }
        }
        .accessibilityLabel(title + " " + clock(minutes))
    }

    private func clockDate(_ minutes: Int) -> Date {
        calendar.date(from: DateComponents(year: 2001, month: 1, day: 15, hour: minutes / 60 % 24, minute: minutes % 60))
            ?? model.selectedDate
    }

    private func time(_ date: Date) -> String {
        clock(calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date))
    }

    private func dayText(_ day: Date) -> String {
        day.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: AppLocalization.locale,
                                      calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated))
    }

    private func warning(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.system(size: 12)).foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func created(_ record: SmartEntryCreatedRecord) -> some View {
        let hideTitle = model.settingsStore.menuBarPreferences.hideMeetingTitles
        Label(hideTitle ? record.kind.title : record.title, systemImage: "checkmark.circle.fill")
            .font(.system(size: 15, weight: .medium)).foregroundStyle(.green)
        HStack {
            Text(L("Created")).foregroundStyle(.secondary)
            Button(dayText(record.startDate)) { model.locate(record) }.buttonStyle(.link)
            if record.includesTime { Text(time(record.startDate)).monospacedDigit() }
        }
        if let issue = model.undoIssues[record.id] { warning(issue) }
    }
}

private struct SmartEntryHolidayNote: View {
    let day: Date
    let calendar: Calendar
    @ObservedObject var settings: SettingsStore
    @State private var note = ""

    private struct Request: Equatable {
        let day: Date
        let preferences: MenuBarPreferences
        let revision: Int
    }

    var body: some View {
        let request = Request(day: day, preferences: settings.menuBarPreferences, revision: settings.holidayDataRevision)
        VStack(alignment: .leading) {
            if !note.isEmpty {
                Label(note, systemImage: "calendar").font(.caption).foregroundStyle(.secondary)
            }
        }
        .task(id: request) {
            note = ""
            guard let region = request.preferences.workRegionID else { return }
            let result = await Task.detached(priority: .utility) { [calendar] in
                let resolver = HolidayResolver(registry: .live, calendar: calendar)
                let days = try? resolver.holidays(on: request.day, activeRegionIDs: [region],
                                                 enabledHolidaySetIDs: request.preferences.enabledHolidayIDs)
                return days?.filter { $0.kind != .festival }.map {
                    ($0.kind == .workingAdjustmentDay ? L("WRK") : L("OFF")) + " · " + $0.name
                }.joined(separator: " · ")
            }.value
            guard !Task.isCancelled else { return }
            note = result ?? ""
        }
    }
}
