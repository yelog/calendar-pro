import EventKit
import SwiftUI

struct CalendarSearchScope {
    // As in EventService, [] means all lists. nil disables a source entirely.
    let calendars: [String]?
    let reminders: [String]?

    init(_ preferences: MenuBarPreferences) {
        switch preferences.effectiveEventListMode {
        case .day:
            calendars = preferences.showCalendarEvents ? preferences.enabledCalendarIDs : nil
            reminders = preferences.showReminders ? preferences.enabledReminderCalendarIDs : nil
        case .overview:
            calendars = preferences.upcomingEnabledCalendarIDs
            reminders = preferences.upcomingIncludeReminders ? preferences.upcomingEnabledReminderCalendarIDs : nil
        case nil:
            calendars = nil
            reminders = preferences.showRemindersBoard ? preferences.boardEnabledReminderCalendarIDs : nil
        }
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
    let now: Date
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
    }

    var body: some View {
        let scope = CalendarSearchScope(preferences)
        let calendars = included(service.calendars, ids: service.isAuthorized ? scope.calendars : nil)
        let lists = included(service.reminderCalendars, ids: service.remindersAuthorized ? scope.reminders : nil)
        let start = from ?? calendar.date(byAdding: .day, value: -30, to: now) ?? now
        let end = through ?? calendar.date(byAdding: .day, value: 30, to: now) ?? now
        let request = Request(
            calendar: calendar,
            interval: CalendarSearchScope.interval(from: start, through: end, calendar: calendar),
            calendars: calendars.map(\.calendarIdentifier).filter { source == nil || source == .calendar($0) },
            reminders: lists.map(\.calendarIdentifier).filter { source == nil || source == .list($0) },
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
            }
            HStack {
                DatePicker(L("Start Date"), selection: Binding(get: { start }, set: { from = $0 }), displayedComponents: .date)
                Text("–").foregroundStyle(.secondary)
                DatePicker(L("End Date"), selection: Binding(get: { end }, set: { through = $0 }), displayedComponents: .date)
            }
            .labelsHidden()
            .datePickerStyle(.field)
            .controlSize(.small)
            Picker(L("Data Sources"), selection: $source) {
                Text(L("All enabled sources")).tag(nil as Source?)
                sourceOptions(calendars, label: L("Calendar"), makeSource: Source.calendar)
                sourceOptions(lists, label: L("Reminders"), makeSource: Source.list)
            }
            .controlSize(.small)
            .onChange(of: request.hasSource) { _, hasSource in
                if !hasSource { source = nil }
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
                .frame(height: 306)
        }
        .padding(PopoverSurfaceMetrics.outerPadding)
        .frame(width: PopoverSurfaceMetrics.width)
        .fixedSize(horizontal: false, vertical: true)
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
                Text(L("No matching events or reminders."))
            } else {
                ScrollView {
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
                        }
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
