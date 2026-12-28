import SwiftUI
import EventKit

private enum ComposerMeasuredRegion: Hashable {
    case header
    case content
    case footer
}

private struct ComposerRegionHeightsPreferenceKey: PreferenceKey {
    static var defaultValue: [ComposerMeasuredRegion: CGFloat] { [:] }

    static func reduce(value: inout [ComposerMeasuredRegion: CGFloat], nextValue: () -> [ComposerMeasuredRegion: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

enum CalendarItemDraftKind {
    case event
    case reminder
    case smartEntry

    var title: String {
        switch self {
        case .event: L("Unsaved event")
        case .reminder: L("Unsaved reminder")
        case .smartEntry: L("Smart Entry draft")
        }
    }
}

/// The form owns its input. The window controls visibility and the available screen height.
@MainActor
final class CalendarItemComposerSession: ObservableObject {
    @Published var maximumHeight: CGFloat
    @Published var isSuspended = false
    weak var smartEntry: SmartEntryPanelModel?
    var kind: CalendarItemDraftKind = .event
    let onCollapse: () -> Void

    init(maximumHeight: CGFloat, onCollapse: @escaping () -> Void) {
        self.maximumHeight = maximumHeight
        self.onCollapse = onCollapse
    }
}

enum CalendarItemComposerMode {
    case create(
        kind: CalendarItemCreationKind,
        selectedDate: Date,
        initialTimeRange: CalendarItemCreationTimeRange?
    )
    case editEvent(EKEvent)
    case editReminder(EKReminder)
}

struct CalendarItemComposerView: View {
    let mode: CalendarItemComposerMode
    let eventCalendars: [EKCalendar]
    let reminderCalendars: [EKCalendar]
    let onSaveEvent: (CalendarEventCreationRequest) throws -> Void
    let onSaveReminder: (ReminderCreationRequest) throws -> Void
    let onClose: () -> Void
    @ObservedObject private var session: CalendarItemComposerSession
    let onPreferredHeightChange: ((CGFloat) -> Void)?
    private let onDraftChange: ((Bool) -> Void)?
    @State private var confirmingDiscard = false

    @State private var selectedKind: CalendarItemCreationKind
    @State private var title: String = ""
    @State private var reviewedTitle: String?
    @State private var selectedEventCalendarIdentifier: String
    @State private var selectedReminderCalendarIdentifier: String
    @State private var schedule: CalendarEventScheduleDraft
    @State private var dueDate: Date
    @State private var reminderIncludesTime: Bool = true
    @State private var notes: String = ""
    @State private var validationMessage: String?
    @State private var isSaving = false
    @State private var showingSmartEntry = false
    @State private var formatters: ScheduleFormatters
    @FocusState private var focusedField: FocusedField?

    let editingCalendar: Calendar
    private let smartEntry: SmartEntryContext?
    private let settingsStore: SettingsStore?
    private let initialValues: InitialValues
    private var isAllDay: Bool { schedule.isAllDay }

    private struct ScheduleFormatters {
        let locale: Locale
        let calendar: Calendar
        let date: DateFormatter
        let time: DateFormatter

        init(calendar: Calendar) {
            let locale = AppLocalization.locale
            self.locale = locale
            self.calendar = calendar

            let date = DateFormatter()
            date.locale = locale
            date.calendar = calendar
            date.timeZone = calendar.timeZone
            date.setLocalizedDateFormatFromTemplate("yMMMdEEE")
            self.date = date

            let time = DateFormatter()
            time.locale = locale
            time.calendar = calendar
            time.timeZone = calendar.timeZone
            time.dateFormat = "HH:mm"
            self.time = time
        }
    }

    private enum FocusedField: Hashable {
        case title
        case timeToggle
        case startDate
        case startTime
        case endDate
        case endTime
        case calendar
        case notes
        case actions
    }

    init(
        mode: CalendarItemComposerMode,
        eventCalendars: [EKCalendar],
        reminderCalendars: [EKCalendar],
        calendar: Calendar = .autoupdatingCurrent,
        settingsStore: SettingsStore? = nil,
        smartEntry: SmartEntryContext? = nil,
        maximumHeight: CGFloat = 700,
        onPreferredHeightChange: ((CGFloat) -> Void)? = nil,
        onDraftChange: ((Bool) -> Void)? = nil,
        session: CalendarItemComposerSession? = nil,
        onSaveEvent: @escaping (CalendarEventCreationRequest) throws -> Void,
        onSaveReminder: @escaping (ReminderCreationRequest) throws -> Void,
        onClose: @escaping () -> Void
    ) {
        self.mode = mode
        self.eventCalendars = eventCalendars
        self.reminderCalendars = reminderCalendars
        self.settingsStore = settingsStore
        self.smartEntry = smartEntry
        _showingSmartEntry = State(initialValue: smartEntry?.input != nil)
        self.session = session ?? CalendarItemComposerSession(maximumHeight: maximumHeight, onCollapse: onClose)
        self.onPreferredHeightChange = onPreferredHeightChange
        self.onDraftChange = onDraftChange
        self.onSaveEvent = onSaveEvent
        self.onSaveReminder = onSaveReminder
        self.onClose = onClose

        // Resolve autoupdating zones once so a later settings change cannot reinterpret this draft.
        var editingCalendar = calendar
        editingCalendar.timeZone = TimeZone(identifier: calendar.timeZone.identifier)
            ?? TimeZone(secondsFromGMT: calendar.timeZone.secondsFromGMT())!
        self.editingCalendar = editingCalendar
        _formatters = State(initialValue: ScheduleFormatters(calendar: editingCalendar))

        let initialValues = Self.initialValues(
            for: mode,
            eventCalendars: eventCalendars,
            reminderCalendars: reminderCalendars,
            calendar: editingCalendar
        )
        self.initialValues = initialValues
        _selectedKind = State(initialValue: initialValues.kind)
        _title = State(initialValue: initialValues.title)
        _selectedEventCalendarIdentifier = State(initialValue: initialValues.eventCalendarIdentifier)
        _selectedReminderCalendarIdentifier = State(initialValue: initialValues.reminderCalendarIdentifier)
        _schedule = State(initialValue: CalendarEventScheduleDraft(
            startDate: initialValues.startDate,
            endDate: initialValues.endDate,
            isAllDay: initialValues.isAllDay,
            calendar: editingCalendar
        ))
        _dueDate = State(initialValue: initialValues.dueDate)
        _reminderIncludesTime = State(initialValue: initialValues.reminderIncludesTime)
        _notes = State(initialValue: initialValues.notes)
    }

    private var hasManualChanges: Bool {
        title != initialValues.title || notes != initialValues.notes
            || selectedEventCalendarIdentifier != initialValues.eventCalendarIdentifier
            || selectedReminderCalendarIdentifier != initialValues.reminderCalendarIdentifier
            || !initialValues.matchesEventSchedule(schedule) || schedule.inputError != nil
            || !initialValues.matchesReminderSchedule(dueDate: dueDate, includesTime: reminderIncludesTime)
    }

    var body: some View {
        if showingSmartEntry, let smartEntry, case let .create(_, selectedDate, _) = mode {
            SmartEntryPanelView(
                context: smartEntry,
                selectedDate: selectedDate,
                calendar: editingCalendar,
                eventCalendars: eventCalendars.map(\.calendarIdentifier),
                reminderCalendars: reminderCalendars.map(\.calendarIdentifier),
                session: session,
                onPreferredHeightChange: onPreferredHeightChange,
                onDraftChange: { hasSmartDraft in
                    // A manual draft can still be waiting behind Smart Entry.
                    session.kind = .smartEntry
                    onDraftChange?(hasManualChanges || hasSmartDraft)
                },
                onCancel: {
                    if smartEntry.input == nil {
                        showingSmartEntry = false
                    } else {
                        onClose()
                    }
                },
                onFinish: onClose
            )
        } else {
            manualComposer
                .onChange(of: hasManualChanges, initial: true) { _, _ in reportManualDraft() }
        }
    }

    private func reportManualDraft() {
        session.kind = selectedKind == .event ? .event : .reminder
        onDraftChange?(hasManualChanges)
    }

    private var manualComposer: some View {
        ComposerSurface(
            maximumHeight: session.maximumHeight,
            onPreferredHeightChange: onPreferredHeightChange,
            header: header.disabled(confirmingDiscard),
            content: content.disabled(confirmingDiscard),
            footer: footer
        )
        .environment(\.calendar, editingCalendar)
        .environment(\.timeZone, editingCalendar.timeZone)
        .onAppear {
            DispatchQueue.main.async {
                focusedField = .title
            }
        }
        .onChange(of: session.isSuspended) { _, _ in confirmingDiscard = false }
        .onChange(of: selectedKind) { _, _ in
            reportManualDraft()
            reviewedTitle = nil
            validationMessage = nil
        }
        .onChange(of: title) { _, newTitle in
            if reviewedTitle != newTitle { reviewedTitle = nil }
            validationMessage = nil
        }
        .onChange(of: selectedCalendarIdentifier) { _, _ in validationMessage = nil }
        .onChange(of: schedule) { _, _ in validationMessage = nil }
        .onChange(of: AppLocalization.locale.identifier) { _, _ in
            formatters = ScheduleFormatters(calendar: editingCalendar)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(headerTitle)
                    .font(.system(size: 17, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                if showsKindPicker {
                    Picker(L("Type"), selection: $selectedKind) {
                        ForEach(availableKinds, id: \.self) { kind in
                            Text(kind == .event ? L("Event") : L("Reminder")).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityLabel(L("Type"))
                    .accessibilityIdentifier("calendar-item-composer-kind")
                    Divider().frame(height: 16)
                }
                Button(action: session.onCollapse) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 26, height: 28)
                        .contentShape(Rectangle())
                        .themeControlGlass(interactive: true, in: Circle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(confirmingDiscard ? nil : .cancelAction)
                .accessibilityLabel(hasManualChanges ? L("Close and Keep Draft") : L("Close"))
                .help(hasManualChanges ? L("Close and Keep Draft") : L("Close"))
                .accessibilityIdentifier("calendar-item-composer-close-button")
            }

            TextField(
                L("Title"),
                text: $title,
                prompt: Text(isEditing ? L("Title") : L("Title, e.g. 15:30 Team meeting"))
                    .foregroundColor(.secondary)
            )
            .textFieldStyle(.plain)
            .font(.system(size: 15, weight: .medium))
            .focused($focusedField, equals: .title)
            .onSubmit(submit)
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.primary.opacity(0.055))
                    .onTapGesture { focusedField = .title }
                    .accessibilityHidden(true)
            }
            .overlay {
                if focusedField == .title {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityIdentifier("calendar-item-composer-title-field")

            if !isEditing, smartEntry != nil {
                Button {
                    showingSmartEntry = true
                } label: {
                    Label(L("New from Text or Screenshot…"), systemImage: "text.viewfinder")
                }
                .buttonStyle(.link)
                .font(.system(size: 12))
                .accessibilityIdentifier("calendar-item-composer-smart-entry")
            }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            if selectedKind == .event {
                eventFields
            } else {
                reminderFields
            }

            Divider()
            calendarPicker
            Divider()
            notesField

            if let validationMessage {
                Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("calendar-item-composer-validation-error")
            }
        }
    }

    private var notesField: some View {
        HStack(alignment: .top, spacing: 4) {
            Image(systemName: "note.text")
                .foregroundStyle(focusedField == .notes ? Color.accentColor : .secondary)
                .frame(width: 16, height: 18)
                .accessibilityHidden(true)
            TextEditor(text: $notes)
                .frame(height: 64)
                .focused($focusedField, equals: .notes)
                .scrollContentBackground(.hidden)
                .scrollIndicators(notes.isEmpty ? .hidden : .automatic)
                .accessibilityLabel(L("Notes"))
                .accessibilityIdentifier("calendar-item-composer-notes-field")
                .overlay(alignment: .topLeading) {
                    if notes.isEmpty {
                        Text(L("Notes"))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        }
        .font(.system(size: 13))
    }

    private var eventFields: some View {
        VStack(alignment: .leading, spacing: 0) {
            eventScheduleFields
            if let settingsStore {
                RegionalHolidayNotice(
                    day: editingCalendar.startOfDay(for: schedule.startDate),
                    calendar: editingCalendar,
                    settingsStore: settingsStore
                )
            }
        }
    }

    private var eventScheduleFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            scheduleHeader(
                toggleTitle: L("All Day"),
                isOn: Binding(get: { schedule.isAllDay }, set: setAllDay)
            )
            scheduleRow(L("Start")) {
                CalendarComposerDateButton(
                    title: L("Start Date"),
                    date: schedule.startDate,
                    calendar: editingCalendar,
                    onSelectDate: setStartDay
                )
                .focused($focusedField, equals: .startDate)

                if !isAllDay {
                    CalendarComposerTimeButton(
                        title: L("Start Time"),
                        date: schedule.startDate,
                        calendar: editingCalendar,
                        onSelectTime: setStartTime
                    )
                    .focused($focusedField, equals: .startTime)
                }
            }

            scheduleRow(L("End")) {
                CalendarComposerDateButton(
                    title: L("End Date"),
                    date: schedule.isAllDay ? (schedule.displayedEndDate ?? schedule.endDate) : schedule.endDate,
                    calendar: editingCalendar,
                    onSelectDate: setEndDay
                )
                .focused($focusedField, equals: .endDate)

                if !isAllDay {
                    CalendarComposerTimeButton(
                        title: L("End Time"),
                        date: schedule.endDate,
                        calendar: editingCalendar,
                        onSelectTime: setEndTime
                    )
                    .focused($focusedField, equals: .endTime)
                }
            }

            if let inputError = schedule.inputError {
                scheduleErrorLabel(inputError.localizedDescription)
            } else if let scheduleError = schedule.validationError {
                scheduleErrorLabel(scheduleError.localizedDescription)
            }
        }
    }

    private func scheduleErrorLabel(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 11))
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("calendar-item-composer-schedule-error")
            .accessibilityValue(message)
    }

    private func allDayRangeSummary(for dayCount: Int) -> String {
        dayCount == 1 ? L("1 day inclusive") : LF("%d days inclusive", dayCount)
    }

    private var reminderFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            scheduleHeader(toggleTitle: L("Include Time"), isOn: $reminderIncludesTime)
            scheduleRow(L("Date")) {
                CalendarComposerDateButton(
                    title: L("Date"),
                    date: $dueDate,
                    calendar: editingCalendar
                )
                .focused($focusedField, equals: .startDate)

                if reminderIncludesTime {
                    CalendarComposerTimeButton(
                        title: L("Time"),
                        date: $dueDate,
                        calendar: editingCalendar
                    )
                    .focused($focusedField, equals: .startTime)
                }
            }
        }
    }

    private func scheduleHeader(toggleTitle: String, isOn: Binding<Bool>) -> some View {
        let summary = formattedScheduleSummary
        return HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "clock")
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                let heading = Text(L("Time")).fontWeight(.semibold)
                if let duration = scheduleDuration {
                    let detail = Text(duration).font(.system(size: 11)).foregroundStyle(.secondary)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            heading
                            detail
                        }
                        .fixedSize()
                        detail.fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    heading
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(L("Time"))
            .accessibilityValue(summary)
            .accessibilityIdentifier("calendar-item-composer-schedule-summary")
            .help(summary)
            Spacer(minLength: 0)
            Toggle(toggleTitle, isOn: isOn)
                .font(.system(size: 12))
                .toggleStyle(.switch)
                .controlSize(.small)
                .fixedSize()
                .focused($focusedField, equals: .timeToggle)
                .accessibilityIdentifier(selectedKind == .event
                    ? "calendar-item-composer-all-day-toggle" : "calendar-item-composer-include-time-toggle")
        }
        .font(.system(size: 13))
        .frame(minHeight: 24)
    }

