import AppKit
import SwiftUI
import EventKit
import UniformTypeIdentifiers

enum SmartEntryPasteSource: Equatable {
    case general
    case sample(String?)

    func read() -> SmartEntryInput? {
        switch self {
        case .general: SmartEntryInput.paste(from: .general)
        case .sample(let text): text.map(SmartEntryInput.text)
        }
    }
}

extension EnvironmentValues {
    @Entry var smartEntryPasteSource = SmartEntryPasteSource.general
}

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

private struct CalendarSettingsButton: View {
    @ObservedObject private var updates = UpdateChecker.shared

    var body: some View {
        let label = updates.hasUnreadUpdate ? LF("%@, update available", L("Settings")) : L("Settings")
        Button {
            NSApp.sendAction(#selector(AppDelegate.openSettings), to: nil, from: nil)
        } label: {
            Image(systemName: "gearshape")
                .frame(width: 24, height: 24)
                .overlay(alignment: .topTrailing) {
                    if updates.hasUnreadUpdate {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 7, height: 7)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .help(label)
        .keyboardShortcut(",", modifiers: .command)
        .accessibilityIdentifier("calendar-popover-settings")
    }
}

struct CalendarPopoverView: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.usesLiquidGlass) private var usesLiquidGlass
    @Environment(\.smartEntryPasteSource) private var smartEntryPasteSource
    @ObservedObject var eventService: EventService
    @ObservedObject var settingsStore: SettingsStore
    let dayActivities: [Date: CalendarDayActivity]
    let showsDayMarkerSummary: Bool
    let isLoadingDayActivities: Bool
    let availableMarkers: CalendarDayMarkerVisibility
    let upcomingEventMonitor: UpcomingEventMonitor?
    let panelOrder: [PanelModule]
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
    let month: CalendarMonthDisplay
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
    let selectedDate: Date?
    let items: [CalendarItem]
    let selectedEventIdentifier: String?
    let isLoadingEvents: Bool
    let timeRefreshCoordinator: TimeRefreshCoordinator
    let selectedDateSummary: SelectedDateSummary
    let almanac: AlmanacDescriptor?
    let showAlmanac: Bool
    let weather: WeatherCalendarModel
    let isWeatherDetailPresented: Bool
    let pomodoroTimer: PomodoroTimerController
    let pomodoroStats: PomodoroStatsStore
    let isPomodoroStatisticsPresented: Bool
    let pendingPomodoroScroll: Binding<Bool>
    let showVacationGuideButton: Bool
    let isVacationGuideEnabled: Bool
    let vacationGuideDisabledReason: String?
    let canCreateEvent: Bool
    let canCreateReminder: Bool
    let suspendedDraft: CalendarItemDraftKind?
    let isConfirmingDraftReplacement: Bool
    let onCollapseComposer: (() -> Void)?
    let onResumeDraft: () -> Void
    let onReplaceDraft: () -> Void
    let onPreviousMonth: () -> Void
    let onNextMonth: () -> Void
    let onSelectYear: () -> Void
    let onSelectMonth: () -> Void
    let onSelectYearValue: (Int) -> Void
    let onSelectMonthValue: (Int) -> Void
    let onDismissPicker: () -> Void
    let onSelectDate: (Date) -> Void
    let onJumpToDate: (Date) -> Void
    let onSelectEvent: (EKEvent) -> Void
    let onShowUpcomingDetails: (EKEvent) -> Void
    let onToggleReminder: (EKReminder) -> Void
    let onOpenReminder: (EKReminder) -> Void
    let onCreateItem: (CalendarItemCreationKind?) -> Void
    let onSmartEntry: (SmartEntryInput) -> Void
    let onOpenReminderList: () -> Void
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
    let onShowPomodoroEvent: (EventAlertID) -> Void
    let onQuit: () -> Void
    @FocusState private var calendarFocused: Bool
    @State private var pinsMonthCounts = false
    @State private var isOptionPressed = false

    private var preferences: MenuBarPreferences { settingsStore.menuBarPreferences }
    private var canSearch: Bool { eventListMode != nil || preferences.showRemindersBoard }
    private var visibleMarkers: CalendarDayMarkerVisibility {
        availableMarkers.filtered(by: settingsStore.dayMarkerFilter)
    }

    var body: some View {
        mainPanel
            .frame(width: PopoverSurfaceMetrics.calendarWidth(compact: preferences.compactPopover))
            .themePopoverBackground()
            .focusable()
            .focused($calendarFocused)
            // The selected day shows keyboard navigation. Keep focus rings for individual controls.
            .focusEffectDisabled(calendarFocused)
            .onChange(of: presentationGeneration, initial: true) { _, _ in
                calendarFocused = true
                pinsMonthCounts = false
                isOptionPressed = visibleMarkers != .none && NSEvent.modifierFlags.contains(.option)
            }
            .onChange(of: selectionMode == .calendar && visibleMarkers == .none) { _, noMarkers in
                guard noMarkers else { return }
                pinsMonthCounts = false
                isOptionPressed = false
            }
            .onDrop(of: [.image], isTargeted: nil) { providers in
                guard selectionMode == .calendar else { return false }
                onSmartEntry(.drop(providers))
                return true
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .escape, "n", "N"]) { press in
                guard let action = keyboardAction(for: press) else { return .ignored }
                // SwiftUI may dispatch key presses while updating the focus tree.
                Task { @MainActor in action() }
                return .handled
            }
            .background {
                if selectionMode == .calendar && calendarFocused {
                    CalendarPasteMonitor {
                        guard let input = smartEntryPasteSource.read() else { return false }
                        Task { @MainActor in onSmartEntry(input) }
                        return true
                    }
                    .frame(width: 0, height: 0)
                }
                if visibleMarkers != .none {
                    OptionKeyMonitor(isPressed: $isOptionPressed)
                        .frame(width: 0, height: 0)
                }
            }
    }

