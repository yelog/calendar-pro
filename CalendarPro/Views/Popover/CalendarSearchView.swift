import EventKit
import SwiftUI

struct CalendarSearchScope {
    // As in EventService, [] means all lists. nil disables a source entirely.
    let calendars: [String]?
    let reminders: [String]?
    let sourceTitle: String?

    init(_ preferences: MenuBarPreferences) {
        switch preferences.effectiveEventListMode {
        case .day:
            sourceTitle = EventListMode.day.title
            calendars = preferences.showCalendarEvents ? preferences.enabledCalendarIDs : nil
            reminders = preferences.showReminders ? preferences.enabledReminderCalendarIDs : nil
        case .overview:
            sourceTitle = EventListMode.overview.title
            calendars = preferences.upcomingEnabledCalendarIDs
            reminders = preferences.upcomingIncludeReminders ? preferences.upcomingEnabledReminderCalendarIDs : nil
        case nil:
            sourceTitle = preferences.showRemindersBoard ? L("提醒清单") : nil
            calendars = nil
            reminders = preferences.showRemindersBoard ? preferences.boardEnabledReminderCalendarIDs : nil
        }
    }

    static func defaultRange(around date: Date, calendar: Calendar) -> (from: Date, through: Date) {
        let day = calendar.startOfDay(for: date)
        return (
            calendar.date(byAdding: .day, value: -30, to: day) ?? day,
            calendar.date(byAdding: .day, value: 30, to: day) ?? day
        )
    }

    static func expandedRange(for interval: DateInterval, calendar: Calendar) -> (from: Date, through: Date)? {
        guard let limit = calendar.date(byAdding: .day, value: 366, to: interval.start),
              interval.end < calendar.startOfDay(for: limit) else { return nil }
        // Extend both ends of a custom search, keeping its original days in the new window.
        let midpoint = interval.start.addingTimeInterval(interval.duration / 2)
        guard let from = calendar.date(byAdding: .day, value: -183, to: midpoint),
              let through = calendar.date(byAdding: .day, value: 365, to: from) else { return nil }
        return (calendar.startOfDay(for: from), calendar.startOfDay(for: through))
    }

    static func interval(from: Date, through: Date, calendar: Calendar) -> DateInterval? {
        let start = calendar.startOfDay(for: from)
        guard let end = calendar.dateInterval(of: .day, for: through)?.end,
              let limit = calendar.date(byAdding: .day, value: 366, to: start),
              start < end, end <= calendar.startOfDay(for: limit) else { return nil }
        return DateInterval(start: start, end: end)
    }

    static func filter(_ items: [CalendarItem], by text: String) -> [CalendarItem] {
        let keyword = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return keyword.isEmpty ? items : items.filter { $0.title.localizedStandardContains(keyword) }
    }

    // The editor preselects its first writable source. Keep all other destinations available.
    static func prioritizingVisible(_ calendars: [EKCalendar], ids: [String]?) -> [EKCalendar] {
        guard let ids, !ids.isEmpty,
              let index = calendars.firstIndex(where: { ids.contains($0.calendarIdentifier) }),
              index != calendars.startIndex else { return calendars }
        var ordered = calendars
        let first = ordered.remove(at: index)
        ordered.insert(first, at: 0)
        return ordered
    }
}

struct CalendarSearchView: View {
    @ObservedObject var service: EventService
    let preferences: MenuBarPreferences
    let selectedDate: Date
    var compact = false
    let onSelectEvent: (EKEvent) -> Void
    let onOpenReminder: (EKReminder) -> Void
    let onClose: () -> Void

    @Environment(\.calendar) private var calendar
    @FocusState private var isFocused: Bool
    @State private var text = ""
    @State private var from: Date?
    @State private var through: Date?
    @State private var source: Source?
    @State private var response: (request: Request, items: [CalendarItem])?

    private enum Source: Hashable {
        case events
        case reminders
        case calendar(String)
        case list(String)
    }

