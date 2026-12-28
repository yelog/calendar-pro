import AppKit
import EventKit
import SwiftUI

@MainActor
protocol PopoverPresenting: AnyObject {
    var isShown: Bool { get }
    var behavior: NSPopover.Behavior { get set }
    var animates: Bool { get set }
    var contentSize: NSSize { get set }
    var contentViewController: NSViewController? { get set }
    var delegate: NSPopoverDelegate? { get set }

    func show(relativeTo positioningRect: NSRect, of positioningView: NSView, preferredEdge: NSRectEdge)
    func performClose(_ sender: Any?)
}

extension NSPopover: PopoverPresenting {}

protocol EventMonitorInstalling {
    func addGlobalMouseDownMonitor(handler: @escaping () -> Void) -> Any?
    func removeMonitor(_ monitor: Any)
}

struct AppKitEventMonitorInstaller: EventMonitorInstalling {
    func addGlobalMouseDownMonitor(handler: @escaping () -> Void) -> Any? {
        NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { _ in
            handler()
        }
    }

    func removeMonitor(_ monitor: Any) {
        NSEvent.removeMonitor(monitor)
    }
}

@MainActor
protocol PopoverInteractionMonitoring: AnyObject {
    func start(onInteraction: @escaping @MainActor () -> Void)
    func stop()
}

@MainActor
final class PopoverInteractionMonitor: PopoverInteractionMonitoring {
    private let notificationCenter: NotificationCenter
    private let eventMonitorInstaller: EventMonitorInstalling

    private var globalMouseMonitor: Any?
    private var resignActiveObserver: NSObjectProtocol?

    init(
        notificationCenter: NotificationCenter = NotificationCenter.default,
        eventMonitorInstaller: EventMonitorInstalling = AppKitEventMonitorInstaller()
    ) {
        self.notificationCenter = notificationCenter
        self.eventMonitorInstaller = eventMonitorInstaller
    }

    func start(onInteraction: @escaping @MainActor () -> Void) {
        stop()

        globalMouseMonitor = eventMonitorInstaller.addGlobalMouseDownMonitor {
            Task { @MainActor in
                onInteraction()
            }
        }

        resignActiveObserver = notificationCenter.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: nil
        ) { _ in
            Task { @MainActor in
                onInteraction()
            }
        }
    }

    func stop() {
        if let globalMouseMonitor {
            eventMonitorInstaller.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }

        if let resignActiveObserver {
            notificationCenter.removeObserver(resignActiveObserver)
            self.resignActiveObserver = nil
        }
    }
}

@MainActor
final class PopoverController: NSObject, NSPopoverDelegate {
    private struct LoweredPopover {
        weak var window: NSWindow?
        let originalLevel: NSWindow.Level
    }

    private let popover: PopoverPresenting
    private let settingsStore: SettingsStore
    private let eventService: EventService
    private let interactionMonitor: PopoverInteractionMonitoring
    private let eventDetailPresenter: EventDetailWindowPresenting
    private let toolWindowPresenter: CalendarToolWindowPresenting
    private let weatherDetailPresenter: WeatherDetailWindowPresenting
    private let pomodoroStatisticsPresenter: PomodoroStatisticsWindowPresenting
    private let timeRefreshCoordinator: TimeRefreshCoordinator
    private let pomodoroTimer: PomodoroTimerController
    private let pomodoroStatsStore: PomodoroStatsStore
    private let viewModel: CalendarPopoverViewModel
    private var hostingController: PopoverSizingHostingController?
    var isComposerPresented: Bool { viewModel.isComposerPresented }
    private var pendingDraftReplacement: (() -> Void)? {
        didSet { viewModel.isConfirmingDraftReplacement = pendingDraftReplacement != nil }
    }
    private var loweredPopover: LoweredPopover?
    private let upcomingEventMonitor: UpcomingEventMonitor?