    private var scheduleDuration: String? {
        guard selectedKind == .event, schedule.inputError == nil, schedule.validationError == nil else { return nil }
        if isAllDay { return schedule.coveredDayCount.map(allDayRangeSummary(for:)) }
        let seconds = schedule.endDate.timeIntervalSince(schedule.startDate)
        return Duration.seconds(seconds).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated).locale(formatters.locale)
        )
    }

    private func scheduleRow<Fields: View>(_ title: String, @ViewBuilder fields: () -> Fields) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(minWidth: 32, alignment: .leading)
                .fixedSize()
                .accessibilityHidden(true)
            fields()
        }
    }

    @ViewBuilder private var footer: some View {
        if confirmingDiscard {
            VStack(alignment: .leading, spacing: 8) {
                Divider()
                Text(L("Discard unsaved content? Saved items will stay."))
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(L("Keep Editing")) { confirmingDiscard = false }
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(L("Discard Changes"), role: .destructive, action: onClose)
                        .accessibilityIdentifier("calendar-item-composer-confirm-discard")
                }
            }
        } else {
            saveActions
        }
    }

    private var saveActions: some View {
        let preview = pendingEntry
        return VStack(alignment: .leading, spacing: 10) {
            Divider()
            if let preview {
                quickEntrySummary(preview)
            }
            HStack(spacing: 8) {
                if preview == nil {
                    editingTimeZone
                }
                Spacer(minLength: 0)
                Button(hasManualChanges ? L("Discard…") : L("Cancel")) {
                    if hasManualChanges {
                        confirmingDiscard = true
                    } else {
                        onClose()
                    }
                }
                .accessibilityIdentifier("calendar-item-composer-cancel")

                if preview != nil {
                    Button(L("Keep Original")) { reviewedTitle = title }
                        .accessibilityIdentifier("calendar-item-composer-keep-original")
                    Button(L("Apply Time"), action: submit)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(focusedField == .title ? nil : .defaultAction)
                        .accessibilityIdentifier("calendar-item-composer-apply-quick-entry")
                } else {
                    Button(action: submit) {
                        if isSaving {
                            ProgressView()
                                .scaleEffect(0.65)
                                .frame(width: 42)
                        } else {
                            Text(saveButtonTitle)
                                .frame(minWidth: 42)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(focusedField == .title ? nil : .defaultAction)
                    .accessibilityIdentifier("calendar-item-composer-save-button")
                    .disabled(!canSave)
                    .focused($focusedField, equals: .actions)
                }
            }
        }
    }

    private var editingTimeZone: some View {
        let identifier = editingCalendar.timeZone.identifier
        let label = LF("Editing Time Zone: %@", identifier)
        return HStack(spacing: 5) {
            Image(systemName: "globe")
            Text(verbatim: AppTimeZoneCatalog.localizedName(for: identifier, locale: formatters.locale))
                .lineLimit(1)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
        .accessibilityIdentifier("calendar-item-composer-time-zone")
        .help(label)
    }

    private var calendarPicker: some View {
        let isEvent = selectedKind == .event
        let title = isEvent ? L("Calendar") : L("List")
        let calendars = isEvent ? eventCalendars : reminderCalendars
        let selection = isEvent ? $selectedEventCalendarIdentifier : $selectedReminderCalendarIdentifier
        let selected = calendars.first { $0.calendarIdentifier == selection.wrappedValue }
        let fullName = selected.map(calendarPickerDisplayText(for:)) ?? ""
        return Menu {
            Picker(title, selection: selection) {
                ForEach(calendars, id: \.calendarIdentifier) { calendar in
                    Text(calendarPickerDisplayText(for: calendar))
                        .tag(calendar.calendarIdentifier)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isEvent ? "calendar" : "list.bullet")
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(title)
                    .fontWeight(.semibold)
                    .fixedSize()
                Spacer(minLength: 0)
                if let selected {
                    let context = selected.calendarContextPresentation
                    VStack(alignment: .trailing, spacing: 2) {
                        HStack(spacing: 6) {
                            if let color = selected.cgColor {
                                Circle().fill(Color(cgColor: color)).frame(width: 8, height: 8)
                            }
                            Text(verbatim: context.calendarTitle)
                        }
                        if let account = context.accountTitle {
                            Text(verbatim: account)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .truncationMode(.middle)
                        }
                    }
                    .lineLimit(1)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 13))
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .focused($focusedField, equals: .calendar)
        .help(fullName)
        .accessibilityLabel(title)
        .accessibilityValue(fullName)
        .accessibilityIdentifier("calendar-item-composer-calendar")
    }

    private func calendarPickerDisplayText(for calendar: EKCalendar) -> String {
        let presentation = calendar.calendarContextPresentation
        guard let accountTitle = presentation.accountTitle else {
            return presentation.calendarTitle
        }
        return "\(presentation.calendarTitle) · \(accountTitle)"
    }

    private var availableKinds: [CalendarItemCreationKind] {
        if isEditing {
            return [selectedKind]
        }

        var kinds: [CalendarItemCreationKind] = []
        if !eventCalendars.isEmpty {
            kinds.append(.event)
        }
        if !reminderCalendars.isEmpty {
            kinds.append(.reminder)
        }
        return kinds
    }

    private var isEditing: Bool {
        switch mode {
        case .create:
            return false
        case .editEvent, .editReminder:
            return true
        }
    }

    private var showsKindPicker: Bool {
        !isEditing && availableKinds.count > 1
    }

    private var headerTitle: String {
        switch mode {
        case .create:
            if showsKindPicker { return L("New Item") }
            return selectedKind == .event ? L("New Event") : L("New Reminder")
        case .editEvent:
            return L("Edit Event")
        case .editReminder:
            return L("Edit Reminder")
        }
    }

    private var saveButtonTitle: String {
        isEditing ? L("Update") : L("Save")
    }

    private var selectedCalendarIdentifier: String {
        switch selectedKind {
        case .event:
            return selectedEventCalendarIdentifier
        case .reminder:
            return selectedReminderCalendarIdentifier
        }
    }

    private var canSave: Bool {
        guard !isSaving,
              !selectedCalendarIdentifier.isEmpty,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }

        guard selectedKind == .event else { return true }
        return schedule.validationError == nil && schedule.inputError == nil
    }

    private var formattedScheduleSummary: String {
        if selectedKind == .reminder {
            let dateText = formatters.date.string(from: dueDate)
            guard reminderIncludesTime else { return dateText }
            return "\(dateText) · \(formatters.time.string(from: dueDate))"
        }
        return eventSummary(schedule)
    }

    private var pendingEntry: QuickEntrySuggestion? {
        guard !isEditing else { return nil }
        return QuickEntryParser.pendingSuggestion(
            title, reviewedTitle: reviewedTitle, kind: selectedKind,
            selectedDate: selectedKind == .event ? schedule.startDate : dueDate,
            calendar: editingCalendar
        )
    }

    private func quickEntrySummary(_ suggestion: QuickEntrySuggestion) -> some View {
        let summary = selectedKind == .event
            ? eventSummary(suggestion.applying(to: schedule))
            : "\(formatters.date.string(from: suggestion.startDate)) · \(formatters.time.string(from: suggestion.startDate))"

        return VStack(alignment: .leading, spacing: 3) {
            Label(L("Detected time · Review before saving"), systemImage: "calendar.badge.clock")
                .foregroundStyle(Color.accentColor)
            Text(verbatim: summary)
                .fontWeight(.medium)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: suggestion.title)
                    .lineLimit(2)
                    .help(suggestion.title)
                Spacer(minLength: 0)
                editingTimeZone
            }
        }
        .font(.system(size: 12))
        .accessibilityIdentifier("calendar-item-composer-quick-entry-preview")
    }

    private func eventSummary(_ schedule: CalendarEventScheduleDraft) -> String {
        let isAllDay = schedule.isAllDay
        let visibleEndDate = isAllDay ? (schedule.displayedEndDate ?? schedule.endDate) : schedule.endDate
        let dateText: String
        if editingCalendar.isDate(schedule.startDate, inSameDayAs: visibleEndDate) {
            dateText = formatters.date.string(from: schedule.startDate)
        } else {
            dateText = "\(formatters.date.string(from: schedule.startDate)) – \(formatters.date.string(from: visibleEndDate))"
        }

        if isAllDay {
            let summary = schedule.coveredDayCount.map(allDayRangeSummary(for:))
            return [dateText, L("All Day"), summary].compactMap { $0 }.joined(separator: " · ")
        }

        let timeRange = "\(formatters.time.string(from: schedule.startDate))–\(formatters.time.string(from: schedule.endDate))"
        return "\(dateText) · \(timeRange)"
    }

    private func setStartDay(_ day: Date) throws {
        try applyScheduleChange { try $0.setStartDay(day) }
    }

    private func setEndDay(_ day: Date) throws {
        try applyScheduleChange { try $0.setEndDay(day) }
    }

    private func setStartTime(hour: Int, minute: Int) throws {
        try applyScheduleChange { try $0.setStartTime(hour: hour, minute: minute) }
    }

    private func setEndTime(hour: Int, minute: Int) throws {
        try applyScheduleChange { try $0.setEndTime(hour: hour, minute: minute) }
    }

    private func setAllDay(_ isAllDay: Bool) {
        try? applyScheduleChange { try $0.setAllDay(isAllDay) }
    }

    private func applyScheduleChange(_ update: (inout CalendarEventScheduleDraft) throws -> Void) throws {
        var updatedSchedule = schedule
        do {
            try update(&updatedSchedule)
            updatedSchedule.setInputError(nil)
            schedule = updatedSchedule
            validationMessage = nil
        } catch {
            setScheduleInputError(error)
            throw error
        }
    }

    private func setScheduleInputError(_ error: Error) {
        var updatedSchedule = schedule
        updatedSchedule.setInputError(error as? CalendarEventScheduleError ?? .unableToCalculateDates)
        schedule = updatedSchedule
    }

    struct InitialValues {
        let kind: CalendarItemCreationKind
        let selectedDate: Date
        let title: String
        let eventCalendarIdentifier: String
        let reminderCalendarIdentifier: String
        let startDate: Date
        let endDate: Date
        let isAllDay: Bool
        let dueDate: Date
        let reminderIncludesTime: Bool
        let notes: String

        func matchesEventSchedule(_ schedule: CalendarEventScheduleDraft) -> Bool {
            startDate == schedule.startDate
                && endDate == schedule.endDate
                && isAllDay == schedule.isAllDay
        }

        func matchesReminderSchedule(dueDate: Date, includesTime: Bool) -> Bool {
            self.dueDate == dueDate && reminderIncludesTime == includesTime
        }
    }

    static func initialValues(
        for mode: CalendarItemComposerMode,
        eventCalendars: [EKCalendar],
        reminderCalendars: [EKCalendar],
        calendar: Calendar = .autoupdatingCurrent,
        now: Date = Date()
    ) -> InitialValues {
        let eventCalendarID = eventCalendars.first?.calendarIdentifier ?? ""
        let reminderCalendarID = reminderCalendars.first?.calendarIdentifier ?? ""

        switch mode {
        case .create(let kind, let selectedDate, let initialTimeRange):
            let eventRequest = CalendarEventCreationRequest.makeDefault(
                selectedDate: selectedDate,
                calendarIdentifier: eventCalendarID,
                calendar: calendar,
                now: now
            )
            let reminderRequest = ReminderCreationRequest.makeDefault(
                selectedDate: selectedDate,
                calendarIdentifier: reminderCalendarID,
                calendar: calendar,
                now: now
            )

            return InitialValues(
                kind: kind,
                selectedDate: selectedDate,
                title: "",
                eventCalendarIdentifier: eventCalendarID,
                reminderCalendarIdentifier: reminderCalendarID,
                startDate: initialTimeRange?.startDate ?? eventRequest.startDate,
                endDate: initialTimeRange?.endDate ?? eventRequest.endDate,
                isAllDay: eventRequest.isAllDay,
                dueDate: initialTimeRange?.startDate ?? reminderRequest.dueDate,
                reminderIncludesTime: initialTimeRange != nil || reminderRequest.includesTime,
                notes: ""
            )
        case .editEvent(let event):
            let eventRequest = CalendarEventCreationRequest.makeEditing(event, calendar: calendar)
            let reminderRequest = ReminderCreationRequest.makeDefault(
                selectedDate: eventRequest.startDate,
                calendarIdentifier: reminderCalendarID,
                calendar: calendar,
                now: now
            )

            return InitialValues(
                kind: .event,
                selectedDate: eventRequest.startDate,
                title: eventRequest.title,
                eventCalendarIdentifier: eventRequest.calendarIdentifier,
                reminderCalendarIdentifier: reminderCalendarID,
                startDate: eventRequest.startDate,
                endDate: eventRequest.endDate,
                isAllDay: eventRequest.isAllDay,
                dueDate: reminderRequest.dueDate,
                reminderIncludesTime: reminderRequest.includesTime,
                notes: eventRequest.notes ?? ""
            )
        case .editReminder(let reminder):
            let reminderRequest = ReminderCreationRequest.makeEditing(reminder, calendar: calendar)
            let eventRequest = CalendarEventCreationRequest.makeDefault(
                selectedDate: reminderRequest.dueDate,
                calendarIdentifier: eventCalendarID,
                calendar: calendar,
                now: now
            )

            return InitialValues(
                kind: .reminder,
                selectedDate: reminderRequest.dueDate,
                title: reminderRequest.title,
                eventCalendarIdentifier: eventCalendarID,
                reminderCalendarIdentifier: reminderRequest.calendarIdentifier,
                startDate: eventRequest.startDate,
                endDate: eventRequest.endDate,
                isAllDay: eventRequest.isAllDay,
                dueDate: reminderRequest.dueDate,
                reminderIncludesTime: reminderRequest.includesTime,
                notes: reminderRequest.notes ?? ""
            )
        }
    }

    private func submit() {
        // Let the native field editor commit a candidate first. A single Return can
        // apply a suggestion or save an already reviewed draft, never both.
        guard !isSaving, (NSApp.keyWindow?.firstResponder as? NSTextInputClient)?.hasMarkedText() != true else { return }
        if let suggestion = pendingEntry {
            reviewedTitle = suggestion.title
            title = suggestion.title
            if selectedKind == .event {
                schedule = suggestion.applying(to: schedule)
            } else {
                dueDate = suggestion.startDate
                reminderIncludesTime = true
            }
            return
        }
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedTitle.isEmpty else {
            validationMessage = L("Title is required.")
            return
        }

        guard !selectedCalendarIdentifier.isEmpty else {
            validationMessage = selectedKind == .event
                ? L("No writable calendar is available.")
                : L("No writable reminder list is available.")
            return
        }

        if selectedKind == .event {
            guard schedule.inputError == nil else {
                validationMessage = schedule.inputError?.localizedDescription
                return
            }
            guard schedule.validationError == nil else {
                validationMessage = schedule.validationError?.localizedDescription
                return
            }
        }

        isSaving = true
        validationMessage = nil

        do {
            switch selectedKind {
            case .event:
                let request = try CalendarEventCreationRequest.make(
                    title: normalizedTitle,
                    calendarIdentifier: selectedEventCalendarIdentifier,
                    schedule: schedule,
                    notes: notes,
                    calendar: editingCalendar,
                    datesChanged: !isEditing || !initialValues.matchesEventSchedule(schedule)
                )
                try onSaveEvent(request)
            case .reminder:
                try onSaveReminder(
                    ReminderCreationRequest(
                        title: normalizedTitle,
                        calendarIdentifier: selectedReminderCalendarIdentifier,
                        dueDate: dueDate,
                        includesTime: reminderIncludesTime,
                        notes: notes,
                        calendar: editingCalendar,
                        datesChanged: !isEditing || !initialValues.matchesReminderSchedule(
                            dueDate: dueDate,
                            includesTime: reminderIncludesTime
                        )
                    )
                )
            }
            onClose()
        } catch {
            validationMessage = error.localizedDescription
        }

        isSaving = false
    }

}

