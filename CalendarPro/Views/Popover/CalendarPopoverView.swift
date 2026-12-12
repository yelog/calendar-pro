import SwiftUI
import EventKit

enum CalendarPopoverEventCountFormatter {
    static func text(
        isLoadingEvents: Bool,
        itemCount: Int,
        activeTimedItemIndex: Int? = nil,
        timedItemCount: Int = 0
    ) -> String {
        if isLoadingEvents {
            return L("Loading")
        }

        if let activeIndex = activeTimedItemIndex, timedItemCount > 0 {
            return LF("Item %1$d of %2$d", activeIndex, timedItemCount)
        }

        return LF("%d items", itemCount)
    }
}

struct CalendarPopoverView: View {
    @Environment(\.calendar) private var calendar
    @ObservedObject var eventService: EventService
    let upcomingEventMonitor: UpcomingEventMonitor?
    let panelOrder: [PanelModule]
    let boardDefaultExpanded: Bool
    let presentationGeneration: Int
    let needsCalendar: Bool
    let needsReminders: Bool
    let displayedMonth: Date
    let displayedYear: Int
    let displayedMonthNumber: Int
    let currentYear: Int
    let currentMonthNumber: Int
    let selectionMode: CalendarPopoverViewModel.SelectionMode
    let weekdaySymbols: [String]
    let weekendIndices: Set<Int>
    let monthDays: [CalendarDay]
    let holidayDataNotice: String?
    let highlightWeekends: Bool
    let showEvents: Bool
    let emptyStateText: String
    let showUpcomingSection: Bool
    let eventListMode: EventListMode?
    let upcomingItems: [CalendarItem]
    let isLoadingUpcomingPast: Bool
    let isLoadingUpcomingFuture: Bool
    let hasMoreUpcomingPast: Bool
    let hasMoreUpcomingFuture: Bool
    // Bumped on every pagination reset; the section scrolls back to its top
    // anchor because data resets leave stale scroll offsets behind
    let upcomingResetGeneration: Int
    let selectedDate: Date?
    let items: [CalendarItem]
    let selectedEventIdentifier: String?
    let isLoadingEvents: Bool
    let timeRefreshCoordinator: TimeRefreshCoordinator
    let selectedDateSummary: SelectedDateSummary
    let almanac: AlmanacDescriptor?
    let showAlmanac: Bool
    let weather: WeatherDescriptor?
    let isLoadingWeather: Bool
    let showWeather: Bool
    let isWeatherDetailPresented: Bool
    let isLoadingWeatherDetails: Bool
    let pomodoroState: PomodoroTimerController.State
    let pomodoroPreferences: PomodoroPreferences
    let showVacationGuideButton: Bool
    let isVacationGuideEnabled: Bool
    let vacationGuideDisabledReason: String?
    let showRemindersBoard: Bool
    let boardReminders: [EKReminder]
    let boardGroupingMode: RemindersBoardGroupingMode
    let boardColorMode: RemindersBoardColorMode
    let boardColorPreferences: BoardColorPreferences
    let boardShowCompleted: Bool
    let boardCompletedRetentionSeconds: Int
    let canCreateEvent: Bool
    let canCreateReminder: Bool
    let onPreviousMonth: () -> Void
    let onNextMonth: () -> Void
    let onSelectYear: () -> Void
    let onSelectMonth: () -> Void
    let onSelectYearValue: (Int) -> Void
    let onSelectMonthValue: (Int) -> Void
    let onDismissPicker: () -> Void
    let onSelectDate: (Date) -> Void
    let onSelectEvent: (EKEvent) -> Void
    let onToggleReminder: (EKReminder) -> Void
    let onOpenReminder: (EKReminder) -> Void
    let onCreateItem: (CalendarItemCreationKind?) -> Void
    let onSearch: () -> Void
    let onMoveDay: (Int) -> Void
    let onCreateEventAt: (CalendarItemCreationTimeRange) -> Void
    let onSelectEventListMode: (EventListMode) -> Void
    let onLoadMoreUpcomingPast: () -> Void
    let onLoadMoreUpcomingFuture: () -> Void
    let onOpenWeatherDetails: () -> Void
    let onOpenVacationGuide: () -> Void
    let onResetToToday: () -> Void
    let onOpenPomodoroStatistics: () -> Void
    let onStartPomodoroFocus: (Int?) -> PomodoroScheduleConflict?
    let onPausePomodoro: () -> Void
    let onResumePomodoro: () -> Void
    let onSkipPomodoro: () -> Void
    let onEndPomodoro: () -> Void
    let onQuit: () -> Void
    @FocusState private var calendarFocused: Bool