    init(
        settingsStore: SettingsStore,
        eventService: EventService,
        popover: PopoverPresenting = NSPopover(),
        interactionMonitor: PopoverInteractionMonitoring = PopoverInteractionMonitor(),
        eventDetailPresenter: EventDetailWindowPresenting? = nil,
        toolWindowPresenter: CalendarToolWindowPresenting = CalendarToolWindowController(),
        weatherDetailPresenter: WeatherDetailWindowPresenting? = nil,
        pomodoroStatisticsPresenter: PomodoroStatisticsWindowPresenting? = nil,
        timeRefreshCoordinator: TimeRefreshCoordinator = TimeRefreshCoordinator(),
        pomodoroTimer: PomodoroTimerController = PomodoroTimerController(),
        pomodoroStatsStore: PomodoroStatsStore = PomodoroStatsStore(),
        viewModel: CalendarPopoverViewModel? = nil,
        upcomingEventMonitor: UpcomingEventMonitor? = nil
    ) {
        self.popover = popover
        self.settingsStore = settingsStore
        self.eventService = eventService
        self.interactionMonitor = interactionMonitor
        self.eventDetailPresenter = eventDetailPresenter ?? EventDetailWindowController(settingsStore: settingsStore)
        self.toolWindowPresenter = toolWindowPresenter
        self.weatherDetailPresenter = weatherDetailPresenter ?? WeatherDetailWindowController(settingsStore: settingsStore)
        self.pomodoroStatisticsPresenter = pomodoroStatisticsPresenter ?? PomodoroStatisticsWindowController(settingsStore: settingsStore)
        self.timeRefreshCoordinator = timeRefreshCoordinator
        self.pomodoroTimer = pomodoroTimer
        self.pomodoroStatsStore = pomodoroStatsStore
        self.upcomingEventMonitor = upcomingEventMonitor
        self.viewModel = viewModel ?? CalendarPopoverViewModel(
            now: { timeRefreshCoordinator.currentDate },
            calendarProvider: { settingsStore.displayCalendar }
        )
        super.init()

        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = NSSize(
            width: PopoverSurfaceMetrics.calendarWidth(compact: settingsStore.menuBarPreferences.compactPopover),
            height: 400
        )
        popover.delegate = self
        updateContentView()
    }

    var isShown: Bool {
        popover.isShown
    }

    var hasUnsavedChanges: Bool {
        eventDetailPresenter.hasUnsavedChanges
    }

    var canRelaunchForUpdate: Bool {
        !hasUnsavedChanges && pomodoroTimer.state.phase != .focus
    }

    func popoverContentWindow() -> NSWindow? {
        popover.contentViewController?.view.window
    }

    func toggle(relativeTo button: NSView) {
        if popover.isShown {
            closePopover()
        } else {
            showPopover(relativeTo: button)
        }
    }

    func quickCreate(_ kind: CalendarItemCreationKind, relativeTo button: NSView) {
        guard !isComposerPresented else { return }
        if !isShown {
            viewModel.resetToToday()
            viewModel.selectCurrentDate()
            showPopover(relativeTo: button)
        }
        viewModel.dismissPicker()
        viewModel.pendingCreation = kind
    }

    func showPomodoroForReview(relativeTo button: NSView) {
        guard settingsStore.pomodoroPreferences.isEnabled else { return }
        if isComposerPresented || viewModel.pendingCreation != nil {
            // Leave the editor key. The calendar can scroll behind it or when it reappears.
            viewModel.pendingPomodoroScroll = true
            return
        }
        NSApp.activate()
        if isShown {
            popoverContentWindow()?.makeKeyAndOrderFront(nil)
        } else {
            showPopover(relativeTo: button)
        }
        viewModel.revealPomodoro()
    }