struct ComposerSurface<Header: View, Content: View, Footer: View>: View {
    let maximumHeight: CGFloat
    let onPreferredHeightChange: ((CGFloat) -> Void)?
    let header: Header
    let content: Content
    let footer: Footer
    @State private var regionHeights: [ComposerMeasuredRegion: CGFloat] = [:]

    private static var verticalPadding: CGFloat { 12 }

    var body: some View {
        VStack(alignment: .leading, spacing: PopoverSurfaceMetrics.sectionSpacing) {
            header.background(measure(.header))
            ScrollView(.vertical) {
                content
                    .padding(.vertical, 1)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(measure(.content))
            }
            .scrollIndicators(.automatic)
            .frame(height: scrollHeight)
            footer.background(measure(.footer))
        }
        .padding(.horizontal, PopoverSurfaceMetrics.outerPadding)
        .padding(.vertical, Self.verticalPadding)
        .frame(width: PopoverSurfaceMetrics.width, alignment: .topLeading)
        .themePanelBackground { surfaceBackground }
        .onPreferenceChange(ComposerRegionHeightsPreferenceKey.self, perform: updateMeasuredRegions)
    }

    private func measure(_ region: ComposerMeasuredRegion) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(key: ComposerRegionHeightsPreferenceKey.self, value: [region: proxy.size.height])
        }
    }

    private var surfaceBackground: some View {
        RoundedRectangle(cornerRadius: PopoverSurfaceMetrics.cornerRadius, style: .continuous)
            .fill(Color(nsColor: .windowBackgroundColor))
            .overlay {
                RoundedRectangle(cornerRadius: PopoverSurfaceMetrics.cornerRadius, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
            }
    }

    private var scrollHeight: CGFloat? {
        guard let contentHeight = regionHeights[.content], let fixedHeight = fixedHeight(for: regionHeights) else {
            return maximumHeight.isFinite ? maximumHeight : nil
        }
        let preferredHeight = max(EventDetailWindowSizing.idealHeight, fixedHeight + contentHeight)
        return max(0, min(maximumHeight, preferredHeight) - fixedHeight)
    }

    private func fixedHeight(for heights: [ComposerMeasuredRegion: CGFloat]) -> CGFloat? {
        guard let headerHeight = heights[.header], let footerHeight = heights[.footer] else { return nil }
        return headerHeight + footerHeight + (Self.verticalPadding + PopoverSurfaceMetrics.sectionSpacing) * 2
    }

    private func updateMeasuredRegions(_ measurements: [ComposerMeasuredRegion: CGFloat]) {
        var updatedHeights = regionHeights
        for (region, height) in measurements where height.isFinite && height > 0 {
            guard abs((updatedHeights[region] ?? 0) - height) > 1 else { continue }
            updatedHeights[region] = height
        }

        guard updatedHeights != regionHeights else { return }
        regionHeights = updatedHeights

        guard let contentHeight = updatedHeights[.content], let fixedHeight = fixedHeight(for: updatedHeights) else { return }
        onPreferredHeightChange?(ceil(fixedHeight + contentHeight))
    }
}

