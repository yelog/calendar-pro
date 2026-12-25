import Combine
import SwiftUI
import EventKit
import AppKit

struct RootPopoverView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var eventService: EventService
    @ObservedObject var viewModel: CalendarPopoverViewModel
    @ObservedObject var timeRefreshCoordinator: TimeRefreshCoordinator
    @ObservedObject var pomodoroTimer: PomodoroTimerController
    @ObservedObject var pomodoroStatsStore: PomodoroStatsStore
    let upcomingEventMonitor: UpcomingEventMonitor?
    let onPresentEventDetailWindow: (
        EKEvent,
        @escaping (EKEvent) -> Void,
        @escaping (EKEvent) -> Void,
        @escaping () -> Void
    ) -> Void
    let onPresentReminderDetailWindow: (
        EKReminder,
        @escaping (EKReminder) -> Void,
        @escaping (EKReminder) -> Void,
        @escaping (EKReminder) -> Void,
        @escaping () -> Void
    ) -> Void
    let onPresentItemComposer: (
        CalendarItemCreationKind,
        Date,
        CalendarItemCreationTimeRange?,
        SmartEntryContext,
        [EKCalendar],
        [EKCalendar],
        @escaping (CalendarEventCreationRequest) throws -> Void,
        @escaping (ReminderCreationRequest) throws -> Void,
        @escaping () -> Void
    ) -> Void
    let onPresentItemEditor: (
        CalendarItemComposerMode,
        [EKCalendar],
        [EKCalendar],
        @escaping (CalendarEventCreationRequest) throws -> Void,
        @escaping (ReminderCreationRequest) throws -> Void,
        @escaping () -> Void
    ) -> Void
    let onPresentVacationGuide: (Date, @escaping (Date) -> Void) -> Void
    let onPresentWeatherDetailWindow: (WeatherForecastOverview, @escaping () -> Void) -> Void
    let onPresentPomodoroStatisticsWindow: (@escaping () -> Void) -> Void
    let onDismissEventDetailWindow: () -> Void
    let onDismissWeatherDetailWindow: () -> Void
    let onDismissPomodoroStatisticsWindow: () -> Void
    let onQuit: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var itemsForSelectedDate: [CalendarItem] = []
    @State private var dayMarkerResult: (request: DayMarkerRequest, activities: [Date: CalendarDayActivity])?
    @State private var calendarHeight: CGFloat?
    @State private var creationError: String?
    @State private var isLoadingEvents: Bool = false
    @State private var eventsRequestID = UUID()
    @State private var boardData: RemindersBoardData?
    @State private var boardRequestID = UUID()
    @State private var upcomingItems: [CalendarItem] = []
    @State private var isLoadingUpcomingPast: Bool = false
    @State private var isLoadingUpcomingFuture: Bool = false
    // Count-based paging cursors: the future cursor is the next window start
    // (advancing up from today's midnight), the past cursor the next window
    // upper bound (advancing down); nil = that direction's end is proven
    // (user limit / empty window / loop cap). Reset to page one on every
    // popover presentation.
    @State private var upcomingFutureCursor: Date?
    @State private var upcomingPastCursor: Date?
    // Per-direction race IDs: each entry bumps its own and each completion
    // block validates and resets only its own direction, so a concurrent
    // past load and future load never cancel each other; reset/clear bumps
    // both IDs to invalidate everything in flight
    @State private var upcomingPastRequestID = UUID()
    @State private var upcomingFutureRequestID = UUID()
    // Per-direction page-full resume flags: set when the last assembly
    // ended page-full (not exhausted), so the next load re-queries the same
    // window and a resume window yielding nothing new is not the past end;
    // completion blocks write these back, reset/clear returns false
    @State private var isUpcomingPastResumingWindow = false
    @State private var isUpcomingFutureResumingWindow = false
    @State private var almanacDescriptor: AlmanacDescriptor?
    @State private var weatherDescriptor: WeatherDescriptor?
    @State private var isLoadingWeather: Bool = false
    @State private var weatherService = WeatherService(locationResolver: CoreLocationWeatherLocationResolver())
    @State private var weatherTask: Task<Void, Never>?
    @State private var weatherDetailTask: Task<Void, Never>?
    @State private var weatherRequestID = UUID()
    @State private var weatherDetailRequestID = UUID()
    @State private var boardRetentionRefreshTask: Task<Void, Never>?
    @State private var lastWeatherRefreshTime: Date?
    @State private var lastWeatherRequestedDate: Date?
    @State private var isLoadingWeatherDetails = false
    @State private var isWeatherDetailPresented = false
    @State private var isPomodoroStatisticsPresented = false

    private let almanacService = AlmanacService()
    private let weatherAutoRefreshInterval: TimeInterval = 15 * 60

    /// Count-based paging constants: page size, query window span and the
    /// per-page window loop cap. Page one takes 10 items from today's
    /// midnight (all-day events included); pages fill through 30-day window
    /// loops bounded by the user limit (future) or an empty window (past).
    static let upcomingPageSize = 10
    static let upcomingPageWindowDays = 30
    static let upcomingPageMaxWindows = 12

    enum UpcomingPageDirection {
        case past
        case future
    }

    /// Pure data output of one window slice (unit-testable).
    struct UpcomingPageWindowSlice {
        // Freshly taken items (loaded identities removed), stored ascending;
        // display order is UpcomingSnapshot's job
        let takenItems: [CalendarItem]
        // In-range item count before dedup, for the past empty-window check:
        // all-duplicates only means a recurring reminder repeats across
        // windows, not history's end
        let inRangeItemCount: Int
        let isPageFull: Bool
    }

    /// One paging step over an EventKit window result (pure, nonisolated for
    /// unit tests): filters to the half-open [windowStart, windowEnd), drops
    /// loaded identities, takes up to the remaining page size (future takes
    /// the earliest batch, past the most recent; both ascending) and returns
    /// the next cursor plus exhaustion. Cursor semantics live in the
    /// page-full and end branches below.
    nonisolated static func advanceUpcomingPage(
        direction: UpcomingPageDirection,
        windowItems: [CalendarItem],
        windowStart: Date,
        windowEnd: Date,
        collectedCount: Int,
        loadedIdentifiers: Set<String>,
        pageSize: Int,
        futureLimitEnd: Date?,
        isResumingWindow: Bool,
        calendar: Calendar = .autoupdatingCurrent
    ) -> (slice: UpcomingPageWindowSlice, nextWindowStart: Date?, isExhausted: Bool) {
        // Re-check the range and drop loaded identities: page-full resumes
        // and same-instant page boundaries both dedupe on the identity set
        let inRangeItems = windowItems.filter { item in
            guard let startDate = item.startDate(using: calendar) else { return false }
            return startDate >= windowStart && startDate < windowEnd
        }
        let freshItems = inRangeItems.filter {
            !loadedIdentifiers.contains($0.selectionIdentifier)
        }
        let remaining = pageSize - collectedCount
        let takeCount = max(0, min(remaining, freshItems.count))
        // Future takes the earliest batch (ascending head); past takes the
        // batch nearest the cursor (ascending tail). Both store ascending.
        let taken: [CalendarItem]
        switch direction {
        case .future:
            taken = Array(freshItems.prefix(takeCount))
        case .past:
            taken = Array(freshItems.suffix(takeCount))
        }
        let slice = UpcomingPageWindowSlice(
            takenItems: taken,
            inRangeItemCount: inRangeItems.count,
            isPageFull: collectedCount + taken.count >= pageSize
        )

        // Page-full: keep the cursor inside the window so the next page
        // resumes it. Future resumes at windowStart; past must resume at
        // windowEnd — rewinding to windowStart would skip this window's
        // leftovers and the next (empty) window would misread history's end
        if slice.isPageFull {
            let resumeCursor = direction == .past ? windowEnd : windowStart
            return (slice, resumeCursor, false)
        }

        switch direction {
        case .future:
            // Reaching the user limit at the window end means exhausted; an
            // empty window is not, the per-page window cap bounds the loop
            if let futureLimitEnd, windowEnd >= futureLimitEnd {
                return (slice, nil, true)
            }
            return (slice, windowEnd, false)
        case .past:
            // An empty past window means the historical start; a resume
            // window, or one holding only recurring-reminder repeats, keeps
            // going
            if inRangeItems.isEmpty, !isResumingWindow {
                return (slice, nil, true)
            }
            return (slice, windowStart, false)
        }
    }

    var body: some View {
        panel
            .appTimeContext(settingsStore)
            .calendarTheme(settingsStore)
            .environment(\.hideCalendarTitles, settingsStore.menuBarPreferences.hideMeetingTitles)
            .onChange(of: viewModel.pendingCreation, initial: true) { _, kind in
                guard let kind else { return }
                viewModel.pendingCreation = nil
                viewModel.page = .calendar
                handleCreateItem(kind: kind)
            }
            .alert(L("Cannot create item"), isPresented: Binding(
                get: { creationError != nil },
                set: { if !$0 { creationError = nil } }
            )) {
                Button(L("OK")) { creationError = nil }
            } message: {
                Text(creationError ?? "")
            }
            .onChange(of: displayCalendar.timeZone.identifier) { oldIdentifier, _ in
                var oldCalendar = displayCalendar
                oldCalendar.timeZone = TimeZone(identifier: oldIdentifier) ?? .autoupdatingCurrent
                viewModel.changeTimeZone(from: oldCalendar, to: displayCalendar)
                timeRefreshCoordinator.refreshNow()
                refreshEventsForCurrentSelection(selectingTodayIfNeeded: true)
                resetUpcomingPaginationAndLoadFirstPage()
                refreshInfoStrips()
                loadBoard()
            }
            .onChange(of: viewModel.page) { _, _ in
                loadBoard()
            }
            .onAppear {
                timeRefreshCoordinator.refreshNow()
                eventService.checkAuthorizationStatus()
                refreshEventsForCurrentSelection(selectingTodayIfNeeded: true)
                // First-open first page load; popover reopen resets arrive via
                // the presentation generation channel below instead, because
                // onAppear does not re-fire reliably on reused popovers
                resetUpcomingPaginationAndLoadFirstPage()
                refreshInfoStrips()
            }
            .onChange(of: viewModel.popoverPresentationGeneration) { _, _ in
                // Explicit reopen channel: PopoverController bumps the
                // generation on every show; the reused content view never
                // re-fires onAppear, so resets hang off this change
                resetUpcomingPaginationAndLoadFirstPage()
            }
            .onChange(of: eventService.isAuthorized) { _, _ in
                refreshEventsForCurrentSelection(selectingTodayIfNeeded: true)
                resetUpcomingPaginationAndLoadFirstPage()
            }
            .onChange(of: eventService.remindersAuthorized) { _, isAuthorized in
                if !isAuthorized && viewModel.page == .reminders {
                    dismissEventDetail()
                }
                refreshEventsForCurrentSelection()
                loadBoard()
                resetUpcomingPaginationAndLoadFirstPage()
            }
            .onChange(of: settingsStore.menuBarPreferences) { old, new in
                if !new.showRemindersBoard && viewModel.page == .reminders {
                    returnToCalendar()
                }
                // Changing the list's grouping or colors must not reset the calendar's loaded pages.
                if old.effectiveEventListMode != new.effectiveEventListMode
                    || old.showCalendarEvents != new.showCalendarEvents
                    || old.enabledCalendarIDs != new.enabledCalendarIDs
                    || old.showReminders != new.showReminders
                    || old.enabledReminderCalendarIDs != new.enabledReminderCalendarIDs
                    || old.upcomingDayLimit != new.upcomingDayLimit
                    || old.upcomingEnabledCalendarIDs != new.upcomingEnabledCalendarIDs
                    || old.upcomingIncludeReminders != new.upcomingIncludeReminders
                    || old.upcomingEnabledReminderCalendarIDs != new.upcomingEnabledReminderCalendarIDs {
                    refreshEventsForCurrentSelection(selectingTodayIfNeeded: true)
                    resetUpcomingPaginationAndLoadFirstPage()
                }
                if old.showAlmanac != new.showAlmanac || old.showWeather != new.showWeather
                    || old.locationMode != new.locationMode || old.manualLocation != new.manualLocation
                    || settingsStore.weatherProviderConfiguration(for: old) != settingsStore.weatherProviderConfiguration(for: new) {
                    refreshInfoStrips()
                }
                if old.showRemindersBoard != new.showRemindersBoard
                    || old.boardEnabledReminderCalendarIDs != new.boardEnabledReminderCalendarIDs
                    || old.boardShowCompleted != new.boardShowCompleted
                    || old.boardCompletedRetentionSeconds != new.boardCompletedRetentionSeconds {
                    loadBoard()
                } else if old.boardGroupingMode != new.boardGroupingMode
                    || old.boardColorMode != new.boardColorMode
                    || old.boardColorPreferences != new.boardColorPreferences {
                    refreshBoardPresentation()
                }
            }
            .onChange(of: settingsStore.appLanguage) { refreshBoardPresentation() }
            .onReceive(eventService.$storeChangeRevision.dropFirst()) { _ in
                refreshEventsForCurrentSelection()
                loadBoard()
                resetUpcomingPaginationAndLoadFirstPage()
            }
            .onReceive(viewModel.$selectedDate.dropFirst()) { newDate in
                if let date = newDate {
                    loadEvents(for: date)
                    refreshInfoStrips()
                } else {
                    clearLoadedEvents()
                }
                // Upcoming content is date-independent; paging does not
                // reset on selection changes
            }
            .onReceive(timeRefreshCoordinator.$currentDate) { currentDate in
                guard shouldAutoRefreshWeather(at: currentDate) else { return }
                refreshWeather(for: viewModel.selectedDate ?? currentDate)
            }
            .onReceive(timeRefreshCoordinator.$dayChangeRevision.dropFirst()) { _ in
                viewModel.syncCurrentDaySelectionIfNeeded(calendar: displayCalendar)
                refreshEventsForCurrentSelection(selectingTodayIfNeeded: true)
                // The paging base (today's midnight) moved with the day
                // change; start over from page one
                resetUpcomingPaginationAndLoadFirstPage()
                refreshInfoStrips()
                // Day change: overdue colors and due texts must be recomputed.
                loadBoard()
            }
            .onDisappear {
                cancelWeatherLoad()
                dismissWeatherDetail()
                dismissPomodoroStatistics()
            }
    }

    @ViewBuilder
    private var panel: some View {
        if viewModel.page == .search {
            VStack(spacing: 0) {
                if let upcomingEventMonitor {
                    UpcomingMeetingView(monitor: upcomingEventMonitor)
                }
                CalendarSearchView(
                    service: eventService,
                    preferences: settingsStore.menuBarPreferences,
                    selectedDate: viewModel.selectedDate ?? timeRefreshCoordinator.currentDate,
                    compact: settingsStore.menuBarPreferences.compactPopover,
                    onSelectEvent: handleEventSelection,
                    onOpenReminder: handleOpenReminder,
                    onClose: returnToCalendar
                )
            }
            .frame(width: PopoverSurfaceMetrics.calendarWidth(compact: settingsStore.menuBarPreferences.compactPopover))
            .themePopoverBackground(classic: .clear)
        } else {
            let showingList = viewModel.page == .reminders
            // Keep the calendar mounted so its scroll position and day view survive a round trip.
            // Only the calendar determines the size, even while a long list is loading.
            popoverContent
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    if !showingList && height > 0 { calendarHeight = height }
                }
                .frame(height: showingList ? calendarHeight : nil)
                .disabled(showingList)
                .allowsHitTesting(!showingList)
                .accessibilityHidden(showingList)
                .opacity(showingList ? 0 : 1)
                .overlay {
                    if showingList {
                        reminderList
                            .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: showingList)
        }
    }

    private func returnToCalendar() {
        dismissEventDetail()
        viewModel.page = .calendar
    }

    private var reminderList: some View {
        let preferences = settingsStore.menuBarPreferences
        let enabledIDs = preferences.boardEnabledReminderCalendarIDs
        let canCreate = eventService.writableReminderCalendars.contains {
            enabledIDs.isEmpty || enabledIDs.contains($0.calendarIdentifier)
        }
        return RemindersBoardSection(
            presentationGeneration: viewModel.popoverPresentationGeneration,
            data: boardData,
            groupingMode: preferences.boardGroupingMode,
            colorPreferences: preferences.boardColorPreferences,
            showCompleted: preferences.boardShowCompleted,
            selectedEventIdentifier: viewModel.selectedEventIdentifier,
            onToggleReminder: handleToggleReminder,
            onOpenReminder: handleOpenReminder,
            onCreateReminder: canCreate ? {
                handleCreateItem(kind: .reminder, preferredReminderCalendarIDs: enabledIDs)
            } : nil,
            onChangeGrouping: settingsStore.setBoardGroupingMode,
            onChangeShowCompleted: settingsStore.setBoardShowCompleted,
            accessService: eventService.remindersAuthorized ? nil : eventService,
            onBack: returnToCalendar
        )
        .padding(.horizontal, PopoverSurfaceMetrics.outerPadding)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .themePopoverBackground()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-popover-reminders-list")
    }

    private var popoverContent: some View {
        let preferences = settingsStore.menuBarPreferences
        let month = displayedMonth
        let markerRequest = dayMarkerRequest(for: month.days)
        let dayActivities = dayMarkerResult?.request == markerRequest ? dayMarkerResult?.activities : nil
        let showsDayMarkerSummary = markerRequest.map { request in
            guard let selectedDate = viewModel.selectedDate else { return false }
            return selectedDate >= request.range.start && selectedDate < request.range.end
        } ?? false
        let selectedDateSummary = makeSelectedDateSummary(visibleDays: month.days)

        return CalendarPopoverView(
            eventService: eventService,
            settingsStore: settingsStore,
            dayActivities: dayActivities ?? [:],
            showsDayMarkerSummary: showsDayMarkerSummary,
            isLoadingDayActivities: markerRequest != nil && dayActivities == nil,
            availableMarkers: CalendarDayMarkerVisibility(
                events: markerRequest?.events != nil,
                reminders: markerRequest?.reminders != nil
            ),
            upcomingEventMonitor: upcomingEventMonitor,
            panelOrder: preferences.panelOrder,
            presentationGeneration: viewModel.popoverPresentationGeneration,
            needsCalendar: preferences.needsCalendar,
            needsReminders: preferences.needsReminders,
            displayedMonth: viewModel.displayedMonth,
            displayedYear: viewModel.displayedYear,
            displayedMonthNumber: viewModel.displayedMonthNumber,
            currentYear: viewModel.currentYear,
            currentMonthNumber: viewModel.currentMonthNumber,
            selectionMode: viewModel.selectionMode,
            weekdaySymbols: viewModel.weekdaySymbols(using: displayCalendar),
            weekendIndices: Self.weekendColumnIndices(for: displayCalendar),
            month: month,
            holidayDataNotice: holidayDataNotice,
            highlightWeekends: settingsStore.menuBarPreferences.highlightWeekends,
            showEvents: settingsStore.menuBarPreferences.showEvents,
            emptyStateText: preferences.emptyText(
                calendarAuthorized: eventService.isAuthorized,
                remindersAuthorized: eventService.remindersAuthorized
            ),
            showUpcomingSection: settingsStore.menuBarPreferences.showUpcomingSection,
            eventListMode: settingsStore.menuBarPreferences.effectiveEventListMode,
            upcomingItems: upcomingItems,
            isLoadingUpcomingPast: isLoadingUpcomingPast,
            isLoadingUpcomingFuture: isLoadingUpcomingFuture,
            hasMoreUpcomingPast: upcomingPastCursor != nil,
            hasMoreUpcomingFuture: upcomingFutureCursor != nil,
            selectedDate: viewModel.selectedDate,
            items: itemsForSelectedDate,
            selectedEventIdentifier: viewModel.selectedEventIdentifier,
            isLoadingEvents: isLoadingEvents,
            timeRefreshCoordinator: timeRefreshCoordinator,
            selectedDateSummary: selectedDateSummary,
            almanac: almanacDescriptor,
            showAlmanac: settingsStore.menuBarPreferences.showAlmanac,
            weather: weatherDescriptor,
            isLoadingWeather: isLoadingWeather,
            showWeather: settingsStore.menuBarPreferences.showWeather,
            isWeatherDetailPresented: isWeatherDetailPresented,
            isLoadingWeatherDetails: isLoadingWeatherDetails,
            pomodoroState: pomodoroTimer.state,
            pomodoroPreferences: settingsStore.pomodoroPreferences,
            showVacationGuideButton: showVacationGuideButton,
            isVacationGuideEnabled: isVacationGuideEnabled,
            vacationGuideDisabledReason: vacationGuideDisabledReason,
            isReminderListPresented: viewModel.page == .reminders,
            canCreateEvent: canCreateEvent,
            canCreateReminder: canCreateReminder,
            onPreviousMonth: {
                viewModel.showPreviousMonth(using: displayCalendar)
            },
            onNextMonth: {
                viewModel.showNextMonth(using: displayCalendar)
            },
            onSelectYear: {
                viewModel.enterYearSelection()
            },
            onSelectMonth: {
                viewModel.enterMonthSelection()
            },
            onSelectYearValue: { year in
                viewModel.selectYear(year, calendar: displayCalendar)
            },
            onSelectMonthValue: { month in
                viewModel.selectMonth(month, calendar: displayCalendar)
            },
            onDismissPicker: {
                viewModel.dismissPicker()
            },
            onSelectDate: handleDateSelection,
            onJumpToDate: jumpToDate,
            onSelectEvent: { event in
                handleEventSelection(event)
            },
            onToggleReminder: { reminder in
                handleToggleReminder(reminder)
            },
            onOpenReminder: { reminder in
                handleOpenReminder(reminder)
            },
            onCreateItem: { kind in
                if let kind, kind.accessStatus(in: eventService) != .fullAccess {
                    Task {
                        if await kind.connect(to: eventService) { handleCreateItem(kind: kind) }
                    }
                } else {
                    handleCreateItem(kind: kind)
                }
            },
            onSmartEntry: { input in handleCreateItem(smartInput: input) },
            onOpenReminderList: {
                dismissEventDetail()
                dismissWeatherDetail()
                dismissPomodoroStatistics()
                if eventService.remindersAuthorized {
                    eventService.fetchReminderCalendars()
                }
                viewModel.page = .reminders
            },
            onSearch: {
                dismissEventDetail()
                viewModel.page = .search
            },
            onMoveDay: { offset in
                let selected = viewModel.selectedDate ?? timeRefreshCoordinator.currentDate
                if let date = displayCalendar.date(byAdding: .day, value: offset, to: selected) {
                    jumpToDate(date)
                }
            },
            onCreateEventAt: { timeRange in
                handleCreateItem(initialTimeRange: timeRange)
            },
            onSelectEventListMode: { mode in
                dismissEventDetail()
                settingsStore.setEventListMode(mode)
            },
            onLoadMoreUpcomingPast: handleLoadMoreUpcomingPast,
            onLoadMoreUpcomingFuture: handleLoadMoreUpcomingFuture,
            onOpenWeatherDetails: handleOpenWeatherDetails,
            onOpenVacationGuide: handleOpenVacationGuide,
            onResetToToday: handleResetToToday,
            onOpenPomodoroStatistics: handleOpenPomodoroStatistics,
            onStartPomodoroFocus: { minutes in
                pomodoroTimer.startCheckingSchedule(confirmedMinutes: minutes, eventService: eventService, settings: settingsStore)
            },
            onPausePomodoro: {
                pomodoroTimer.pause()
            },
            onResumePomodoro: {
                pomodoroTimer.resume()
            },
            onSkipPomodoro: {
                pomodoroTimer.skip()
            },
            onEndPomodoro: {
                pomodoroTimer.end()
            },
            onQuit: onQuit
        )
        .task(id: markerRequest) {
            dayMarkerResult = nil
            guard let markerRequest else { return }
            // Avoid querying intermediate months during rapid keyboard navigation.
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            let activities = await eventService.scheduledDayActivities(
                in: markerRequest.range,
                eventIDs: markerRequest.events,
                reminderIDs: markerRequest.reminders,
                calendar: markerRequest.calendar
            )
            guard !Task.isCancelled else { return }
            dayMarkerResult = (markerRequest, activities)
        }
    }

    private struct DayMarkerRequest: Equatable {
        let range: DateInterval
        let calendar: Calendar
        let events: [String]?
        let reminders: [String]?
        let revision: Int
    }

    private func dayMarkerRequest(for days: [CalendarDay]) -> DayMarkerRequest? {
        let preferences = settingsStore.menuBarPreferences
        guard preferences.showDayMarkers, viewModel.selectionMode == .calendar,
              let first = days.first, let last = days.last,
              let end = displayCalendar.dateInterval(of: .day, for: last.date)?.end else { return nil }
        let scope = CalendarSearchScope(preferences)
        let events = eventService.isAuthorized ? scope.calendars : nil
        let reminders = eventService.remindersAuthorized ? scope.reminders : nil
        guard events != nil || reminders != nil else { return nil }
        return DayMarkerRequest(
            range: DateInterval(start: displayCalendar.startOfDay(for: first.date), end: end),
            calendar: CalendarItemDateResolver.snapshot(displayCalendar),
            events: events,
            reminders: reminders,
            revision: eventService.storeChangeRevision
        )
    }

    private func handleDateSelection(_ date: Date) {
        dismissEventDetail()
        viewModel.selectDate(date)
    }

    private func jumpToDate(_ date: Date) {
        if viewModel.page != .calendar { viewModel.page = .calendar }
        viewModel.showMonth(containing: date, calendar: displayCalendar)
        handleDateSelection(date)
    }

    private var holidayDataNotice: String? {
        let preferences = settingsStore.menuBarPreferences
        guard let regionID = preferences.workRegionID,
              let provider = HolidayProviderRegistry.live.provider(for: regionID),
              provider.descriptor.availableHolidaySets.contains(where: {
                  isHolidaySetEnabled($0.id) && ($0.supportedKinds.contains(.statutoryHoliday)
                    || $0.supportedKinds.contains(.publicHoliday))
              }) else {
            return nil
        }

        let year = viewModel.displayedYear
        guard year >= viewModel.currentYear else {
            return nil
        }

        switch provider.datasetAvailability(forYear: year) {
        case .missing:
            return LF("Holiday data for %d has not been synced", year)
        case .invalid:
            return LF("Holiday data for %d could not be read", year)
        case .cache, .bundled:
            return nil
        }
    }

    private func handleOpenVacationGuide() {
        onPresentVacationGuide(viewModel.displayedMonth, jumpToDate)
    }

    private func handleResetToToday() {
        dismissEventDetail()
        viewModel.resetToToday()
        viewModel.selectDate(timeRefreshCoordinator.currentDate, followsCurrentDay: true)
    }

    private func refreshInfoStrips() {
        let date = viewModel.selectedDate ?? timeRefreshCoordinator.currentDate

        if settingsStore.menuBarPreferences.showAlmanac {
            almanacDescriptor = almanacService.describe(date: date, calendar: displayCalendar)
        } else {
            almanacDescriptor = nil
        }

        refreshWeather(for: date)
    }

    private func refreshWeather(for date: Date) {
        guard settingsStore.menuBarPreferences.showWeather else {
            clearWeather()
            return
        }

        let expectedLocation = preferredWeatherLocation
        let expectedProviderConfiguration = settingsStore.weatherProviderConfiguration()
        if weatherService.manualLocation != expectedLocation
            || weatherService.providerConfiguration != expectedProviderConfiguration {
            dismissWeatherDetail()
            cancelWeatherLoad()
            weatherService = WeatherService(
                manualLocation: expectedLocation,
                providerConfiguration: expectedProviderConfiguration,
                locationResolver: CoreLocationWeatherLocationResolver()
            )
        }

        cancelWeatherLoad()
        weatherDescriptor = nil
        isLoadingWeather = true
        lastWeatherRefreshTime = timeRefreshCoordinator.currentDate
        lastWeatherRequestedDate = date

        let requestID = UUID()
        weatherRequestID = requestID
        let requestedDate = date
        let requestedCalendar = displayCalendar
        let service = weatherService

        weatherTask = Task {
            let descriptor = await service.describe(date: requestedDate, calendar: requestedCalendar)
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard weatherRequestID == requestID else { return }
                guard settingsStore.menuBarPreferences.showWeather else {
                    clearWeather()
                    return
                }
                guard weatherService.manualLocation == expectedLocation else { return }
                guard weatherService.providerConfiguration == expectedProviderConfiguration else { return }

                let currentSelectedDate = viewModel.selectedDate ?? timeRefreshCoordinator.currentDate
                guard requestedCalendar.isDate(currentSelectedDate, inSameDayAs: requestedDate) else { return }

                weatherDescriptor = descriptor.hasContent ? descriptor : nil
                isLoadingWeather = false
                weatherTask = nil
            }
        }
    }

    private func clearWeather() {
        cancelWeatherLoad()
        dismissWeatherDetail()
        weatherDescriptor = nil
        lastWeatherRefreshTime = nil
        lastWeatherRequestedDate = nil
    }

    private func cancelWeatherLoad() {
        weatherTask?.cancel()
        weatherTask = nil
        weatherService.cancelInFlightSnapshot()
        weatherRequestID = UUID()
        isLoadingWeather = false
    }

    private func handleOpenWeatherDetails() {
        guard settingsStore.menuBarPreferences.showWeather else { return }
        guard weatherDescriptor?.hasContent == true else { return }

        if isWeatherDetailPresented {
            dismissWeatherDetail()
            return
        }

        dismissEventDetail()
        loadWeatherDetails()
    }

    private func handleOpenPomodoroStatistics() {
        if isPomodoroStatisticsPresented {
            dismissPomodoroStatistics()
            return
        }

        dismissEventDetail()
        dismissWeatherDetail()
        isPomodoroStatisticsPresented = true
        onPresentPomodoroStatisticsWindow {
            isPomodoroStatisticsPresented = false
        }
    }

    private func dismissPomodoroStatistics() {
        isPomodoroStatisticsPresented = false
        onDismissPomodoroStatisticsWindow()
    }

    private func loadWeatherDetails() {
        guard !isLoadingWeatherDetails else { return }

        let expectedLocation = preferredWeatherLocation
        let expectedProviderConfiguration = settingsStore.weatherProviderConfiguration()
        let requestID = UUID()
        let requestedCalendar = displayCalendar
        let service = weatherService

        weatherDetailRequestID = requestID
        isLoadingWeatherDetails = true
        weatherDetailTask?.cancel()
        weatherDetailTask = Task {
            let overview = await service.forecastOverview(days: 10, calendar: requestedCalendar)
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard weatherDetailRequestID == requestID else { return }
                guard settingsStore.menuBarPreferences.showWeather else {
                    dismissWeatherDetail()
                    return
                }
                guard weatherService.manualLocation == expectedLocation else { return }
                guard weatherService.providerConfiguration == expectedProviderConfiguration else { return }

                isLoadingWeatherDetails = false
                weatherDetailTask = nil

                guard overview.hasContent else { return }
                isWeatherDetailPresented = true
                onPresentWeatherDetailWindow(overview) {
                    isWeatherDetailPresented = false
                }
            }
        }
    }

    private func dismissWeatherDetail() {
        weatherDetailTask?.cancel()
        weatherDetailTask = nil
        weatherDetailRequestID = UUID()
        isLoadingWeatherDetails = false
        isWeatherDetailPresented = false
        onDismissWeatherDetailWindow()
    }

    private func loadEvents(for date: Date) {
        let preferences = settingsStore.menuBarPreferences

        guard preferences.effectiveEventListMode == .day else {
            clearLoadedEvents()
            return
        }

        guard preferences.hasEnabledEventSources else {
            clearLoadedEvents()
            return
        }

        if eventService.isAuthorized {
            eventService.fetchCalendars()
        }

        if eventService.remindersAuthorized {
            eventService.fetchReminderCalendars()
        }

        isLoadingEvents = true
        let requestID = UUID()
        eventsRequestID = requestID
        let requestedDate = date
        let calendar = CalendarItemDateResolver.snapshot(displayCalendar)
        Task {
            let items = await eventService.fetchCalendarItems(
                for: date,
                enabledCalendarIDs: preferences.enabledCalendarIDs,
                enabledReminderCalendarIDs: preferences.enabledReminderCalendarIDs,
                showCalendarEvents: preferences.showCalendarEvents,
                showReminders: preferences.showReminders,
                calendar: calendar
            )
            await MainActor.run {
                guard eventsRequestID == requestID,
                      settingsStore.menuBarPreferences.effectiveEventListMode == .day,
                      displayCalendar.timeZone.identifier == calendar.timeZone.identifier else { return }
                guard viewModel.selectedDate == requestedDate else { return }
                itemsForSelectedDate = items
                syncSelectedEvent(with: items)
                isLoadingEvents = false
            }
        }
    }

    private func refreshEventsForCurrentSelection(selectingTodayIfNeeded: Bool = false) {
        let preferences = settingsStore.menuBarPreferences

        guard preferences.effectiveEventListMode == .day else {
            clearLoadedEvents()
            return
        }

        if eventService.isAuthorized {
            eventService.fetchCalendars()
        }

        if eventService.remindersAuthorized {
            eventService.fetchReminderCalendars()
        }

        if let selectedDate = viewModel.selectedDate {
            loadEvents(for: selectedDate)
        } else if selectingTodayIfNeeded {
            viewModel.selectDate(timeRefreshCoordinator.currentDate, followsCurrentDay: true)
        }
    }

    private func clearLoadedEvents() {
        eventsRequestID = UUID()
        itemsForSelectedDate = []
        isLoadingEvents = false
        guard viewModel.page != .search, !selectedReminderIsOnBoard else { return }
        viewModel.clearSelectedEvent()
        onDismissEventDetailWindow()
    }

    /// Resets pagination and loads page one: clears loaded items, returns
    /// both cursors to today's midnight and
    /// loads the first future page (10 items, today's all-day included).
    /// Fired by the popover presentation generation (onAppear as the
    /// first-open fallback) and by authorization, settings, store and
    /// day-change refreshes so data changes restart from page one.
    private func resetUpcomingPaginationAndLoadFirstPage() {
        let preferences = settingsStore.menuBarPreferences

        guard preferences.effectiveEventListMode == .overview,
              eventService.isAuthorized || (preferences.upcomingIncludeReminders && eventService.remindersAuthorized) else {
            clearLoadedUpcoming()
            return
        }

        if eventService.isAuthorized {
            eventService.fetchCalendars()
        }

        if eventService.remindersAuthorized {
            eventService.fetchReminderCalendars()
        }

        // Reset before loading: bumping both request IDs invalidates
        // in-flight loads, stale results dropped by each direction's race
        // guard; resume flags return false since page one is never a resume
        upcomingPastRequestID = UUID()
        upcomingFutureRequestID = UUID()
        isUpcomingPastResumingWindow = false
        isUpcomingFutureResumingWindow = false
        upcomingItems = []
        isLoadingUpcomingPast = false
        isLoadingUpcomingFuture = false
        upcomingFutureCursor = displayCalendar.startOfDay(
            for: timeRefreshCoordinator.currentDate
        )
        upcomingPastCursor = displayCalendar.startOfDay(
            for: timeRefreshCoordinator.currentDate
        )
        loadUpcomingPage(direction: .future)
    }

    /// Loads one page in one direction: loops 30-day windows from the
    /// cursor through the pure slicing function until the page fills, the
    /// end is proven or the 12-window cap (about 360 days) is hit against
    /// pathological data. Directions never block each other; results stale
    /// after a reset are dropped by the per-direction race guard.
    private func loadUpcomingPage(direction: UpcomingPageDirection) {
        let preferences = settingsStore.menuBarPreferences
        guard preferences.effectiveEventListMode == .overview else { return }
        guard let startCursor = direction == .future
            ? upcomingFutureCursor
            : upcomingPastCursor else {
            return
        }

        // Per-direction in-flight guard; the request ID joins this
        // direction's race domain only, and the resume flag is snapshotted
        // across the fetch (written back by the previous completion block)
        let requestID: UUID
        let startIsResumingWindow: Bool
        switch direction {
        case .past:
            guard !isLoadingUpcomingPast else { return }
            isLoadingUpcomingPast = true
            requestID = UUID()
            upcomingPastRequestID = requestID
            startIsResumingWindow = isUpcomingPastResumingWindow
        case .future:
            guard !isLoadingUpcomingFuture else { return }
            isLoadingUpcomingFuture = true
            requestID = UUID()
            upcomingFutureRequestID = requestID
            startIsResumingWindow = isUpcomingFutureResumingWindow
        }

        let now = timeRefreshCoordinator.currentDate
        // The day-limit setting (30/90/180/unlimited) becomes the future
        // direction's absolute end; 0 means unlimited. Unused for past.
        let futureLimitEnd: Date? = preferences.upcomingDayLimit > 0
            ? displayCalendar.date(byAdding: .day, value: preferences.upcomingDayLimit, to: now)
            : nil

        var loadedIdentifiers = Set(upcomingItems.map(\.selectionIdentifier))
        let enabledCalendarIDs = preferences.upcomingEnabledCalendarIDs
        let includeReminders = preferences.upcomingIncludeReminders
        let enabledReminderCalendarIDs = preferences.upcomingEnabledReminderCalendarIDs
        let calendar = CalendarItemDateResolver.snapshot(displayCalendar)
        let service = eventService

        Task {
            var collected: [CalendarItem] = []
            var cursor = startCursor
            // Whether the first window resumes a page-full interruption;
            // handed across windows below via isPageFull
            var isResumingWindow = startIsResumingWindow
            var isExhausted = false
            var queriedWindowCount = 0

            while !isExhausted,
                  collected.count < RootPopoverView.upcomingPageSize,
                  queriedWindowCount < RootPopoverView.upcomingPageMaxWindows {
                let activeRequestID = direction == .past
                    ? upcomingPastRequestID
                    : upcomingFutureRequestID
                guard activeRequestID == requestID,
                      settingsStore.menuBarPreferences.effectiveEventListMode == .overview,
                      displayCalendar.timeZone.identifier == calendar.timeZone.identifier else { return }
                // Future window [cursor, cursor+30d) clipped to the user
                // limit; past window [cursor-30d, cursor), cursor = upper
                // bound
                let windowStart: Date
                let windowEnd: Date
                switch direction {
                case .future:
                    windowStart = cursor
                    var end = calendar.date(
                        byAdding: .day,
                        value: RootPopoverView.upcomingPageWindowDays,
                        to: cursor
                    ) ?? cursor
                    if let futureLimitEnd, end > futureLimitEnd {
                        end = futureLimitEnd
                    }
                    windowEnd = end
                case .past:
                    windowEnd = cursor
                    windowStart = calendar.date(
                        byAdding: .day,
                        value: -RootPopoverView.upcomingPageWindowDays,
                        to: cursor
                    ) ?? cursor
                }
                guard windowEnd > windowStart else {
                    isExhausted = true
                    break
                }

                queriedWindowCount += 1
                let windowItems = await service.fetchUpcomingCalendarItems(
                    pastStart: windowStart,
                    futureEnd: windowEnd,
                    enabledCalendarIDs: enabledCalendarIDs,
                    includeReminders: includeReminders,
                    enabledReminderCalendarIDs: enabledReminderCalendarIDs,
                    calendar: calendar
                )
                guard displayCalendar.timeZone.identifier == calendar.timeZone.identifier else { return }
                let step = RootPopoverView.advanceUpcomingPage(
                    direction: direction,
                    windowItems: windowItems,
                    windowStart: windowStart,
                    windowEnd: windowEnd,
                    collectedCount: collected.count,
                    loadedIdentifiers: loadedIdentifiers,
                    pageSize: RootPopoverView.upcomingPageSize,
                    futureLimitEnd: futureLimitEnd,
                    isResumingWindow: isResumingWindow,
                    calendar: calendar
                )
                collected.append(contentsOf: step.slice.takenItems)
                for item in step.slice.takenItems {
                    loadedIdentifiers.insert(item.selectionIdentifier)
                }
                // Page-full: the next round resumes this window, and a
                // resume window yielding nothing new is not the past end
                isResumingWindow = step.slice.isPageFull
                if let nextWindowStart = step.nextWindowStart {
                    cursor = nextWindowStart
                }
                isExhausted = step.isExhausted
            }

            // Window cap reached while under-full: return what we have as
            // the end (nil cursor)
            let hitWindowCap = !isExhausted
                && collected.count < RootPopoverView.upcomingPageSize
            let nextCursor: Date? = (isExhausted || hitWindowCap) ? nil : cursor
            // Page-full finish keeps the cursor inside the window for the
            // same-window resume; exhausted/capped finishes get a nil cursor
            // and clear the flag
            let endedWithPageFull = nextCursor != nil
                && collected.count >= RootPopoverView.upcomingPageSize

            await MainActor.run {
                guard displayCalendar.timeZone.identifier == calendar.timeZone.identifier else { return }
                // Only this direction's race domain is checked: the other
                // direction bumping its own ID never invalidates this result
                switch direction {
                case .past:
                    guard upcomingPastRequestID == requestID else { return }
                    upcomingPastCursor = nextCursor
                    isUpcomingPastResumingWindow = endedWithPageFull
                    isLoadingUpcomingPast = false
                case .future:
                    guard upcomingFutureRequestID == requestID else { return }
                    upcomingFutureCursor = nextCursor
                    isUpcomingFutureResumingWindow = endedWithPageFull
                    isLoadingUpcomingFuture = false
                }
                upcomingItems.append(contentsOf: collected)
            }
        }
    }

    /// Top entry row: loads one past page. Ignored while exhausted or
    /// already loading.
    private func handleLoadMoreUpcomingPast() {
        loadUpcomingPage(direction: .past)
    }

    /// Bottom sentinel: loads the next future page; same guard semantics.
    private func handleLoadMoreUpcomingFuture() {
        loadUpcomingPage(direction: .future)
    }

    private func clearLoadedUpcoming() {
        upcomingPastRequestID = UUID()
        upcomingFutureRequestID = UUID()
        isUpcomingPastResumingWindow = false
        isUpcomingFutureResumingWindow = false
        upcomingItems = []
        isLoadingUpcomingPast = false
        isLoadingUpcomingFuture = false
        upcomingFutureCursor = nil
        upcomingPastCursor = nil
    }

    private var selectedReminderIsOnBoard: Bool {
        guard let identifier = viewModel.selectedEventIdentifier,
              settingsStore.menuBarPreferences.showRemindersBoard, eventService.remindersAuthorized else { return false }
        return boardData?.remindersByID.values.contains { CalendarItem.reminder($0).selectionIdentifier == identifier } == true
    }

    private func syncSelectedEvent(with items: [CalendarItem]) {
        guard viewModel.page != .search, let selectedIdentifier = viewModel.selectedEventIdentifier,
              !selectedReminderIsOnBoard else { return }
        let found = items.contains { item in
            return item.selectionIdentifier == selectedIdentifier
        }
        guard found else {
            viewModel.clearSelectedEvent()
            onDismissEventDetailWindow()
            return
        }
    }

    private func handleEventSelection(_ event: EKEvent) {
        let shouldPresent = viewModel.toggleEventSelection(identifier: event.selectionIdentifier)
        if shouldPresent {
            onPresentEventDetailWindow(
                event,
                { event in
                    handleEditEvent(event)
                },
                { event in
                    handleDeleteEvent(event)
                },
                {
                    viewModel.clearSelectedEvent()
                }
            )
        } else {
            onDismissEventDetailWindow()
        }
    }

    private func handleToggleReminder(_ reminder: EKReminder) {
        do {
            try eventService.toggleReminderCompletion(reminder)
            let boardReminder = boardData?.remindersByID[reminder.boardIdentifier]
            if boardReminder === reminder {
                refreshBoardPresentation()
            } else if boardReminder != nil {
                loadBoard()
            }
            refreshEventsForCurrentSelection()
            if reminder.isCompleted,
               boardReminder === reminder,
               let boardData,
               !settingsStore.menuBarPreferences.boardShowCompleted {
                let retentionSeconds = settingsStore.menuBarPreferences.boardCompletedRetentionSeconds
                if retentionSeconds > 0 {
                    scheduleBoardRetentionRefresh(
                        after: Array(boardData.remindersByID.values),
                        windowStart: Date().addingTimeInterval(-Double(retentionSeconds)),
                        retentionSeconds: retentionSeconds
                    )
                }
            }
            // Completed reminders drop straight out of the loaded pages;
            // cursors and scroll stay put, a full reload waits for the next
            // open or data refresh
            let toggledIdentifier = CalendarItem.reminder(reminder).selectionIdentifier
            if reminder.isCompleted {
                upcomingItems.removeAll { $0.selectionIdentifier == toggledIdentifier }
            }
            if viewModel.selectedEventIdentifier == toggledIdentifier {
                presentReminderDetail(reminder)
            }
        } catch {
            presentItemError(title: L("Failed to Update Reminder Status"), error: error)
        }
    }

    private func refreshAfterReminderChange() {
        refreshEventsForCurrentSelection()
        loadBoard()
    }

    private func refreshBoardPresentation() {
        guard let boardData else { return }
        updateBoard(with: Array(boardData.remindersByID.values))
    }

    private func updateBoard(with reminders: [EKReminder]) {
        let preferences = settingsStore.menuBarPreferences
        let snapshot = BoardSnapshot.make(
            reminders: reminders,
            now: timeRefreshCoordinator.currentDate,
            calendar: displayCalendar,
            groupingMode: preferences.boardGroupingMode,
            colorMode: preferences.boardColorMode,
            colorPreferences: preferences.boardColorPreferences,
            showCompleted: preferences.boardShowCompleted,
            retentionSeconds: preferences.boardCompletedRetentionSeconds
        )
        boardData = RemindersBoardData(reminders: reminders, snapshot: snapshot)
    }

    private func loadBoard() {
        let preferences = settingsStore.menuBarPreferences
        let requestID = UUID()
        boardRequestID = requestID
        boardRetentionRefreshTask?.cancel()

        guard viewModel.page == .reminders, preferences.showRemindersBoard, eventService.remindersAuthorized else {
            boardData = nil
            return
        }

        let enabledCalendarIDs = preferences.boardEnabledReminderCalendarIDs
        let includeCompleted = preferences.boardShowCompleted
        let retentionSeconds = preferences.boardCompletedRetentionSeconds
        let recentCompletedWindowStart = includeCompleted || retentionSeconds <= 0
            ? nil
            : Date().addingTimeInterval(-Double(retentionSeconds))

        Task {
            guard boardRequestID == requestID else { return }
            let reminders = await eventService.fetchBoardReminders(
                enabledCalendarIDs: enabledCalendarIDs,
                includeCompleted: includeCompleted,
                recentCompletedWindowStart: recentCompletedWindowStart
            )
            await MainActor.run {
                let currentPreferences = settingsStore.menuBarPreferences
                guard boardRequestID == requestID, viewModel.page == .reminders,
                      eventService.remindersAuthorized, currentPreferences.showRemindersBoard,
                      currentPreferences.boardEnabledReminderCalendarIDs == enabledCalendarIDs,
                      currentPreferences.boardShowCompleted == includeCompleted,
                      currentPreferences.boardCompletedRetentionSeconds == retentionSeconds
                else { return }
                let wasSelectedOnBoard = selectedReminderIsOnBoard
                updateBoard(with: reminders)
                if wasSelectedOnBoard {
                    syncSelectedEvent(with: itemsForSelectedDate + upcomingItems)
                }
                if let recentCompletedWindowStart {
                    scheduleBoardRetentionRefresh(
                        after: reminders, windowStart: recentCompletedWindowStart, retentionSeconds: retentionSeconds
                    )
                }
            }
        }
    }

    private func scheduleBoardRetentionRefresh(after reminders: [EKReminder], windowStart: Date, retentionSeconds: Int) {
        boardRetentionRefreshTask?.cancel()
        let earliestCompletedDate = reminders
            .filter(\.isCompleted)
            .compactMap(\.completionDate)
            .filter { $0 > windowStart }
            .min()
        guard let earliestCompletedDate else { return }

        let remaining = max(0.05, Double(retentionSeconds) - Date().timeIntervalSince(earliestCompletedDate))

        boardRetentionRefreshTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            } catch {
                // Cancelled by a newer schedule; the new task takes over.
                return
            }
            loadBoard()
        }
    }

    private func handleOpenReminder(_ reminder: EKReminder) {
        let item = CalendarItem.reminder(reminder)
        let shouldPresent = viewModel.toggleEventSelection(identifier: item.selectionIdentifier)
        if shouldPresent {
            presentReminderDetail(reminder)
        } else {
            onDismissEventDetailWindow()
        }
    }

    private func presentReminderDetail(_ reminder: EKReminder) {
        onPresentReminderDetailWindow(
            reminder,
            handleToggleReminder,
            handleEditReminder,
            handleDeleteReminder,
            { viewModel.clearSelectedEvent() }
        )
    }

    private func handleEditEvent(_ event: EKEvent) {
        guard event.calendar.allowsContentModifications else { return }

        if eventService.isAuthorized {
            eventService.fetchCalendars()
        }
        if eventService.remindersAuthorized {
            eventService.fetchReminderCalendars()
        }

        onPresentItemEditor(
            .editEvent(event),
            eventService.writableCalendars,
            eventService.writableReminderCalendars,
            { request in
                try eventService.updateEvent(event, with: request)
                refreshEventsForCurrentSelection()
            },
            { _ in },
            {
                viewModel.clearSelectedEvent()
            }
        )
    }

    private func handleEditReminder(_ reminder: EKReminder) {
        guard reminder.calendar.allowsContentModifications else { return }

        if eventService.isAuthorized {
            eventService.fetchCalendars()
        }
        if eventService.remindersAuthorized {
            eventService.fetchReminderCalendars()
        }

        onPresentItemEditor(
            .editReminder(reminder),
            eventService.writableCalendars,
            eventService.writableReminderCalendars,
            { _ in },
            { request in
                try eventService.updateReminder(reminder, with: request)
                refreshAfterReminderChange()
            },
            {
                viewModel.clearSelectedEvent()
            }
        )
    }

    private func handleDeleteEvent(_ event: EKEvent) {
        do {
            try eventService.deleteEvent(event)
            dismissEventDetail()
            refreshEventsForCurrentSelection()
        } catch {
            presentItemError(title: L("Failed to Delete Event"), error: error)
        }
    }

    private func handleDeleteReminder(_ reminder: EKReminder) {
        do {
            try eventService.deleteReminder(reminder)
            dismissEventDetail()
            refreshAfterReminderChange()
        } catch {
            presentItemError(title: L("Failed to Delete Reminder"), error: error)
        }
    }

    private func presentItemError(title: String, error: Error) {
        let alert = NSAlert(error: error)
        alert.messageText = title
        alert.runModal()
    }

    private func handleCreateItem(
        kind: CalendarItemCreationKind? = nil,
        initialTimeRange: CalendarItemCreationTimeRange? = nil,
        preferredReminderCalendarIDs: [String]? = nil,
        smartInput: SmartEntryInput? = nil
    ) {
        let selectedDate = viewModel.selectedDate ?? timeRefreshCoordinator.currentDate
        if initialTimeRange != nil, !canCreateEvent {
            return
        }
        let initialKind = kind ?? (initialTimeRange != nil || canCreateEvent ? .event : .reminder)

        dismissEventDetail()
        if eventService.isAuthorized {
            eventService.fetchCalendars()
        }
        if eventService.remindersAuthorized {
            eventService.fetchReminderCalendars()
        }

        if smartInput == nil, initialKind == .event && eventService.writableCalendars.isEmpty {
            creationError = L("No writable calendar is available.")
            return
        }
        if smartInput == nil, initialKind == .reminder && eventService.writableReminderCalendars.isEmpty {
            creationError = L("No writable reminder list is available.")
            return
        }
        let scope = CalendarSearchScope(settingsStore.menuBarPreferences)
        onPresentItemComposer(
            initialKind,
            selectedDate,
            initialTimeRange,
            SmartEntryContext(
                input: smartInput,
                eventService: eventService,
                settings: settingsStore,
                onDataChanged: refreshAfterReminderChange,
                onLocateDate: jumpToDate
            ),
            CalendarSearchScope.prioritizingVisible(eventService.writableCalendars, ids: scope.calendars),
            CalendarSearchScope.prioritizingVisible(
                eventService.writableReminderCalendars,
                ids: preferredReminderCalendarIDs ?? scope.reminders
            ),
            { request in
                _ = try eventService.createEvent(request)
                refreshEventsForCurrentSelection()
            },
            { request in
                _ = try eventService.createReminder(request)
                refreshAfterReminderChange()
            },
            {
                viewModel.clearSelectedEvent()
            }
        )
    }

    private func dismissEventDetail() {
        viewModel.clearSelectedEvent()
        onDismissEventDetailWindow()
    }

    private var displayCalendar: Calendar {
        settingsStore.displayCalendar
    }

    private func makeSelectedDateSummary(visibleDays: [CalendarDay]) -> SelectedDateSummary {
        SelectedDateSummaryFactory(calendar: displayCalendar, registry: .live).make(
            selectedDate: viewModel.selectedDate,
            currentDate: timeRefreshCoordinator.currentDate,
            displayedMonth: viewModel.displayedMonth,
            preferences: settingsStore.menuBarPreferences,
            locale: AppLocalization.locale,
            showsLunarDate: LocaleFeatureAvailability.showLunarFeatures && settingsStore.menuBarPreferences.showGridLunar,
            offText: L("OFF"),
            workText: L("WRK"),
            visibleDays: visibleDays
        )
    }

    private var preferredWeatherLocation: WeatherLocation? {
        settingsStore.menuBarPreferences.locationMode == .manual
            ? settingsStore.menuBarPreferences.manualLocation
            : nil
    }

    private var canCreateEvent: Bool {
        settingsStore.menuBarPreferences.needsCalendar
            && eventService.isAuthorized
            && !eventService.writableCalendars.isEmpty
    }

    private var canCreateReminder: Bool {
        settingsStore.menuBarPreferences.needsReminders
            && eventService.remindersAuthorized
            && !eventService.writableReminderCalendars.isEmpty
    }

    private func shouldAutoRefreshWeather(at currentDate: Date) -> Bool {
        guard settingsStore.menuBarPreferences.showWeather else { return false }
        guard weatherTask == nil else { return false }

        if let selectedDate = viewModel.selectedDate,
           let lastRequestedDate = lastWeatherRequestedDate,
           !displayCalendar.isDate(selectedDate, inSameDayAs: lastRequestedDate) {
            return false
        }

        guard let lastWeatherRefreshTime else { return true }
        return currentDate.timeIntervalSince(lastWeatherRefreshTime) >= weatherAutoRefreshInterval
    }

    private static func weekendColumnIndices(for calendar: Calendar) -> Set<Int> {
        let firstWeekday = calendar.firstWeekday
        let weekendDays = [1, 7]
        var indices = Set<Int>()
        for weekday in weekendDays {
            let adjustedIndex = (weekday - firstWeekday + 7) % 7
            indices.insert(adjustedIndex)
        }
        return indices
    }

    private var showVacationGuideButton: Bool {
        LocaleFeatureAvailability.showVacationGuideFeatures
            && ["mainland-cn", "hong-kong"].contains(settingsStore.menuBarPreferences.workRegionID ?? "")
    }

    private var isVacationGuideEnabled: Bool {
        let isHongKong = settingsStore.menuBarPreferences.workRegionID == "hong-kong"
        return showVacationGuideButton && isHolidaySetEnabled(isHongKong ? "public-holidays" : "statutory-holidays")
    }

    private var vacationGuideDisabledReason: String? {
        guard showVacationGuideButton, !isVacationGuideEnabled else {
            return nil
        }

        return "请先在地区设置中启用工作地的假日"
    }

    private func isHolidaySetEnabled(_ holidaySetID: String) -> Bool {
        let enabledSetIDs = settingsStore.menuBarPreferences.enabledHolidayIDs
        return enabledSetIDs.isEmpty || enabledSetIDs.contains(holidaySetID)
    }

    private var displayedMonth: CalendarMonthDisplay {
        let factory = CalendarDayFactory(
            calendar: displayCalendar,
            registry: .live,
            now: { timeRefreshCoordinator.currentDate }
        )
        return factory.makeVisibleMonth(
            for: viewModel.displayedMonth,
            preferences: settingsStore.menuBarPreferences,
            selectedDate: viewModel.selectedDate
        )
    }
}
