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
    private let popover: PopoverPresenting
    private let settingsStore: SettingsStore
    private let eventService: EventService
    private let interactionMonitor: PopoverInteractionMonitoring
    private let eventDetailPresenter: EventDetailWindowPresenting
    private let vacationGuidePresenter: VacationGuideWindowPresenting
    private let weatherDetailPresenter: WeatherDetailWindowPresenting
    private let pomodoroStatisticsPresenter: PomodoroStatisticsWindowPresenting
    private let timeRefreshCoordinator: TimeRefreshCoordinator
    private let pomodoroTimer: PomodoroTimerController
    private let pomodoroStatsStore: PomodoroStatsStore
    private let viewModel: CalendarPopoverViewModel
    private var hostingController: PopoverSizingHostingController?
    private(set) var isComposerPresented = false
    private let upcomingEventMonitor: UpcomingEventMonitor?

    init(
        settingsStore: SettingsStore,
        eventService: EventService,
        popover: PopoverPresenting = NSPopover(),
        interactionMonitor: PopoverInteractionMonitoring = PopoverInteractionMonitor(),
        eventDetailPresenter: EventDetailWindowPresenting? = nil,
        vacationGuidePresenter: VacationGuideWindowPresenting = VacationGuideWindowController(),
        weatherDetailPresenter: WeatherDetailWindowPresenting? = nil,
        pomodoroStatisticsPresenter: PomodoroStatisticsWindowPresenting = PomodoroStatisticsWindowController(),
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
        self.vacationGuidePresenter = vacationGuidePresenter
        self.weatherDetailPresenter = weatherDetailPresenter ?? WeatherDetailWindowController(settingsStore: settingsStore)
        self.pomodoroStatisticsPresenter = pomodoroStatisticsPresenter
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
                onPresentItemComposer: { [weak self] kind, selectedDate, initialTimeRange, eventCalendars, reminderCalendars, onSaveEvent, onSaveReminder, onClose in
                    self?.showItemComposer(
                        kind: kind,
                        selectedDate: selectedDate,
                        initialTimeRange: initialTimeRange,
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
                onPresentVacationGuide: { [weak self] month, onLocate in
                    self?.showVacationGuide(forMonth: month, onLocateDate: onLocate)
                },
                onPresentWeatherDetailWindow: { [weak self] overview, onClose in
                    self?.showWeatherDetailWindow(overview: overview, onClose: onClose)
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
        guard let window = button.window else { return }
        guard let screen = window.screen ?? NSScreen.main else { return }
        let buttonFrameInScreen = window.convertToScreen(
            button.convert(button.bounds, to: nil)
        )
        popover.contentSize = PopoverSizing.clampedContentSize(
            fittingSize: popover.contentSize,
            anchorButtonFrameInScreen: buttonFrameInScreen,
            visibleFrame: screen.visibleFrame
        )
        // 上限取可用高度而非当前 clamp 结果，展开分节后弹层仍可在可用空间内增长。
        hostingController?.maximumContentHeight = PopoverSizing.availableHeight(
            anchorButtonFrameInScreen: buttonFrameInScreen,
            visibleFrame: screen.visibleFrame
        )
    }

    func closePopover() {
        guard !isComposerPresented else { return }
        interactionMonitor.stop()
        closeVacationGuideWindow()
        closeWeatherDetailWindow()
        closePomodoroStatisticsWindow()
        popover.performClose(nil)
    }

    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        guard !isComposerPresented else { return false }
        closeEventDetailWindow()
        closeVacationGuideWindow()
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
        popoverWindow.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        interactionMonitor.stop()
        upcomingEventMonitor?.clearJoinFeedback()
        viewModel.pendingCreation = nil
        restoreTransientPopoverBehaviorIfNeeded()
        viewModel.popoverDidClose()
    }

    func showEventDetailWindow(
        for event: EKEvent,
        onEdit: @escaping (EKEvent) -> Void,
        onDelete: @escaping (EKEvent) -> Void,
        onClose: @escaping () -> Void
    ) {
        guard !isComposerPresented else { return }
        closeVacationGuideWindow()
        closeWeatherDetailWindow()
        closePomodoroStatisticsWindow()
        eventDetailPresenter.show(
            event: event,
            anchoredTo: popover.contentViewController?.view.window,
            onEdit: onEdit,
            onDelete: onDelete,
            onJoinMeeting: { [weak self] in
                self?.closePopover()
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
        closeVacationGuideWindow()
        closeWeatherDetailWindow()
        closePomodoroStatisticsWindow()
        eventDetailPresenter.show(
            reminder: reminder,
            anchoredTo: popover.contentViewController?.view.window,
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
        eventCalendars: [EKCalendar],
        reminderCalendars: [EKCalendar],
        onSaveEvent: @escaping (CalendarEventCreationRequest) throws -> Void,
        onSaveReminder: @escaping (ReminderCreationRequest) throws -> Void,
        onClose: @escaping () -> Void
    ) {
        guard !isComposerPresented else { return }
        closeVacationGuideWindow()
        closeWeatherDetailWindow()
        closePomodoroStatisticsWindow()
        suspendTransientPopoverBehaviorForComposer()
        eventDetailPresenter.showComposer(
            kind: kind,
            selectedDate: selectedDate,
            initialTimeRange: initialTimeRange,
            eventCalendars: eventCalendars,
            reminderCalendars: reminderCalendars,
            anchoredTo: popover.contentViewController?.view.window,
            onSaveEvent: onSaveEvent,
            onSaveReminder: onSaveReminder,
            onClose: { [weak self] in
                onClose()
                self?.restoreTransientPopoverBehaviorIfNeeded()
            }
        )
    }

    func showItemEditor(
        mode: CalendarItemComposerMode,
        eventCalendars: [EKCalendar],
        reminderCalendars: [EKCalendar],
        onSaveEvent: @escaping (CalendarEventCreationRequest) throws -> Void,
        onSaveReminder: @escaping (ReminderCreationRequest) throws -> Void,
        onClose: @escaping () -> Void
    ) {
        guard !isComposerPresented else { return }
        closeVacationGuideWindow()
        closeWeatherDetailWindow()
        closePomodoroStatisticsWindow()
        suspendTransientPopoverBehaviorForComposer()
        eventDetailPresenter.showEditor(
            mode: mode,
            eventCalendars: eventCalendars,
            reminderCalendars: reminderCalendars,
            anchoredTo: popover.contentViewController?.view.window,
            onSaveEvent: onSaveEvent,
            onSaveReminder: onSaveReminder,
            onClose: { [weak self] in
                onClose()
                self?.restoreTransientPopoverBehaviorIfNeeded()
            }
        )
    }

    func closeEventDetailWindow() {
        eventDetailPresenter.close()
    }

    func closeVacationGuideWindow() {
        vacationGuidePresenter.close()
    }

    func closeWeatherDetailWindow() {
        weatherDetailPresenter.close()
    }

    func closePomodoroStatisticsWindow() {
        pomodoroStatisticsPresenter.close()
    }

    private func showVacationGuide(forMonth month: Date, onLocateDate: @escaping (Date) -> Void) {
        guard !isComposerPresented else { return }
        closeEventDetailWindow()
        closeWeatherDetailWindow()
        closePomodoroStatisticsWindow()
        vacationGuidePresenter.show(
            referenceMonth: month,
            settingsStore: settingsStore,
            eventService: eventService,
            anchoredTo: popover.contentViewController?.view.window,
            onLocateDate: onLocateDate
        )
    }

    private func showWeatherDetailWindow(overview: WeatherForecastOverview, onClose: @escaping () -> Void) {
        guard !isComposerPresented else { return }
        closeEventDetailWindow()
        closeVacationGuideWindow()
        closePomodoroStatisticsWindow()
        weatherDetailPresenter.show(
            overview: overview,
            anchoredTo: popover.contentViewController?.view.window,
            onClose: onClose
        )
    }

    private func showPomodoroStatisticsWindow(onClose: @escaping () -> Void) {
        guard !isComposerPresented else { return }
        closeEventDetailWindow()
        closeVacationGuideWindow()
        closeWeatherDetailWindow()
        pomodoroStatisticsPresenter.show(
            statsStore: pomodoroStatsStore,
            anchoredTo: popover.contentViewController?.view.window,
            onClose: onClose
        )
    }

    private func quitApp() {
        closePopover()
        closeEventDetailWindow()
        closeWeatherDetailWindow()
        closePomodoroStatisticsWindow()
        NSApp.terminate(nil)
    }

    private func suspendTransientPopoverBehaviorForComposer() {
        isComposerPresented = true
        popover.behavior = .applicationDefined
    }

    private func restoreTransientPopoverBehaviorIfNeeded() {
        guard isComposerPresented else { return }
        isComposerPresented = false
        popover.behavior = .transient
    }
}