    private func keyboardAction(for press: KeyPress) -> (() -> Void)? {
        if selectionMode != .calendar {
            return press.key == .escape ? onDismissPicker : nil
        }
        let modifiers = press.modifiers.intersection([.command, .shift, .control, .option])
        switch (press.key, modifiers) {
        case (.escape, []): return onCollapseComposer
        case (.leftArrow, []): return { onMoveDay(-1) }
        case (.rightArrow, []): return { onMoveDay(1) }
        case (.upArrow, []): return { onMoveDay(-7) }
        case (.downArrow, []): return { onMoveDay(7) }
        case (.leftArrow, .command): return onPreviousMonth
        case (.rightArrow, .command): return onNextMonth
        case ("n", .command), ("N", .command): return { onCreateItem(.event) }
        case ("n", [.command, .shift]), ("N", [.command, .shift]): return { onCreateItem(.reminder) }
        default: return nil
        }
    }

    private var mainPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if selectionMode == .calendar {
                calendarView
            } else {
                ScrollView {
                    if let upcomingEventMonitor {
                        UpcomingMeetingView(monitor: upcomingEventMonitor, onShowDetails: onShowUpcomingDetails)
                    }
                    picker
                }
            }
        }
        .padding(.horizontal, PopoverSurfaceMetrics.outerPadding)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var picker: some View {
        if selectionMode == .year {
            YearPickerView(
                displayedYear: displayedYear,
                currentYear: currentYear,
                onSelectYear: onSelectYearValue,
                onDismiss: onDismissPicker
            )
        } else {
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

    private var calendarView: some View {
        CalendarPopoverScrollView(
            displayedMonth: displayedMonth,
            presentationGeneration: presentationGeneration,
            pendingPomodoroScroll: pendingPomodoroScroll
        ) {
            MonthHeaderView(
                displayedMonth: displayedMonth,
                onPreviousMonth: onPreviousMonth,
                onNextMonth: onNextMonth,
                onSelectYear: onSelectYear,
                onSelectMonth: onSelectMonth,
                onResetToToday: onResetToToday,
                showsCalendarWeather: settingsStore.showsCalendarWeather,
                onToggleCalendarWeather: preferences.canFetchWeather ? {
                    settingsStore.setShowsCalendarWeather(!settingsStore.showsCalendarWeather)
                } : nil
            ) {
                if canSearch || canCreateEvent || canCreateReminder {
                    if !usesLiquidGlass {
                        Divider().frame(height: 16).padding(.horizontal, 3)
                    }
                    HStack(spacing: 2) {
                        if canSearch {
                            Button(action: onSearch) {
                                Image(systemName: "magnifyingglass")
                                    .frame(width: 27, height: 28)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel(L("Search"))
                            .help(L("Search"))
                            .keyboardShortcut("f", modifiers: .command)
                            .accessibilityIdentifier("calendar-search")
                        }
                        creationButton
                    }
                    .padding(.horizontal, usesLiquidGlass ? 3 : 0)
                    .padding(.vertical, usesLiquidGlass ? 2 : 0)
                    .themePopoverControl()
                    .padding(.leading, usesLiquidGlass ? 6 : 0)
                }
            }
            if let suspendedDraft {
                draftRow(suspendedDraft)
            }
        } content: {
            calendarContent
        } footer: {
            if !usesLiquidGlass {
                Divider().padding(.horizontal, -PopoverSurfaceMetrics.outerPadding)
            }
            footerButtons
        }
    }

    @ViewBuilder private func draftRow(_ draft: CalendarItemDraftKind) -> some View {
        if isConfirmingDraftReplacement {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("You already have an unsaved draft."))
                HStack {
                    Button(L("Keep Editing"), action: onResumeDraft)
                        .accessibilityIdentifier("calendar-resume-draft")
                    Spacer()
                    Button(L("Discard and Continue"), role: .destructive, action: onReplaceDraft)
                        .accessibilityIdentifier("calendar-replace-draft")
                }
            }
            .font(.system(size: 12))
            .padding(8)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
        } else {
            Button(action: onResumeDraft) {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.pencil")
                    Text(draft.title).foregroundStyle(Color.primary)
                    Spacer(minLength: 2)
                    Text(L("Keep Editing"))
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 9)
                .frame(minHeight: 30)
                .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("calendar-resume-draft")
        }
    }

    private var calendarContent: some View {
        VStack(alignment: .leading, spacing: PopoverSurfaceMetrics.sectionSpacing) {
            CalendarGridView(
                weekdaySymbols: weekdaySymbols,
                month: month,
                highlightWeekends: highlightWeekends,
                weekendIndices: weekendIndices,
                onSelectDate: onSelectDate,
                dayActivities: dayActivities,
                availableMarkers: availableMarkers,
                visibleMarkers: visibleMarkers,
                showsActivityCounts: pinsMonthCounts || isOptionPressed,
                showLunar: preferences.showGridLunar,
                onJumpToDate: onJumpToDate,
                weatherByDay: preferences.canFetchWeather && settingsStore.showsCalendarWeather ? weather.weatherByDay : [:],
                weatherHoverDate: weather.hoveredDate
            )

            if let upcomingEventMonitor {
                UpcomingMeetingView(monitor: upcomingEventMonitor, onShowDetails: onShowUpcomingDetails)
            }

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

            if showsDayMarkerSummary {
                CalendarDayMarkerSummaryView(
                    activity: selectedDayActivity,
                    availableMarkers: availableMarkers,
                    visibleMarkers: visibleMarkers,
                    pinsMonthCounts: pinsMonthCounts,
                    isLoading: isLoadingDayActivities,
                    onToggleVisibility: { kind in
                        var filter = settingsStore.dayMarkerFilter
                        filter.toggle(kind)
                        settingsStore.setDayMarkerFilter(filter)
                    },
                    onToggleCounts: {
                        pinsMonthCounts.toggle()
                    }
                )
            }

            ForEach(panelOrder, id: \.self) { module in
                panelSection(module)
            }
        }
        .padding(.vertical, 2)
    }

    private var selectedDayActivity: CalendarDayActivity {
        guard let selectedDate else { return .zero }
        return dayActivities[calendar.startOfDay(for: selectedDate)] ?? .zero
    }

    @ViewBuilder
    private func panelSection(_ module: PanelModule) -> some View {
        switch module {
        case .weather:
            if preferences.canFetchWeather {
                WeatherStripView(
                    model: weather,
                    isDetailPresented: isWeatherDetailPresented,
                    onOpenDetails: onOpenWeatherDetails
                )
            } else if preferences.showWeather {
                Label(L("Select a city in Weather settings to see the forecast."), systemImage: "mappin.and.ellipse")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 35, alignment: .leading)
            }
        case .almanac:
            if shouldShowAlmanacStrip, let almanac {
                AlmanacStripView(almanac: almanac)
            }
        case .pomodoro:
            if settingsStore.pomodoroPreferences.isEnabled {
                PomodoroStripView(
                    timer: pomodoroTimer,
                    preferences: settingsStore.pomodoroPreferences,
                    stats: pomodoroStats,
                    isStatisticsPresented: isPomodoroStatisticsPresented,
                    onOpenStatistics: onOpenPomodoroStatistics,
                    onShowEvent: onShowPomodoroEvent
                )
                .id("pomodoro-strip")
                .onChange(of: presentationGeneration, initial: true) { _, _ in
                    pomodoroTimer.refreshPlan()
                }
            }
        case .events:
            eventsSection
        }
    }

    private var footerButtons: some View {
        HStack(spacing: usesLiquidGlass ? 4 : 12) {
            if preferences.showRemindersBoard || showVacationGuideButton {
                footerLinks
                    .padding(.horizontal, usesLiquidGlass ? 10 : 0)
                    .padding(.vertical, usesLiquidGlass ? 4 : 0)
                    .themePopoverControl()
            }
            Spacer(minLength: 0)
            displayControls
                .padding(.horizontal, usesLiquidGlass ? 6 : 0)
                .padding(.vertical, usesLiquidGlass ? 4 : 0)
                .themePopoverControl()
        }
        .themeGlassGroup()
        .buttonStyle(.plain)
        .font(.system(size: 13))
        .foregroundStyle(usesLiquidGlass ? .primary : .secondary)
    }

    private var footerLinks: some View {
        HStack(spacing: 12) {
            if preferences.showRemindersBoard {
                Button(action: onOpenReminderList) {
                    Label(L("提醒清单"), systemImage: "checklist")
                        .foregroundStyle(usesLiquidGlass ? Color.primary : Color.accentColor)
                        .frame(minHeight: 24)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("calendar-popover-reminders-list-button")
                .help(L("提醒清单"))
            }
            if showVacationGuideButton {
                Button(action: onOpenVacationGuide) {
                    Label(L("Leave planner"), systemImage: "beach.umbrella")
                        .foregroundStyle(usesLiquidGlass ? Color.primary : (isVacationGuideEnabled ? .accentColor : .secondary))
                        .frame(minHeight: 24)
                        .contentShape(Rectangle())
                }
                .disabled(!isVacationGuideEnabled)
                .accessibilityIdentifier("vacation-guide-button")
                .help(vacationGuideDisabledReason ?? L("Leave planner"))
            }
        }
    }

    private var displayControls: some View {
        HStack(spacing: usesLiquidGlass ? 6 : 12) {
            CalendarSettingsButton()

            Menu {
                if LocaleFeatureAvailability.showLunarFeatures {
                    Toggle(L("Show lunar dates"), isOn: Binding(
                        get: { preferences.showGridLunar }, set: settingsStore.setShowGridLunar
                    ))
                }
                Toggle(L("Show event and reminder markers"), isOn: Binding(
                    get: { preferences.showDayMarkers }, set: settingsStore.setShowDayMarkers
                ))
                Toggle(L("Hide event and reminder titles"), isOn: Binding(
                    get: { preferences.hideMeetingTitles }, set: settingsStore.setHideMeetingTitles
                ))
                Divider()
                Button(L("Quit"), action: onQuit)
            } label: {
                Image(systemName: preferences.hideMeetingTitles ? "eye.slash" : "slider.horizontal.3")
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(L("Display options"))
            .help(L("Display options"))
            .accessibilityIdentifier("calendar-display-options")
        }
    }

    @ViewBuilder
    private var eventsSection: some View {
        if let eventListMode {
            if !usesLiquidGlass {
                Divider().padding(.horizontal, -PopoverSurfaceMetrics.outerPadding)
            }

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
                    onCreateEventAt: onCreateEventAt,
                    showTimeline: settingsStore.showDayTimeline
                )
            }
        case .overview:
            UpcomingEventsSection(
                items: upcomingItems,
                isLoadingPast: isLoadingUpcomingPast,
                emptyStateText: emptyStateText,
                isLoadingFuture: isLoadingUpcomingFuture,
                hasMorePast: hasMoreUpcomingPast,
                hasMoreFuture: hasMoreUpcomingFuture,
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
            let title = mode == .day ? L("当天安排") : L("近期安排")
            let summary = missingAllSources ? "" : eventCountText
            Text(title)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .accessibilityValue(summary)
                .help(summary.isEmpty ? title : summary)

            Spacer(minLength: 4)

            if mode == .day && !missingAllSources {
                let showTimeline = settingsStore.showDayTimeline
                let actionTitle = showTimeline ? L("Show agenda") : L("Show timeline")
                Button {
                    settingsStore.setShowDayTimeline(!showTimeline)
                } label: {
                    Image(systemName: showTimeline ? "list.bullet" : "clock")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(actionTitle)
                .help(actionTitle)
                .accessibilityIdentifier("calendar-day-layout")
            }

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
    private var creationButton: some View {
        if canCreateEvent || canCreateReminder {
            Button {
                onCreateItem(nil)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 27, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("Add"))
            .accessibilityLabel(L("Add"))
            .contextMenu {
                if canCreateEvent {
                    Button(L("New Event")) { onCreateItem(.event) }
                        .keyboardShortcut("n")
                }
                if canCreateReminder {
                    Button(L("New Reminder")) { onCreateItem(.reminder) }
                        .keyboardShortcut("n", modifiers: [.command, .shift])
                }
                Divider()
                Button(L("New from Text or Screenshot…")) { onSmartEntry(.empty) }
            }
            .accessibilityIdentifier("calendar-popover-add-item-button")
        }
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
}

/// Let the host cap the entire popover using the space below the menu bar.
/// Only the middle section scrolls when the content exceeds that space.
struct CalendarPopoverScrollView<Header: View, Content: View, Footer: View>: View {
    @Environment(\.usesLiquidGlass) private var usesLiquidGlass
    let displayedMonth: Date
    let presentationGeneration: Int
    var pendingPomodoroScroll: Binding<Bool> = .constant(false)
    @ViewBuilder let header: () -> Header
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *), usesLiquidGlass {
            // The month title has no glass backing; a soft edge lets dates show through its text.
            scrollView
                .scrollEdgeEffectStyle(.hard, for: .top)
                .scrollEdgeEffectStyle(.soft, for: .bottom)
                .safeAreaBar(edge: .top, spacing: 8) { header() }
                .safeAreaBar(edge: .bottom, spacing: 8) { footer() }
        } else {
            classicLayout
        }
        #else
        classicLayout
        #endif
    }

    private var classicLayout: some View {
        VStack(alignment: .leading, spacing: 8) {
            header()
            scrollView
            footer()
        }
    }

    private var scrollView: some View {
        ScrollViewReader { scroll in
            ScrollView(.vertical) {
                content().id("calendar-top")
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: presentationGeneration) { _, _ in
                if !pendingPomodoroScroll.wrappedValue { scroll.scrollTo("calendar-top", anchor: .top) }
            }
            .onChange(of: displayedMonth) { _, _ in
                if !pendingPomodoroScroll.wrappedValue { scroll.scrollTo("calendar-top", anchor: .top) }
            }
            .onChange(of: pendingPomodoroScroll.wrappedValue, initial: true) { _, requested in
                guard requested else { return }
                scroll.scrollTo("pomodoro-strip", anchor: .center)
                pendingPomodoroScroll.wrappedValue = false
            }
        }
    }
}

private struct CalendarPasteMonitor: NSViewRepresentable {
    let paste: () -> Bool

    @MainActor final class MonitorView: NSView {
        var monitor: Any?
        var paste: (() -> Bool)?
    }

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak view] event in
            guard let view, let window = view.window, event.window === window, window.isKeyWindow,
                  event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "v", !event.isARepeat,
                  !(window.firstResponder is NSText), !SmartEntryInput.isComposingText else { return event }
            return view.paste?() == true ? nil : event
        }
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) { view.paste = paste }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        if let monitor = view.monitor { NSEvent.removeMonitor(monitor) }
    }
}

private struct OptionKeyMonitor: NSViewRepresentable {
    @Binding var isPressed: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(isPressed: $isPressed)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.install(on: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.isPressed = $isPressed
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    @MainActor
    final class Coordinator {
        var isPressed: Binding<Bool>
        private var keyMonitor: Any?
        private var resignObserver: NSObjectProtocol?

        init(isPressed: Binding<Bool>) {
            self.isPressed = isPressed
        }

        func install(on view: NSView) {
            guard keyMonitor == nil else { return }
            let initiallyPressed = NSEvent.modifierFlags.contains(.option)
            Task { @MainActor in
                self.isPressed.wrappedValue = initiallyPressed
            }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self, weak view] event in
                let pressed = event.modifierFlags.contains(.option)
                Task { @MainActor in
                    guard view?.window?.isKeyWindow == true else { return }
                    self?.isPressed.wrappedValue = pressed
                }
                return event
            }
            resignObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.isPressed.wrappedValue = false
                }
            }
        }

        func remove() {
            if let keyMonitor {
                NSEvent.removeMonitor(keyMonitor)
                self.keyMonitor = nil
            }
            if let resignObserver {
                NotificationCenter.default.removeObserver(resignObserver)
                self.resignObserver = nil
            }
        }
    }
}