    var body: some View {
        mainPanel
            .frame(width: PopoverSurfaceMetrics.width)
            .fixedSize(horizontal: false, vertical: true)
            .background(popoverBackground)
            .focusable()
            .focused($calendarFocused)
            .focusEffectDisabled()
            .onChange(of: presentationGeneration, initial: true) { _, _ in
                calendarFocused = true
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow, "n", "N"]) { press in
                guard selectionMode == .calendar else { return .ignored }
                let modifiers = press.modifiers.intersection([.command, .shift, .control, .option])
                if press.key == .leftArrow || press.key == .rightArrow {
                    let next = press.key == .rightArrow
                    if modifiers == .command {
                        next ? onNextMonth() : onPreviousMonth()
                    } else if modifiers.isEmpty {
                        onMoveDay(next ? 1 : -1)
                    } else {
                        return .ignored
                    }
                } else if modifiers == .command {
                    onCreateItem(.event)
                } else if modifiers == [.command, .shift] {
                    onCreateItem(.reminder)
                } else {
                    return .ignored
                }
                return .handled
            }
    }

    private var mainPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let upcomingEventMonitor {
                UpcomingMeetingView(monitor: upcomingEventMonitor)
            }
            switch selectionMode {
            case .calendar:
                calendarView
            case .year:
                YearPickerView(
                    displayedYear: displayedYear,
                    currentYear: currentYear,
                    onSelectYear: onSelectYearValue,
                    onDismiss: onDismissPicker
                )
            case .month:
                MonthPickerView(
                    displayedYear: displayedYear,
                    displayedMonth: displayedMonthNumber,
                    currentMonth: currentMonthNumber,
                    onSelectMonth: onSelectMonthValue,
                    onDismiss: onDismissPicker,
                    onEnterYearSelection: onSelectYear
                )
            }
        }
        .padding(.horizontal, PopoverSurfaceMetrics.outerPadding)
        .padding(.vertical, 12)
    }

    private var calendarView: some View {
        VStack(alignment: .leading, spacing: 8) {
            MonthHeaderView(
                displayedMonth: displayedMonth,
                showVacationGuideButton: showVacationGuideButton,
                isVacationGuideEnabled: isVacationGuideEnabled,
                vacationGuideDisabledReason: vacationGuideDisabledReason,
                onPreviousMonth: onPreviousMonth,
                onNextMonth: onNextMonth,
                onSelectYear: onSelectYear,
                onSelectMonth: onSelectMonth,
                onOpenVacationGuide: onOpenVacationGuide,
                onResetToToday: onResetToToday
            )

            CalendarGridView(
                weekdaySymbols: weekdaySymbols,
                monthDays: monthDays,
                highlightWeekends: highlightWeekends,
                weekendIndices: weekendIndices,
                onSelectDate: onSelectDate
            )

            if let holidayDataNotice {
                Text(holidayDataNotice)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.orange.opacity(0.12))
                    }
            }

            SelectedDateSummaryView(summary: selectedDateSummary)

            ForEach(panelOrder, id: \.self) { module in
                panelSection(module)
            }

            Divider()
                .padding(.horizontal, -PopoverSurfaceMetrics.outerPadding)

            footerButtons
        }
    }

    @ViewBuilder
    private func panelSection(_ module: PanelModule) -> some View {
        switch module {
        case .weather:
            if shouldShowWeatherStrip {
                WeatherStripView(
                    weather: weather,
                    isLoading: isLoadingWeather,
                    requestedDate: selectedDate ?? timeRefreshCoordinator.currentDate,
                    isDetailPresented: isWeatherDetailPresented,
                    isDetailLoading: isLoadingWeatherDetails,
                    onOpenDetails: onOpenWeatherDetails
                )
            }
        case .almanac:
            if shouldShowAlmanacStrip, let almanac {
                AlmanacStripView(almanac: almanac)
            }
        case .pomodoro:
            if pomodoroPreferences.isEnabled {
                PomodoroStripView(
                    state: pomodoroState,
                    preferences: pomodoroPreferences,
                    onOpenStatistics: onOpenPomodoroStatistics,
                    onStartFocus: onStartPomodoroFocus,
                    onPause: onPausePomodoro,
                    onResume: onResumePomodoro,
                    onSkip: onSkipPomodoro,
                    onEnd: onEndPomodoro
                )
            }
        case .events:
            eventsSection
        case .reminders:
            remindersBoardSection
        }
    }

    private var footerButtons: some View {
        HStack {
            Button {
                NSApp.sendAction(#selector(AppDelegate.openSettings), to: nil, from: nil)
            } label: {
                Label(L("Settings"), systemImage: "gearshape")
                    .font(.system(size: 12))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(",", modifiers: .command)
            .accessibilityIdentifier("calendar-popover-settings")

            Spacer()
            if eventListMode != nil || showRemindersBoard {
                Button(action: onSearch) {
                    Label(L("Search"), systemImage: "magnifyingglass")
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .keyboardShortcut("f", modifiers: .command)
                .accessibilityIdentifier("calendar-search")
                Spacer()
            }
            Button(action: onQuit) {
                Label(L("Quit"), systemImage: "power")
                    .font(.system(size: 12))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.secondary)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var eventsSection: some View {
        if let eventListMode {
            Divider()
                .padding(.horizontal, -PopoverSurfaceMetrics.outerPadding)

            VStack(alignment: .leading, spacing: 8) {
                eventsHeader(for: eventListMode)

                if needsCalendar && !eventService.isAuthorized {
                    CalendarAccessRow(service: eventService, kind: .event)
                }
                if needsReminders && !eventService.remindersAuthorized {
                    CalendarAccessRow(service: eventService, kind: .reminder)
                }
                if !missingAllSources {
                    eventList(eventListMode)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(eventListMode == .day ? "calendar-popover-day-events" : "calendar-popover-overview-events")
        }
    }

    private var missingAllSources: Bool {
        (needsCalendar || needsReminders)
            && !(needsCalendar && eventService.isAuthorized)
            && !(needsReminders && eventService.remindersAuthorized)
    }

    @ViewBuilder
    private func eventList(_ eventListMode: EventListMode) -> some View {
        switch eventListMode {
        case .day:
            if let date = selectedDate {
                EventListView(
                    items: items,
                    isLoading: isLoadingEvents,
                    emptyStateText: emptyStateText,
                    selectedDate: date,
                    selectedEventIdentifier: selectedEventIdentifier,
                    timeRefreshCoordinator: timeRefreshCoordinator,
                    canCreateEvent: canCreateEvent,
                    onSelectEvent: onSelectEvent,
                    onToggleReminder: onToggleReminder,
                    onOpenReminder: onOpenReminder,
                    onCreateEventAt: onCreateEventAt
                )
                .frame(maxHeight: 200)
            }
        case .overview:
            UpcomingEventsSection(
                items: upcomingItems,
                isLoadingPast: isLoadingUpcomingPast,
                emptyStateText: emptyStateText,
                isLoadingFuture: isLoadingUpcomingFuture,
                hasMorePast: hasMoreUpcomingPast,
                hasMoreFuture: hasMoreUpcomingFuture,
                resetGeneration: upcomingResetGeneration,
                timeRefreshCoordinator: timeRefreshCoordinator,
                selectedEventIdentifier: selectedEventIdentifier,
                onLoadMorePast: onLoadMoreUpcomingPast,
                onLoadMoreFuture: onLoadMoreUpcomingFuture,
                onSelectEvent: onSelectEvent,
                onOpenReminder: onOpenReminder,
                onToggleReminder: onToggleReminder
            )
        }
    }

    private func eventsHeader(for mode: EventListMode) -> some View {
        HStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(L("Events"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .fixedSize()

                ViewThatFits(in: .horizontal) {
                    Text(missingAllSources ? "" : eventCountText).fixedSize()
                    Text(compactEventCountText).fixedSize()
                }
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .accessibilityLabel(eventCountText)
                .help(eventCountText)
            }

            creationButton

            Spacer(minLength: 8)

            if showEvents && showUpcomingSection {
                Picker(L("Event View"), selection: Binding(
                    get: { mode },
                    set: { selection in
                        guard selection != mode else { return }
                        // Apply the list swap after AppKit finishes updating the segmented control.
                        Task { @MainActor in onSelectEventListMode(selection) }
                    }
                )) {
                    ForEach(EventListMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                            .help(mode == .day ? L("Single Day View Description") : L("Overview View Description"))
                    }
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel(L("Event View"))
                .accessibilityIdentifier("calendar-popover-event-view-picker")
            }
        }
        .frame(minHeight: 22)
    }

    @ViewBuilder
    private var remindersBoardSection: some View {
        if showRemindersBoard && !eventService.remindersAuthorized && !needsReminders {
            CalendarAccessRow(service: eventService, kind: .reminder)
        } else if showRemindersBoard && eventService.remindersAuthorized {
            Divider()
                .padding(.horizontal, -PopoverSurfaceMetrics.outerPadding)

            RemindersBoardSection(
                defaultExpanded: boardDefaultExpanded,
                presentationGeneration: presentationGeneration,
                reminders: boardReminders,
                groupingMode: boardGroupingMode,
                colorMode: boardColorMode,
                colorPreferences: boardColorPreferences,
                showCompleted: boardShowCompleted,
                completedRetentionSeconds: boardCompletedRetentionSeconds,
                timeRefreshCoordinator: timeRefreshCoordinator,
                onToggleReminder: onToggleReminder
            )
        }
    }

    @ViewBuilder
    private var creationButton: some View {
        if canCreateEvent || canCreateReminder {
            Button {
                onCreateItem(nil)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("Add"))
            .contextMenu {
                if canCreateEvent {
                    Button(L("New Event")) { onCreateItem(.event) }
                        .keyboardShortcut("n")
                }
                if canCreateReminder {
                    Button(L("New Reminder")) { onCreateItem(.reminder) }
                        .keyboardShortcut("n", modifiers: [.command, .shift])
                }
            }
            .accessibilityIdentifier("calendar-popover-add-item-button")
        }
    }

    private var shouldShowWeatherStrip: Bool {
        showWeather && (isLoadingWeather || (weather?.hasContent ?? false))
    }

    private var shouldShowAlmanacStrip: Bool {
        showAlmanac && (almanac?.hasContent ?? false)
    }

    private var eventCountText: String {
        if eventListMode == .overview {
            return CalendarPopoverEventCountFormatter.text(
                isLoadingEvents: isLoadingUpcomingPast || isLoadingUpcomingFuture,
                itemCount: upcomingItems.count
            )
        }
        let activeInfo = EventTimelineSnapshot.activeTimedItemInfo(
            items: items,
            selectedDate: selectedDate,
            now: timeRefreshCoordinator.currentDate,
            calendar: calendar
        )
        return CalendarPopoverEventCountFormatter.text(
            isLoadingEvents: isLoadingEvents,
            itemCount: items.count,
            activeTimedItemIndex: activeInfo.activeIndex,
            timedItemCount: activeInfo.timedCount
        )
    }

    private var compactEventCountText: String {
        guard eventListMode == .day, !isLoadingEvents else { return eventCountText }
        let activeInfo = EventTimelineSnapshot.activeTimedItemInfo(
            items: items,
            selectedDate: selectedDate,
            now: timeRefreshCoordinator.currentDate,
            calendar: calendar
        )
        guard let activeIndex = activeInfo.activeIndex, activeInfo.timedCount > 0 else {
            return eventCountText
        }
        return "\(activeIndex) / \(activeInfo.timedCount)"
    }

    private var popoverBackground: some View {
        LinearGradient(
            colors: [
                Color(nsColor: .windowBackgroundColor),
                Color.accentColor.opacity(0.04)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}