extension CalendarDayFactory {
    func schedulingHolidayNotes(on day: Date, preferences: MenuBarPreferences) -> [String] {
        let otherRegions = preferences.activeRegionIDs.filter { $0 != preferences.workRegionID }
        guard !otherRegions.isEmpty, let holidays = try? holidayResolver.holidays(
            on: day,
            activeRegionIDs: otherRegions,
            enabledHolidaySetIDs: preferences.enabledHolidayIDs
        ) else { return [] }

        return holidays.compactMap { holiday in
            guard holiday.kind == .publicHoliday || holiday.kind == .statutoryHoliday,
                  let badge = regionalNotes([holiday], workRegionID: preferences.workRegionID).first
            else { return nil }
            return "\(badge.text) · \(holiday.name)"
        }
    }
}

private struct RegionalHolidayNotice: View {
    let day: Date
    let calendar: Calendar
    @ObservedObject var settingsStore: SettingsStore
    @State private var notes: [String] = []

    private struct Request: Equatable {
        let day: Date
        let preferences: MenuBarPreferences
        let revision: Int
        let language: AppLanguage
    }

    var body: some View {
        let request = Request(
            day: day,
            preferences: settingsStore.menuBarPreferences,
            revision: settingsStore.holidayDataRevision,
            language: settingsStore.appLanguage
        )
        VStack(alignment: .leading) {
            if !notes.isEmpty {
                Label(notes.joined(separator: "\n"), systemImage: "globe")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                    .accessibilityIdentifier("calendar-item-composer-regional-holidays")
            }
        }
        .task(id: request) {
            notes = []
            guard request.preferences.activeRegionIDs.count > 1 else { return }
            let result = await Task.detached(priority: .userInitiated) { [calendar] in
                CalendarDayFactory(calendar: calendar, registry: .live)
                    .schedulingHolidayNotes(on: request.day, preferences: request.preferences)
            }.value
            guard !Task.isCancelled else { return }
            notes = result
        }
    }
}