    private func updateContentView() {
        // Each panel owns its scrolling content so the toolbar stays reachable at the height limit.
        let rootPopoverView =
            RootPopoverView(
                settingsStore: settingsStore,
                eventService: eventService,
                viewModel: viewModel,
                timeRefreshCoordinator: timeRefreshCoordinator,
                pomodoroTimer: pomodoroTimer,
                pomodoroStatsStore: pomodoroStatsStore,
                upcomingEventMonitor: upcomingEventMonitor,
                onPresentEventDetailWindow: { [weak self] event, onEdit, onDelete, onClose in
                    self?.showEventDetailWindow(for: event, onEdit: onEdit, onDelete: onDelete, onClose: onClose)
                },
                onPresentReminderDetailWindow: { [weak self] reminder, onToggle, onEdit, onDelete, onClose in
                    self?.showReminderDetailWindow(
                        for: reminder,
                        onToggle: onToggle,
                        onEdit: onEdit,
                        onDelete: onDelete,
                        onClose: onClose
                    )
                },
                onPresentItemComposer: { [weak self] kind, selectedDate, initialTimeRange, smartEntry, eventCalendars, reminderCalendars, onSaveEvent, onSaveReminder, onClose in
                    self?.showItemComposer(
                        kind: kind,
                        selectedDate: selectedDate,
                        initialTimeRange: initialTimeRange,
                        smartEntry: smartEntry,
                        eventCalendars: eventCalendars,
                        reminderCalendars: reminderCalendars,
                        onSaveEvent: onSaveEvent,
                        onSaveReminder: onSaveReminder,
                        onClose: onClose
                    )
                },
                onPresentItemEditor: { [weak self] mode, eventCalendars, reminderCalendars, onSaveEvent, onSaveReminder, onClose in
                    self?.showItemEditor(
                        mode: mode,
                        eventCalendars: eventCalendars,
                        reminderCalendars: reminderCalendars,
                        onSaveEvent: onSaveEvent,
                        onSaveReminder: onSaveReminder,
                        onClose: onClose
                    )
                },
                onCollapseComposer: { [weak self] in self?.collapseComposer() },
                onResumeDraft: { [weak self] in self?.resumeDraft() },
                onReplaceDraft: { [weak self] in self?.replaceDraft() },
                onPresentReminderList: { [weak self] view in
                    self?.showReminderList(view)
                },
                onDismissReminderList: { [weak self] in
                    self?.dismissReminderList()
                },
                onPresentVacationGuide: { [weak self] month, onLocate in
                    self?.showVacationGuide(forMonth: month, onLocateDate: onLocate)
                },
                onPresentWeatherDetailWindow: { [weak self] model, onSelectDate, onClose in
                    self?.showWeatherDetailWindow(model: model, onSelectDate: onSelectDate, onClose: onClose)
                },
                onPresentPomodoroStatisticsWindow: { [weak self] onClose in
                    self?.showPomodoroStatisticsWindow(onClose: onClose)
                },
                onDismissEventDetailWindow: { [weak self] in
                    guard self?.isComposerPresented == false else { return }
                    self?.closeEventDetailWindow()
                },
                onDismissWeatherDetailWindow: { [weak self] in
                    self?.closeWeatherDetailWindow()
                },
                onDismissPomodoroStatisticsWindow: { [weak self] in
                    self?.closePomodoroStatisticsWindow()
                },
                onQuit: { [weak self] in
                    self?.quitApp()
                }
        )
        let controller = PopoverSizingHostingController(
            rootView: AnyView(rootPopoverView)
        )
        if #available(macOS 13.0, *) {
            controller.sizingOptions = .preferredContentSize
        }
        hostingController = controller
        popover.contentViewController = controller
        popover.contentSize = controller.view.fittingSize
    }

    private func showPopover(relativeTo button: NSView) {
        eventService.checkAuthorizationStatus()
        timeRefreshCoordinator.refreshNow()
        viewModel.checkAndResetIfNeeded()
        viewModel.syncCurrentDaySelectionIfNeeded(calendar: settingsStore.displayCalendar)
        // Explicit reopen signal: the content view controller is reused across
        // presentations, so SwiftUI onAppear does not reliably re-fire and
        // reopen resets are driven by this generation bump instead.
        viewModel.markPopoverPresented()
        applyScreenHeightLimit(relativeTo: button)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        interactionMonitor.start { [weak self] in
            self?.closePopover()
        }
    }

    /// 显示前按状态栏按钮下方的屏幕可用空间收紧弹层高度：内容超出时弹层取
    /// 上限高度、内部 ScrollView 滚动；后续内容变化同样受上限约束，
    /// 不再把弹层顶出屏幕上缘。
    private func applyScreenHeightLimit(relativeTo button: NSView) {
        guard let hostingController, let window = button.window else { return }
        guard let screen = window.screen ?? NSScreen.main else { return }
        let buttonFrameInScreen = window.convertToScreen(
            button.convert(button.bounds, to: nil)
        )
        popover.contentSize = hostingController.sizeForPresentation(
            anchorButtonFrameInScreen: buttonFrameInScreen,
            visibleFrame: screen.visibleFrame
        )
    }

    func closePopover() {
        interactionMonitor.stop()
        popover.performClose(nil)
    }

    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        if isComposerPresented {
            collapseComposer(closingPopover: true)
        } else {
            closeEventDetailWindow()
        }
        closeToolWindow()
        closeWeatherDetailWindow()
        closePomodoroStatisticsWindow()
        return true
    }

    func popoverDidShow(_ notification: Notification) {
        // Popover windows on recent macOS are movable by background, so a
        // user drag can push the popover past the screen top and clip its
        // header (no bounce-back for anchored popover windows). Opt the
        // window out of user movement entirely; system repositioning on
        // each show is programmatic and unaffected by these flags.
        guard let popoverWindow = (notification.object as? NSPopover)?
            .contentViewController?.view.window else { return }
        popoverWindow.isMovableByWindowBackground = false
        popoverWindow.isMovable = false
        if isComposerPresented {
            // Quick creation can open the editor before the popover finishes showing.
            lowerPopoverForComposer(popoverWindow)
        } else {
            popoverWindow.makeKey()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        interactionMonitor.stop()
        // AppKit may close the popover directly without asking the delegate first.
        collapseComposer(closingPopover: true)
        pendingDraftReplacement = nil
        closeToolWindow()
        upcomingEventMonitor?.clearJoinFeedback()
        upcomingEventMonitor?.clearNotificationEvents()
        viewModel.pendingCreation = nil
        viewModel.popoverDidClose()
    }

    func showEventDetailWindow(
        for event: EKEvent,
        onEdit: @escaping (EKEvent) -> Void,
        onDelete: @escaping (EKEvent) -> Void,
        onClose: @escaping () -> Void
    ) {
        guard !isComposerPresented else { return }
        closeToolWindow()
        closeWeatherDetailWindow()
        closePomodoroStatisticsWindow()
        eventDetailPresenter.show(
            event: event,
            anchoredTo: popover.contentViewController?.view.window,
            onEdit: onEdit,
            onDelete: onDelete,
            onJoinMeeting: { [weak self] in
                guard let self else { return }
                self.upcomingEventMonitor?.onEventJoined?(EventAlertID(event: event, calendar: self.settingsStore.displayCalendar))
                self.closePopover()
            },
            onClose: onClose
        )
    }

    func showReminderDetailWindow(
        for reminder: EKReminder,
        onToggle: @escaping (EKReminder) -> Void,
        onEdit: @escaping (EKReminder) -> Void,
        onDelete: @escaping (EKReminder) -> Void,
        onClose: @escaping () -> Void
    ) {
        guard !isComposerPresented else { return }
        let anchor = prepareItemWindow()
        eventDetailPresenter.show(
            reminder: reminder,
            anchoredTo: anchor,
            onToggle: onToggle,
            onEdit: onEdit,
            onDelete: onDelete,
            onClose: onClose
        )
    }

    func showItemComposer(
        kind: CalendarItemCreationKind,
        selectedDate: Date,
        initialTimeRange: CalendarItemCreationTimeRange?,
        smartEntry: SmartEntryContext? = nil,
        eventCalendars: [EKCalendar],
        reminderCalendars: [EKCalendar],
        onSaveEvent: @escaping (CalendarEventCreationRequest) throws -> Void,
        onSaveReminder: @escaping (ReminderCreationRequest) throws -> Void,
        onClose: @escaping () -> Void
    ) {
        showItemEditor(
            mode: .create(kind: kind, selectedDate: selectedDate, initialTimeRange: initialTimeRange),
            smartEntry: smartEntry, eventCalendars: eventCalendars, reminderCalendars: reminderCalendars,
            onSaveEvent: onSaveEvent, onSaveReminder: onSaveReminder, onClose: onClose
        )
    }

    func showItemEditor(
        mode: CalendarItemComposerMode,
        smartEntry: SmartEntryContext? = nil,
        eventCalendars: [EKCalendar],
        reminderCalendars: [EKCalendar],
        onSaveEvent: @escaping (CalendarEventCreationRequest) throws -> Void,
        onSaveReminder: @escaping (ReminderCreationRequest) throws -> Void,
        onClose: @escaping () -> Void
    ) {
        guard !isComposerPresented else { return }
        if viewModel.suspendedDraft != nil {
            closeEventDetailWindow()
            viewModel.page = .calendar
            viewModel.dismissPicker()
            pendingDraftReplacement = { [weak self] in
                self?.showItemEditor(
                    mode: mode, smartEntry: smartEntry,
                    eventCalendars: eventCalendars, reminderCalendars: reminderCalendars,
                    onSaveEvent: onSaveEvent, onSaveReminder: onSaveReminder, onClose: onClose
                )
            }
            return
        }
        let anchor = prepareItemWindow()
        suspendTransientPopoverBehaviorForComposer()
        eventDetailPresenter.showComposer(
            mode: mode,
            smartEntry: smartEntry,
            eventCalendars: eventCalendars,
            reminderCalendars: reminderCalendars,
            anchoredTo: anchor,
            onSaveEvent: onSaveEvent,
            onSaveReminder: onSaveReminder,
            onCollapse: { [weak self] in self?.collapseComposer() },
            onClose: { [weak self] in
                onClose()
                self?.restoreTransientPopoverBehaviorIfNeeded()
            }
        )
    }

    func collapseComposer(closingPopover: Bool = false) {
        guard isComposerPresented else { return }
        let draft = eventDetailPresenter.suspendComposer()
        restoreTransientPopoverBehaviorIfNeeded(returnFocus: !closingPopover)
        if let draft {
            viewModel.suspendedDraft = draft
            viewModel.clearSelectedEvent()
        } else {
            eventDetailPresenter.close()
        }
    }

    func resumeDraft() {
        guard viewModel.suspendedDraft != nil else { return }
        pendingDraftReplacement = nil
        viewModel.suspendedDraft = nil
        let anchor = prepareItemWindow()
        suspendTransientPopoverBehaviorForComposer()
        eventDetailPresenter.resumeComposer(anchoredTo: anchor)
    }

    func replaceDraft() {
        guard let present = pendingDraftReplacement, viewModel.suspendedDraft != nil else { return }
        pendingDraftReplacement = nil
        viewModel.suspendedDraft = nil
        eventDetailPresenter.discardSuspendedComposer()
        present()
    }

    func closeEventDetailWindow() {
        eventDetailPresenter.close()
    }

    private func closeToolWindow() {
        toolWindowPresenter.close()
    }

    func showReminderList(_ view: ReminderListWindowView) {
        guard !isComposerPresented else { return }
        if let window = toolWindowPresenter.reminderListWindow {
            window.makeKeyAndOrderFront(nil)
            return
        }
        prepareToolWindow()
        toolWindowPresenter.showReminderList(view, anchoredTo: popoverContentWindow()) { [weak self] in
            self?.toolWindowDidClose()
        }
    }

    private func prepareToolWindow() {
        closeEventDetailWindow()
        closeWeatherDetailWindow()
        closePomodoroStatisticsWindow()
        // Close first: the previous tool's close handler restores transient behavior.
        closeToolWindow()
        // The side panel takes keyboard focus. The outside-click monitor still dismisses both.
        popover.behavior = .applicationDefined
    }

    private func toolWindowDidClose() {
        guard !isComposerPresented else { return }
        popover.behavior = .transient
    }

    private func dismissReminderList() {
        guard !isComposerPresented, toolWindowPresenter.reminderListWindow != nil else { return }
        closeEventDetailWindow()
        closeToolWindow()
        popoverContentWindow()?.makeKey()
    }

    private func prepareItemWindow() -> NSWindow? {
        closeWeatherDetailWindow()
        closePomodoroStatisticsWindow()
        if let list = toolWindowPresenter.reminderListWindow { return list }
        closeToolWindow()
        return popoverContentWindow()
    }

    func closeWeatherDetailWindow() {
        weatherDetailPresenter.close()
    }

    func closePomodoroStatisticsWindow() {
        pomodoroStatisticsPresenter.close()
    }

    private func showVacationGuide(forMonth month: Date, onLocateDate: @escaping (Date) -> Void) {
        guard !isComposerPresented else { return }
        prepareToolWindow()
        let calendar = settingsStore.displayCalendar
        let today = timeRefreshCoordinator.currentDate
        let fromToday = calendar.isDate(month, equalTo: today, toGranularity: .month)
            && calendar.isDate(viewModel.selectedDate ?? today, inSameDayAs: today)
        toolWindowPresenter.showVacationGuide(
            referenceMonth: month,
            today: today,
            planningFrom: fromToday ? today : nil,
            settingsStore: settingsStore,
            eventService: eventService,
            anchoredTo: popoverContentWindow(),
            onLocateDate: onLocateDate,
            onClose: { [weak self] in self?.toolWindowDidClose() }
        )
    }

    private func showWeatherDetailWindow(
        model: WeatherCalendarModel,
        onSelectDate: @escaping (Date) -> Void,
        onClose: @escaping () -> Void
    ) {
        guard !isComposerPresented else { onClose(); return }
        prepareToolWindow()
        weatherDetailPresenter.show(
            model: model,
            anchoredTo: popoverContentWindow(),
            onSelectDate: onSelectDate,
            onClose: { [weak self] in
                self?.toolWindowDidClose()
                onClose()
            }
        )
    }

    private func showPomodoroStatisticsWindow(onClose: @escaping () -> Void) {
        guard !isComposerPresented else { return }
        closeEventDetailWindow()
        closeToolWindow()
        closeWeatherDetailWindow()
        pomodoroStatisticsPresenter.show(
            statsStore: pomodoroStatsStore,
            anchoredTo: popover.contentViewController?.view.window,
            onClose: onClose
        )
    }

    private func quitApp() {
        // Let applicationShouldTerminate check the live draft before closing its panel.
        NSApp.terminate(nil)
    }

    private func suspendTransientPopoverBehaviorForComposer() {
        viewModel.isComposerPresented = true
        popover.behavior = .applicationDefined
        if let window = popoverContentWindow() {
            lowerPopoverForComposer(window)
        }
    }

    private func lowerPopoverForComposer(_ window: NSWindow) {
        // A menu bar popover can sit above the floating editor and cover its date and time pickers.
        guard window.level.rawValue > NSWindow.Level.normal.rawValue else { return }
        if loweredPopover?.window !== window {
            restorePopoverLevel()
            loweredPopover = LoweredPopover(window: window, originalLevel: window.level)
        }
        window.level = .normal
    }

    private func restorePopoverLevel() {
        guard let loweredPopover else { return }
        self.loweredPopover = nil
        loweredPopover.window?.level = loweredPopover.originalLevel
    }

    private func restoreTransientPopoverBehaviorIfNeeded(returnFocus: Bool = true) {
        guard isComposerPresented else { return }
        viewModel.isComposerPresented = false
        restorePopoverLevel()
        let list = toolWindowPresenter.reminderListWindow
        if list == nil { popover.behavior = .transient }
        if returnFocus { (list ?? popoverContentWindow())?.makeKey() }
    }
}