    private struct Request: Equatable {
        let calendar: Calendar
        let interval: DateInterval?
        let calendars: [String]
        let reminders: [String]
        let revision: Int

        var hasSource: Bool { !calendars.isEmpty || !reminders.isEmpty }

        var coverage: String {
            switch (calendars.isEmpty, reminders.isEmpty) {
            case (false, false): L("Events by start date and incomplete reminders by due date.")
            case (false, true): L("Events by start date.")
            case (true, false): L("Incomplete reminders by due date.")
            case (true, true): ""
            }
        }
    }

    var body: some View {
        let scope = CalendarSearchScope(preferences)
        let calendars = included(service.calendars, ids: service.isAuthorized ? scope.calendars : nil)
        let lists = included(service.reminderCalendars, ids: service.remindersAuthorized ? scope.reminders : nil)
        let range = CalendarSearchScope.defaultRange(around: selectedDate, calendar: calendar)
        let start = from ?? range.from
        let end = through ?? range.through
        let request = Request(
            calendar: calendar,
            interval: CalendarSearchScope.interval(from: start, through: end, calendar: calendar),
            calendars: calendars.map(\.calendarIdentifier).filter { source == nil || source == .events || source == .calendar($0) },
            reminders: lists.map(\.calendarIdentifier).filter { source == nil || source == .reminders || source == .list($0) },
            revision: service.storeChangeRevision
        )
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField(L("Search by title"), text: $text)
                    .textFieldStyle(.roundedBorder)
                    .focused($isFocused)
                    .accessibilityIdentifier("calendar-search-title")
                Button(L("Cancel"), action: onClose)
                    .keyboardShortcut(.cancelAction)
                    .themeActionButton()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        DatePicker(L("Start Date"), selection: Binding(get: { start }, set: { from = $0 }), displayedComponents: .date)
                            .accessibilityIdentifier("calendar-search-start")
                        Text("–").foregroundStyle(.secondary)
                        DatePicker(L("End Date"), selection: Binding(get: { end }, set: { through = $0 }), displayedComponents: .date)
                            .accessibilityIdentifier("calendar-search-end")
                        Spacer(minLength: 0)
                        if from != nil || through != nil {
                            Button {
                                from = nil
                                through = nil
                            } label: {
                                Image(systemName: "arrow.counterclockwise")
                            }
                            .help(L("Reset to 30 days either side of the selected date"))
                            .accessibilityLabel(L("Reset to 30 days either side of the selected date"))
                        }
                    }
                    .labelsHidden()
                    .datePickerStyle(.field)
                    .controlSize(.small)
                    Picker(L("Data Sources"), selection: $source) {
                        Text(L("All enabled sources")).tag(nil as Source?)
                        if !calendars.isEmpty {
                            Text(L("Events")).tag(Optional(Source.events))
                        }
                        if !lists.isEmpty {
                            Text(L("Reminders")).tag(Optional(Source.reminders))
                        }
                        Divider()
                        sourceOptions(calendars, label: L("Calendar"), makeSource: Source.calendar)
                        sourceOptions(lists, label: L("Reminders"), makeSource: Source.list)
                    }
                    .controlSize(.small)
                    .disabled(calendars.isEmpty && lists.isEmpty)
                    .accessibilityIdentifier("calendar-search-source")
                    .onChange(of: request.hasSource) { _, hasSource in
                        if !hasSource { source = nil }
                    }
                    if let title = scope.sourceTitle, request.hasSource {
                        VStack(alignment: .leading, spacing: 3) {
                            let counts = LF("Calendars %d · Lists %d", request.calendars.count, request.reminders.count)
                            Text(verbatim: "\(title) · \(counts)")
                                .fontWeight(.medium)
                            Text(request.coverage)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("calendar-search-coverage")
                    }
                    if scope.calendars != nil && !service.isAuthorized {
                        CalendarAccessRow(service: service, kind: .event)
                    }
                    if scope.reminders != nil && !service.remindersAuthorized {
                        CalendarAccessRow(service: service, kind: .reminder)
                    }
                    Divider()
                    results(request)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                .padding(.vertical, 3)
            }
            .frame(minHeight: 0, idealHeight: 420, maxHeight: 420)
        }
        .padding(PopoverSurfaceMetrics.outerPadding)
        .frame(width: PopoverSurfaceMetrics.calendarWidth(compact: compact))
        .task {
            // Wait for the calendar to release its keyboard focus when switching panels.
            await Task.yield()
            guard !Task.isCancelled else { return }
            isFocused = true
        }
        .task(id: request) { await fetch(request) }
    }

    private func included(_ calendars: [EKCalendar], ids: [String]?) -> [EKCalendar] {
        guard let ids else { return [] }
        return ids.isEmpty ? calendars : calendars.filter { ids.contains($0.calendarIdentifier) }
    }

    private func sourceOptions(
        _ calendars: [EKCalendar], label: String, makeSource: @escaping (String) -> Source
    ) -> some View {
        ForEach(calendars, id: \.calendarIdentifier) { item in
            let context = item.calendarContextPresentation
            Text(verbatim: [label, context.calendarTitle, context.accountTitle].compactMap { $0 }.joined(separator: " · "))
                .tag(Optional(makeSource(item.calendarIdentifier)))
        }
    }

    @ViewBuilder
    private func results(_ request: Request) -> some View {
        if request.interval == nil {
            Text(L("Select a valid date range of up to 366 days."))
        } else if !request.hasSource {
            Text(L("No searchable sources. Check access and enabled calendars."))
        } else if let response, response.request == request {
            let items = CalendarSearchScope.filter(response.items, by: text)
            if items.isEmpty {
                VStack(spacing: 10) {
                    Text(L("No matching events or reminders."))
                    if let interval = request.interval,
                       let expanded = CalendarSearchScope.expandedRange(for: interval, calendar: calendar) {
                        Button(L("Expand to 366 days")) {
                            from = expanded.from
                            through = expanded.through
                        }
                        .accessibilityIdentifier("calendar-search-expand")
                    }
                    if source != nil {
                        Button(L("All enabled sources")) { source = nil }
                    }
                }
            } else {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        if let start = item.startDate(using: calendar) {
                            Text(start, format: Date.FormatStyle(
                                date: .abbreviated, time: .omitted, locale: AppLocalization.locale,
                                calendar: calendar, timeZone: calendar.timeZone
                            ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        Button {
                            switch item {
                            case .event(let event): onSelectEvent(event)
                            case .reminder(let reminder): onOpenReminder(reminder)
                            }
                        } label: {
                            EventCardView(item: item).allowsHitTesting(false)
                        }
                        .buttonStyle(.plain)
                        .modifier(ReminderFocusMenu(item: item))
                    }
                }
                .id(text)
            }
        } else {
            ProgressView().controlSize(.small)
        }
    }

    private func fetch(_ request: Request) async {
        response = nil
        guard let interval = request.interval, request.hasSource else { return }
        // Coalesce edits to the date fields. Typing a title only filters the local snapshot.
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        let items = await service.fetchUpcomingCalendarItems(
            pastStart: interval.start,
            futureEnd: interval.end,
            enabledCalendarIDs: request.calendars,
            includeReminders: !request.reminders.isEmpty,
            enabledReminderCalendarIDs: request.reminders,
            calendar: request.calendar,
            includeEvents: !request.calendars.isEmpty
        )
        guard !Task.isCancelled else { return }
        // Recurring reminders may be returned for a later occurrence but expose an earlier base date.
        let inRange = items.filter { item in
            guard let date = item.startDate(using: request.calendar) else { return false }
            return interval.start <= date && date < interval.end
        }
        response = (request, inRange)
    }
}