struct CalendarComposerDateButton: View {
    private struct Formatters {
        let date: DateFormatter
        let shortDate: DateFormatter

        init(calendar: Calendar) {
            func formatter(_ template: String) -> DateFormatter {
                let formatter = DateFormatter()
                formatter.locale = AppLocalization.locale
                formatter.calendar = calendar
                formatter.timeZone = calendar.timeZone
                formatter.setLocalizedDateFormatFromTemplate(template)
                return formatter
            }
            date = formatter("yMMMdEEE")
            shortDate = formatter("yMd")
        }
    }

    let title: String
    @Binding var date: Date
    let calendar: Calendar
    let onSelectDay: ((Date) throws -> Void)?
    @State private var isShowingPicker = false
    @State private var selectionError: String?
    @State private var formatters: Formatters

    init(title: String, date: Binding<Date>, calendar: Calendar = .autoupdatingCurrent) {
        self.title = title
        _date = date
        self.calendar = calendar
        _formatters = State(initialValue: Formatters(calendar: calendar))
        onSelectDay = { day in
            date.wrappedValue = date.wrappedValue.settingDate(toMatch: day, calendar: calendar)
        }
    }

    init(
        title: String,
        date: Date,
        calendar: Calendar,
        onSelectDate: @escaping (Date) throws -> Void
    ) {
        self.title = title
        let binding = Binding<Date>(get: { date }, set: { _ in })
        _date = binding
        self.calendar = calendar
        _formatters = State(initialValue: Formatters(calendar: calendar))
        onSelectDay = { selectedDay in
            try onSelectDate(selectedDay)
        }
    }

    var body: some View {
        Button {
            isShowingPicker.toggle()
        } label: {
            ViewThatFits(in: .horizontal) {
                Text(verbatim: formattedDate).fixedSize()
                Text(verbatim: formatters.shortDate.string(from: date))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(CalendarComposerFieldStyle(isPresented: isShowingPicker))
        .help("\(title) · \(formattedDate)")
        .popover(isPresented: $isShowingPicker, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                CalendarComposerMonthPicker(
                    date: $date,
                    calendar: calendar,
                    onSelectDay: { applySelectedDay($0) }
                ) {
                    isShowingPicker = false
                }

                if let selectionError {
                    Text(selectionError)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    Button(L("Today")) {
                        _ = applySelectedDay(Date())
                    }

                    Spacer(minLength: 0)
                }
            }
            .padding(12)
            .frame(width: 300)
            .onExitCommand { isShowingPicker = false }
        }
        .accessibilityLabel(title)
        .accessibilityValue(formattedDate)
        .accessibilityIdentifier(accessibilityIdentifier ?? "calendar-item-composer-reminder-date")
        .onChange(of: AppLocalization.locale.identifier) { _, _ in
            formatters = Formatters(calendar: calendar)
        }
        .onChange(of: calendar.timeZone.identifier) { _, _ in
            formatters = Formatters(calendar: calendar)
        }
    }

    private var accessibilityIdentifier: String? {
        switch title {
        case L("Start Date"): return "calendar-item-composer-start-date"
        case L("End Date"): return "calendar-item-composer-end-date"
        default: return nil
        }
    }

    private var formattedDate: String {
        formatters.date.string(from: date)
    }

    private func applySelectedDay(_ day: Date) -> Bool {
        do {
            if let onSelectDay {
                try onSelectDay(day)
            } else {
                date = date.settingDate(toMatch: day, calendar: calendar)
            }
            selectionError = nil
            isShowingPicker = false
            return true
        } catch {
            selectionError = error.localizedDescription
            return false
        }
    }

}

private struct CalendarComposerMonthPicker: View {
    private struct Formatters {
        let locale: Locale
        let calendar: Calendar
        let month: DateFormatter
        let day: DateFormatter

        init(calendar: Calendar) {
            let locale = AppLocalization.locale
            self.locale = locale
            self.calendar = calendar

            let monthFormatter = DateFormatter()
            monthFormatter.locale = locale
            monthFormatter.calendar = calendar
            monthFormatter.timeZone = calendar.timeZone
            monthFormatter.setLocalizedDateFormatFromTemplate("yMMM")
            month = monthFormatter

            let dayFormatter = DateFormatter()
            dayFormatter.locale = locale
            dayFormatter.calendar = calendar
            dayFormatter.timeZone = calendar.timeZone
            dayFormatter.setLocalizedDateFormatFromTemplate("yMMMdEEEE")
            day = dayFormatter
        }
    }

    @Binding var date: Date
    let calendar: Calendar
    let onSelectDay: (Date) -> Bool
    let onSelectDate: () -> Void
    @State private var visibleMonth: Date
    @State private var formatters: Formatters
    @State private var visibleWeekdaySymbols: [String]

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)

    init(
        date: Binding<Date>,
        calendar: Calendar = .autoupdatingCurrent,
        onSelectDay: @escaping (Date) -> Bool = { _ in true },
        onSelectDate: @escaping () -> Void
    ) {
        _date = date
        self.calendar = calendar
        self.onSelectDay = onSelectDay
        self.onSelectDate = onSelectDate
        _visibleMonth = State(initialValue: calendar.startOfMonth(for: date.wrappedValue))
        _formatters = State(initialValue: Formatters(calendar: calendar))
        _visibleWeekdaySymbols = State(initialValue: Self.weekdaySymbols(for: calendar))
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Text(formattedVisibleMonth)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))

                Spacer(minLength: 0)

                Button {
                    visibleMonth = calendar.date(byAdding: .month, value: -1, to: visibleMonth) ?? visibleMonth
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Previous Month"))

                Button {
                    visibleMonth = calendar.startOfMonth(for: Date())
                } label: {
                    Circle()
                        .fill(Color.secondary.opacity(0.7))
                        .frame(width: 7, height: 7)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Today"))

                Button {
                    visibleMonth = calendar.date(byAdding: .month, value: 1, to: visibleMonth) ?? visibleMonth
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Next Month"))
            }

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(weekdaySymbols, id: \.self) { symbol in
                    Text(symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(monthDays, id: \.self) { day in
                    Button {
                        if onSelectDay(day) {
                            visibleMonth = calendar.startOfMonth(for: day)
                            onSelectDate()
                        }
                    } label: {
                        Text("\(calendar.component(.day, from: day))")
                            .font(.system(size: 13, weight: isSelected(day) ? .semibold : .medium, design: .rounded))
                            .foregroundStyle(dayForeground(for: day))
                            .frame(maxWidth: .infinity)
                            .frame(height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(dayBackground(for: day))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(formattedDay(day))
                }
            }
        }
        .frame(width: 276)
        .onChange(of: AppLocalization.locale.identifier) { _, _ in
            formatters = Formatters(calendar: calendar)
            visibleWeekdaySymbols = Self.weekdaySymbols(for: calendar)
        }
        .onChange(of: calendar.timeZone.identifier) { _, _ in
            formatters = Formatters(calendar: calendar)
            visibleWeekdaySymbols = Self.weekdaySymbols(for: calendar)
        }
    }

    private var weekdaySymbols: [String] {
        visibleWeekdaySymbols
    }

    private static func weekdaySymbols(for calendar: Calendar) -> [String] {
        let symbols = calendar.shortStandaloneWeekdaySymbols
        let startIndex = max(0, calendar.firstWeekday - 1)
        return Array(symbols[startIndex...]) + Array(symbols[..<startIndex])
    }

    private var monthDays: [Date] {
        guard let monthInterval = calendar.dateInterval(of: .month, for: visibleMonth),
              let firstWeekInterval = calendar.dateInterval(of: .weekOfMonth, for: monthInterval.start) else {
            return []
        }

        return (0..<42).compactMap {
            calendar.date(byAdding: .day, value: $0, to: firstWeekInterval.start)
        }
    }

    private func isSelected(_ day: Date) -> Bool {
        calendar.isDate(day, inSameDayAs: date)
    }

    private func isInVisibleMonth(_ day: Date) -> Bool {
        calendar.isDate(day, equalTo: visibleMonth, toGranularity: .month)
    }

    private func dayForeground(for day: Date) -> Color {
        if isSelected(day) {
            return .white
        }
        if !isInVisibleMonth(day) {
            return .secondary.opacity(0.45)
        }
        if calendar.isDateInToday(day) {
            return .accentColor
        }
        return .primary
    }

    private func dayBackground(for day: Date) -> Color {
        if isSelected(day) {
            return .accentColor
        }
        if calendar.isDateInToday(day) {
            return Color.accentColor.opacity(0.12)
        }
        return .clear
    }

    private var formattedVisibleMonth: String {
        formatters.month.string(from: visibleMonth)
    }

    private func formattedDay(_ day: Date) -> String {
        formatters.day.string(from: day)
    }
}

struct CalendarComposerTimeButton: View {
    private struct Formatter {
        let locale: Locale
        let calendar: Calendar
        let time: DateFormatter

        init(calendar: Calendar) {
            let locale = AppLocalization.locale
            self.locale = locale
            self.calendar = calendar

            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = "HH:mm"
            time = formatter
        }
    }

    let title: String
    @Binding var date: Date
    let calendar: Calendar
    let onSelectTime: ((Int, Int) throws -> Void)?
    @State private var isShowingPicker = false
    @State private var customTimeText = ""
    @State private var customTimeError: String?
    @State private var formatter: Formatter

    private let columns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6)
    ]

    init(
        title: String,
        date: Binding<Date>,
        calendar: Calendar = .autoupdatingCurrent
    ) {
        self.title = title
        _date = date
        self.calendar = calendar
        _formatter = State(initialValue: Formatter(calendar: calendar))
        onSelectTime = nil
    }

    init(
        title: String,
        date: Date,
        calendar: Calendar,
        onSelectTime: @escaping (Int, Int) throws -> Void
    ) {
        self.title = title
        _date = .constant(date)
        self.calendar = calendar
        _formatter = State(initialValue: Formatter(calendar: calendar))
        self.onSelectTime = onSelectTime
    }

    var body: some View {
        Button {
            isShowingPicker.toggle()
        } label: {
            Text(verbatim: displayValue)
        }
        .buttonStyle(CalendarComposerFieldStyle(isPresented: isShowingPicker))
        .fixedSize()
        .help(title)
        .popover(isPresented: $isShowingPicker, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                customTimeField

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 6) {
                            ForEach(Self.timeSlots, id: \.minutes) { slot in
                                Button {
                                    applyTime(hour: slot.hour, minute: slot.minute)
                                } label: {
                                    Text(slot.label)
                                        .font(.system(size: 12, weight: slot.isSameTime(as: date, calendar: calendar) ? .semibold : .regular))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 6)
                                        .background(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(slot.isSameTime(as: date, calendar: calendar) ? Color.accentColor.opacity(0.18) : Color.clear)
                                        )
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .id(slot.minutes)
                            }
                        }
                        .padding(8)
                    }
                    .frame(width: 220, height: 230)
                    .onAppear {
                        proxy.scrollTo(nearestSlotMinutes, anchor: .center)
                    }
                }
            }
            .padding(10)
            .frame(width: 240)
            .onExitCommand { isShowingPicker = false }
        }
        .onChange(of: isShowingPicker) { _, isShowing in
            if isShowing {
                customTimeText = displayValue
                customTimeError = nil
            }
        }
        .accessibilityLabel(title)
        .accessibilityValue(displayValue)
        .accessibilityIdentifier(accessibilityIdentifier ?? "calendar-item-composer-reminder-time")
        .onChange(of: AppLocalization.locale.identifier) { _, _ in
            formatter = Formatter(calendar: calendar)
        }
        .onChange(of: calendar.timeZone.identifier) { _, _ in
            formatter = Formatter(calendar: calendar)
        }
    }

    private var customTimeField: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                TextField("HH:mm", text: $customTimeText)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        applyCustomTime()
                    }
                    .submitScope()
                Button(L("OK")) {
                    applyCustomTime()
                }
                .keyboardShortcut(.defaultAction)
            }

            if let customTimeError {
                Text(customTimeError)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            }
        }
    }

    private var displayValue: String {
        formatter.time.string(from: date)
    }

    private var accessibilityIdentifier: String? {
        switch title {
        case L("Start Time"): return "calendar-item-composer-start-time"
        case L("End Time"): return "calendar-item-composer-end-time"
        default: return nil
        }
    }

    private var nearestSlotMinutes: Int {
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        return max(0, min(23 * 60 + 45, ((hour * 60 + minute + 7) / 15) * 15))
    }

    private func applyCustomTime() {
        guard let time = Self.parseTime(customTimeText) else {
            customTimeError = L("Use 24-hour time, for example 09:30.")
            return
        }

        applyTime(hour: time.hour, minute: time.minute)
    }

    private func applyTime(hour: Int, minute: Int) {
        do {
            if let onSelectTime {
                try onSelectTime(hour, minute)
            } else {
                date = date.settingTime(hour: hour, minute: minute, calendar: calendar)
            }
            customTimeError = nil
            isShowingPicker = false
        } catch {
            customTimeError = error.localizedDescription
        }
    }

    private static func parseTime(_ text: String) -> (hour: Int, minute: Int)? {
        let normalizedText = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "：", with: ":")

        let components: [String]
        if normalizedText.contains(":") {
            components = normalizedText.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        } else if normalizedText.count == 3 || normalizedText.count == 4 {
            let splitIndex = normalizedText.index(normalizedText.endIndex, offsetBy: -2)
            components = [
                String(normalizedText[..<splitIndex]),
                String(normalizedText[splitIndex...])
            ]
        } else {
            return nil
        }

        guard components.count == 2,
              let hour = Int(components[0]),
              let minute = Int(components[1]),
              (0...23).contains(hour),
              (0...59).contains(minute) else {
            return nil
        }

        return (hour, minute)
    }

    private static let timeSlots: [CalendarComposerTimeSlot] = stride(from: 0, through: 23 * 60 + 45, by: 15).map {
        CalendarComposerTimeSlot(minutes: $0)
    }

}

private struct CalendarComposerTimeSlot {
    let minutes: Int

    var hour: Int {
        minutes / 60
    }

    var minute: Int {
        minutes % 60
    }

    var label: String {
        String(format: "%02d:%02d", hour, minute)
    }

    func isSameTime(as date: Date, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        calendar.component(.hour, from: date) == hour
            && calendar.component(.minute, from: date) == minute
    }
}

private struct CalendarComposerFieldStyle: ButtonStyle {
    let isPresented: Bool
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isPresented ? Color.accentColor : .clear, lineWidth: 1)
        )
        .background(Color.primary.opacity(configuration.isPressed ? 0.14 : hovered ? 0.1 : 0.06), in: .rect(cornerRadius: 6))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}

private extension Calendar {
    func startOfMonth(for date: Date) -> Date {
        guard let monthInterval = dateInterval(of: .month, for: date) else {
            return startOfDay(for: date)
        }
        return monthInterval.start
    }
}

private extension Date {
    func settingDate(toMatch newDate: Date, calendar: Calendar = .autoupdatingCurrent) -> Date {
        let timeComponents = calendar.dateComponents([.hour, .minute, .second], from: self)
        let dateComponents = calendar.dateComponents([.year, .month, .day], from: newDate)
        return calendar.date(
            from: DateComponents(
                calendar: calendar,
                year: dateComponents.year,
                month: dateComponents.month,
                day: dateComponents.day,
                hour: timeComponents.hour,
                minute: timeComponents.minute,
                second: timeComponents.second
            )
        ) ?? self
    }

    func settingTime(hour: Int, minute: Int, calendar: Calendar = .autoupdatingCurrent) -> Date {
        calendar.date(
            bySettingHour: hour,
            minute: minute,
            second: 0,
            of: self
        ) ?? self
    }
}
