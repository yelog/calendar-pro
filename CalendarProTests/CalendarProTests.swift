import AppKit
import EventKit
import XCTest
@testable import CalendarPro

final class CalendarProTests: XCTestCase {
    func testAppModuleLoads() {
        let renderer = ClockRenderService()
        let text = renderer.render(
            now: Date(timeIntervalSince1970: 0),
            preferences: .default,
            locale: Locale(identifier: "en_US_POSIX"),
            calendar: Calendar(identifier: .gregorian),
            timeZone: TimeZone(secondsFromGMT: 0)!
        )

        XCTAssertFalse(text.isEmpty)
    }
}

@MainActor
final class PopoverControllerTests: XCTestCase {
    func testShowEventDetailWindowDelegatesToPresenter() {
        let presenter = FakeEventDetailWindowPresenter()
        let controller = makeController(
            name: #function,
            popover: FakePopover(),
            interactionMonitor: FakePopoverInteractionMonitor(),
            eventDetailPresenter: presenter
        )
        let event = makeEvent()
        var didInvokeClose = false

        controller.showEventDetailWindow(
            for: event,
            onEdit: { _ in },
            onDelete: { _ in },
            onClose: {
                didInvokeClose = true
            }
        )

        XCTAssertEqual(presenter.showCallCount, 1)
        XCTAssertTrue(presenter.lastEvent === event)
        XCTAssertNil(presenter.lastAnchorWindow)

        presenter.lastOnClose?()
        XCTAssertTrue(didInvokeClose)
    }

    func testToggleShowsPopoverAndStartsInteractionMonitor() {
        let popover = FakePopover()
        let interactionMonitor = FakePopoverInteractionMonitor()
        let eventDetailPresenter = FakeEventDetailWindowPresenter()
        let controller = makeController(
            name: #function,
            popover: popover,
            interactionMonitor: interactionMonitor,
            eventDetailPresenter: eventDetailPresenter
        )

        controller.toggle(relativeTo: NSButton())

        XCTAssertTrue(popover.isShown)
        XCTAssertEqual(popover.showCallCount, 1)
        XCTAssertEqual(interactionMonitor.startCallCount, 1)
        XCTAssertNotNil(popover.contentViewController)
    }

    func testInteractionMonitorClosesShownPopover() {
        let popover = FakePopover()
        let interactionMonitor = FakePopoverInteractionMonitor()
        let eventDetailPresenter = FakeEventDetailWindowPresenter()
        let controller = makeController(
            name: #function,
            popover: popover,
            interactionMonitor: interactionMonitor,
            eventDetailPresenter: eventDetailPresenter
        )

        controller.toggle(relativeTo: NSButton())
        interactionMonitor.triggerInteraction()

        XCTAssertFalse(popover.isShown)
        XCTAssertEqual(popover.closeCallCount, 1)
        XCTAssertNil(interactionMonitor.handler)
    }

    func testPomodoroReviewOpensOrReusesTheCalendarAndRequestsOneScroll() {
        let popover = FakePopover()
        let viewModel = CalendarPopoverViewModel()
        let controller = makeController(
            name: #function, popover: popover, interactionMonitor: FakePopoverInteractionMonitor(),
            viewModel: viewModel, pomodoroEnabled: true
        )
        controller.showPomodoroForReview(relativeTo: NSButton())
        XCTAssertTrue(popover.isShown)
        XCTAssertTrue(viewModel.pendingPomodoroScroll)

        viewModel.pendingPomodoroScroll = false
        viewModel.page = .search
        viewModel.enterMonthSelection()
        controller.showPomodoroForReview(relativeTo: NSButton())
        XCTAssertEqual(popover.showCallCount, 1)
        XCTAssertTrue(popover.isShown)
        XCTAssertEqual(viewModel.page, .calendar)
        XCTAssertEqual(viewModel.selectionMode, .calendar)
        XCTAssertTrue(viewModel.pendingPomodoroScroll)

        controller.closePopover()
        XCTAssertFalse(viewModel.pendingPomodoroScroll)
    }

    func testPomodoroReviewLeavesPendingCreationAndEditorIntact() {
        let popover = FakePopover()
        let presenter = FakeEventDetailWindowPresenter()
        let viewModel = CalendarPopoverViewModel()
        let controller = makeController(
            name: #function, popover: popover, interactionMonitor: FakePopoverInteractionMonitor(),
            eventDetailPresenter: presenter, viewModel: viewModel, pomodoroEnabled: true
        )
        viewModel.pendingCreation = .event
        controller.showPomodoroForReview(relativeTo: NSButton())
        XCTAssertFalse(popover.isShown)
        XCTAssertNotNil(viewModel.pendingCreation)
        XCTAssertTrue(viewModel.pendingPomodoroScroll)

        viewModel.pendingPomodoroScroll = false
        viewModel.pendingCreation = nil
        controller.toggle(relativeTo: NSButton())
        controller.showItemEditor(
            mode: .editEvent(makeEvent()), eventCalendars: [], reminderCalendars: [],
            onSaveEvent: { _ in }, onSaveReminder: { _ in }, onClose: {}
        )
        controller.showPomodoroForReview(relativeTo: NSButton())
        XCTAssertTrue(controller.isComposerPresented)
        XCTAssertEqual(presenter.closeCallCount, 0)
        XCTAssertTrue(viewModel.pendingPomodoroScroll)
        presenter.lastOnClose?()
        controller.closePopover()
    }

    func testUpdateRelaunchWaitsForChangesAndFocusButAllowsAnUntouchedEditor() {
        let presenter = FakeEventDetailWindowPresenter()
        let timer = PomodoroTimerController(startsTimer: false)
        let controller = makeController(
            name: #function, popover: FakePopover(), interactionMonitor: FakePopoverInteractionMonitor(),
            eventDetailPresenter: presenter, pomodoroEnabled: true, pomodoroTimer: timer
        )
        controller.showItemEditor(
            mode: .editEvent(makeEvent()), eventCalendars: [], reminderCalendars: [],
            onSaveEvent: { _ in }, onSaveReminder: { _ in }, onClose: {}
        )
        XCTAssertTrue(controller.canRelaunchForUpdate)
        presenter.hasUnsavedChanges = true
        XCTAssertFalse(controller.canRelaunchForUpdate)
        XCTAssertEqual(presenter.closeCallCount, 0)
        presenter.hasUnsavedChanges = false
        XCTAssertTrue(controller.canRelaunchForUpdate)

        timer.startFocus()
        XCTAssertFalse(controller.canRelaunchForUpdate)
        XCTAssertFalse(controller.hasUnsavedChanges)
        timer.pause()
        XCTAssertFalse(controller.canRelaunchForUpdate)
        timer.skip()
        XCTAssertTrue(controller.canRelaunchForUpdate)
        timer.end()
    }

    func testCloseEventDetailWindowIsSafeWhenNothingIsShown() {
        let presenter = FakeEventDetailWindowPresenter()
        let controller = makeController(
            name: #function,
            popover: FakePopover(),
            interactionMonitor: FakePopoverInteractionMonitor(),
            eventDetailPresenter: presenter
        )

        controller.closeEventDetailWindow()

        XCTAssertEqual(presenter.closeCallCount, 1)
    }

    func testClosingPopoverAlsoClosesEventDetailWindow() {
        let popover = FakePopover()
        let interactionMonitor = FakePopoverInteractionMonitor()
        let presenter = FakeEventDetailWindowPresenter()
        let controller = makeController(
            name: #function,
            popover: popover,
            interactionMonitor: interactionMonitor,
            eventDetailPresenter: presenter
        )

        controller.toggle(relativeTo: NSButton())
        interactionMonitor.triggerInteraction()

        XCTAssertEqual(presenter.closeCallCount, 1)
    }

    func testReminderListAnchorsChildWindowsAndClosesWithPopoverAfterEditing() throws {
        let popover = FakePopover()
        let monitor = FakePopoverInteractionMonitor()
        let details = FakeEventDetailWindowPresenter()
        let tools = CalendarToolWindowController()
        let viewModel = CalendarPopoverViewModel()
        let controller = makeController(
            name: #function, popover: popover, interactionMonitor: monitor,
            eventDetailPresenter: details, toolWindowPresenter: tools, viewModel: viewModel
        )
        let calendarWindow = try makePopoverWindow(for: popover)
        defer { calendarWindow.close() }
        controller.toggle(relativeTo: NSButton())
        let list = ReminderListWindowView(
            settingsStore: SettingsStore(userDefaults: try XCTUnwrap(UserDefaults(suiteName: #function))),
            eventService: EventService(), viewModel: viewModel, pomodoroTimer: PomodoroTimerController(startsTimer: false),
            onToggleReminder: { _ in }, onOpenReminder: { _ in }, onCreateReminder: { _ in }, onClose: {},
            onStartReminderFocus: { _ in }
        )
        controller.showReminderList(list)
        defer { tools.close() }
        let window = try XCTUnwrap(tools.reminderListWindow)
        let content = try XCTUnwrap(window.contentViewController)
        controller.showReminderList(list)
        XCTAssertTrue(tools.reminderListWindow?.contentViewController === content)
        XCTAssertTrue(viewModel.isReminderListPresented)
        XCTAssertEqual(popover.behavior, .applicationDefined)

        let reminder = EKReminder(eventStore: EKEventStore())
        controller.showReminderDetailWindow(
            for: reminder, onToggle: { _ in }, onEdit: { _ in }, onDelete: { _ in }, onClose: {}
        )
        XCTAssertTrue(details.lastAnchorWindow === window)
        XCTAssertEqual(calendarWindow.level, .statusBar)
        controller.showItemEditor(
            mode: .editReminder(reminder), eventCalendars: [], reminderCalendars: [],
            onSaveEvent: { _ in }, onSaveReminder: { _ in }, onClose: {}
        )
        XCTAssertTrue(details.lastAnchorWindow === window)
        XCTAssertEqual(calendarWindow.level, .normal)
        XCTAssertEqual(window.level, .floating)
        monitor.triggerInteraction()
        XCTAssertTrue(controller.isShown)
        XCTAssertTrue(controller.isComposerPresented)
        details.lastOnClose?()
        XCTAssertEqual(calendarWindow.level, .statusBar)
        XCTAssertEqual(popover.behavior, .applicationDefined)
        XCTAssertTrue(tools.reminderListWindow === window)
        controller.showItemComposer(
            kind: .reminder, selectedDate: Date(), initialTimeRange: nil,
            eventCalendars: [], reminderCalendars: [], onSaveEvent: { _ in }, onSaveReminder: { _ in }, onClose: {}
        )
        XCTAssertTrue(details.lastAnchorWindow === window)
        XCTAssertEqual(calendarWindow.level, .normal)
        details.lastOnClose?()
        XCTAssertEqual(calendarWindow.level, .statusBar)
        monitor.triggerInteraction()
        XCTAssertFalse(controller.isShown)
        XCTAssertNil(tools.reminderListWindow)
        XCTAssertNil(window.contentViewController)
        XCTAssertFalse(viewModel.isReminderListPresented)
        XCTAssertEqual(popover.behavior, .transient)
    }

    func testShowingComposerSuspendsTransientPopoverUntilComposerCloses() throws {
        let popover = FakePopover()
        let presenter = FakeEventDetailWindowPresenter()
        let controller = makeController(
            name: #function,
            popover: popover,
            interactionMonitor: FakePopoverInteractionMonitor(),
            eventDetailPresenter: presenter
        )
        let window = try makePopoverWindow(for: popover)
        defer { window.close() }

        controller.showItemComposer(
            kind: .event,
            selectedDate: Date(),
            initialTimeRange: nil,
            eventCalendars: [],
            reminderCalendars: [],
            onSaveEvent: { _ in },
            onSaveReminder: { _ in },
            onClose: {}
        )

        XCTAssertEqual(popover.behavior, .applicationDefined)
        XCTAssertEqual(window.level, .normal)

        presenter.lastOnClose?()

        XCTAssertEqual(popover.behavior, .transient)
        XCTAssertEqual(window.level, .statusBar)
    }

    func testLatePopoverPresentationLowersWindowAndRestoresOriginalLevelOnDismissal() throws {
        let popover = NSPopover()
        let presenter = FakeEventDetailWindowPresenter()
        let controller = makeController(
            name: #function, popover: popover, interactionMonitor: FakePopoverInteractionMonitor(),
            eventDetailPresenter: presenter
        )
        controller.showItemComposer(
            kind: .reminder, selectedDate: Date(), initialTimeRange: nil,
            eventCalendars: [], reminderCalendars: [], onSaveEvent: { _ in }, onSaveReminder: { _ in }, onClose: {}
        )
        XCTAssertNil(presenter.lastAnchorWindow)

        let window = try makePopoverWindow(for: popover, level: .floating)
        defer { window.close() }
        let didShow = Notification(name: NSPopover.didShowNotification, object: popover)
        controller.popoverDidShow(didShow)
        XCTAssertEqual(window.level, .normal)
        controller.popoverDidShow(didShow)

        // By the time didClose arrives the content can already be detached.
        window.contentViewController = nil
        controller.popoverDidClose(Notification(name: NSPopover.didCloseNotification, object: popover))
        XCTAssertEqual(window.level, .floating)
        XCTAssertFalse(controller.isComposerPresented)
        presenter.lastOnClose?()
        XCTAssertEqual(window.level, .floating)
    }

    func testComposerKeepsDraftWhenOtherCommandsOrOutsideClicksArrive() {
        let popover = FakePopover()
        let presenter = FakeEventDetailWindowPresenter()
        let monitor = FakePopoverInteractionMonitor()
        let controller = makeController(
            name: #function, popover: popover, interactionMonitor: monitor, eventDetailPresenter: presenter
        )
        controller.toggle(relativeTo: NSButton())
        for kind in [CalendarItemCreationKind.event, .reminder] {
            controller.showItemComposer(
                kind: kind, selectedDate: Date(), initialTimeRange: nil, eventCalendars: [], reminderCalendars: [],
                onSaveEvent: { _ in }, onSaveReminder: { _ in }, onClose: {}
            )
        }
        monitor.triggerInteraction()
        controller.showEventDetailWindow(for: makeEvent(), onEdit: { _ in }, onDelete: { _ in }, onClose: {})
        XCTAssertTrue(controller.isShown)
        XCTAssertTrue(controller.isComposerPresented)
        XCTAssertEqual(presenter.showCallCount, 1)
        XCTAssertEqual(presenter.closeCallCount, 0)
        presenter.lastOnClose?()
        monitor.triggerInteraction()
        XCTAssertFalse(controller.isShown)
    }

    func testShowingComposerPassesTimelineTimeRangeToPresenter() {
        let popover = FakePopover()
        let presenter = FakeEventDetailWindowPresenter()
        let controller = makeController(
            name: #function,
            popover: popover,
            interactionMonitor: FakePopoverInteractionMonitor(),
            eventDetailPresenter: presenter
        )
        let startDate = Date(timeIntervalSince1970: 1_800)
        let endDate = Date(timeIntervalSince1970: 3_600)
        let timeRange = CalendarItemCreationTimeRange(
            startDate: startDate,
            endDate: endDate
        )

        controller.showItemComposer(
            kind: .event,
            selectedDate: startDate,
            initialTimeRange: timeRange,
            eventCalendars: [],
            reminderCalendars: [],
            onSaveEvent: { _ in },
            onSaveReminder: { _ in },
            onClose: {}
        )

        XCTAssertEqual(presenter.lastComposerTimeRange, timeRange)
    }

    func testShowingEditorSuspendsTransientPopoverUntilEditorCloses() throws {
        let popover = FakePopover()
        let presenter = FakeEventDetailWindowPresenter()
        let controller = makeController(
            name: #function,
            popover: popover,
            interactionMonitor: FakePopoverInteractionMonitor(),
            eventDetailPresenter: presenter
        )
        let window = try makePopoverWindow(for: popover, level: .popUpMenu)
        defer { window.close() }

        controller.showItemEditor(
            mode: .editEvent(makeEvent()),
            eventCalendars: [],
            reminderCalendars: [],
            onSaveEvent: { _ in },
            onSaveReminder: { _ in },
            onClose: {}
        )

        XCTAssertEqual(popover.behavior, .applicationDefined)
        XCTAssertEqual(window.level, .normal)

        presenter.lastOnClose?()

        XCTAssertEqual(popover.behavior, .transient)
        XCTAssertEqual(window.level, .popUpMenu)
    }

    func testReopenAfterThirtySecondsResetsToToday() {
        let popover = FakePopover()
        let interactionMonitor = FakePopoverInteractionMonitor()
        let viewModel = CalendarPopoverViewModel(
            displayedMonth: Calendar.current.date(byAdding: .month, value: -2, to: Date()) ?? Date()
        )
        let selectedDate = Calendar.current.date(byAdding: .day, value: -10, to: Date()) ?? Date()
        viewModel.selectDate(selectedDate)
        let controller = makeController(
            name: #function,
            popover: popover,
            interactionMonitor: interactionMonitor,
            viewModel: viewModel
        )

        controller.toggle(relativeTo: NSButton())
        interactionMonitor.triggerInteraction()
        viewModel.lastClosedTime = Date().addingTimeInterval(-31)

        controller.toggle(relativeTo: NSButton())

        XCTAssertTrue(popover.isShown)
        XCTAssertTrue(Calendar.current.isDate(viewModel.displayedMonth, equalTo: Date(), toGranularity: .month))
        XCTAssertNotNil(viewModel.selectedDate)
        XCTAssertTrue(Calendar.current.isDate(viewModel.selectedDate!, inSameDayAs: Date()))
        XCTAssertNil(viewModel.lastClosedTime)
    }

    func testShowingPopoverAfterDayChangeSyncsCurrentDaySelection() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let currentTime = PopoverMutableBox(calendar.date(from: DateComponents(year: 2030, month: 6, day: 15, hour: 8, minute: 10))!)
        let timeRefreshCoordinator = TimeRefreshCoordinator(
            now: { currentTime.value },
            calendarProvider: { calendar },
            notificationCenter: NotificationCenter(),
            workspaceNotificationCenter: NotificationCenter()
        )
        let viewModel = CalendarPopoverViewModel(
            displayedMonth: currentTime.value,
            now: { timeRefreshCoordinator.currentDate }
        )
        viewModel.selectCurrentDate()
        currentTime.value = calendar.date(from: DateComponents(year: 2030, month: 6, day: 16, hour: 8, minute: 10))!
        let popover = FakePopover()
        let controller = makeController(
            name: #function,
            popover: popover,
            interactionMonitor: FakePopoverInteractionMonitor(),
            timeRefreshCoordinator: timeRefreshCoordinator,
            viewModel: viewModel
        )

        controller.toggle(relativeTo: NSButton())

        XCTAssertTrue(popover.isShown)
        XCTAssertNotNil(viewModel.selectedDate)
        XCTAssertTrue(calendar.isDate(viewModel.selectedDate!, inSameDayAs: currentTime.value))
    }

    private func makePopoverWindow(for popover: PopoverPresenting, level: NSWindow.Level = .statusBar) throws -> NSWindow {
        let window = NSWindow(contentViewController: try XCTUnwrap(popover.contentViewController))
        window.isReleasedWhenClosed = false
        window.level = level
        return window
    }

    private func makeController(
        name: String,
        popover: PopoverPresenting,
        interactionMonitor: PopoverInteractionMonitoring,
        eventDetailPresenter: EventDetailWindowPresenting = FakeEventDetailWindowPresenter(),
        toolWindowPresenter: CalendarToolWindowPresenting = CalendarToolWindowController(),
        timeRefreshCoordinator: TimeRefreshCoordinator = TimeRefreshCoordinator(),
        viewModel: CalendarPopoverViewModel? = nil,
        pomodoroEnabled: Bool = false,
        pomodoroTimer: PomodoroTimerController = PomodoroTimerController()
    ) -> PopoverController {
        let userDefaults = UserDefaults(suiteName: name)!
        userDefaults.removePersistentDomain(forName: name)
        let settingsStore = SettingsStore(userDefaults: userDefaults)
        if pomodoroEnabled { settingsStore.setPomodoroEnabled(true) }

        return PopoverController(
            settingsStore: settingsStore,
            eventService: EventService(),
            popover: popover,
            interactionMonitor: interactionMonitor,
            eventDetailPresenter: eventDetailPresenter,
            toolWindowPresenter: toolWindowPresenter,
            timeRefreshCoordinator: timeRefreshCoordinator,
            pomodoroTimer: pomodoroTimer,
            viewModel: viewModel ?? CalendarPopoverViewModel()
        )
    }

    private func makeEvent() -> EKEvent {
        let event = EKEvent(eventStore: EKEventStore())
        event.title = "评审会议"
        event.startDate = Date(timeIntervalSince1970: 1_711_676_800)
        event.endDate = Date(timeIntervalSince1970: 1_711_680_400)
        return event
    }
}

@MainActor
final class PopoverInteractionMonitorTests: XCTestCase {
    func testGlobalMouseMonitorInvokesHandler() {
        let notificationCenter = NotificationCenter()
        let installer = FakeEventMonitorInstaller()
        let monitor = PopoverInteractionMonitor(
            notificationCenter: notificationCenter,
            eventMonitorInstaller: installer
        )
        let expectation = expectation(description: "global mouse interaction")

        monitor.start {
            expectation.fulfill()
        }
        installer.fireGlobalMouseDown()

        wait(for: [expectation], timeout: 1)
        XCTAssertEqual(installer.addGlobalMouseDownMonitorCallCount, 1)
    }

    func testDidResignActiveNotificationInvokesHandler() {
        let notificationCenter = NotificationCenter()
        let installer = FakeEventMonitorInstaller()
        let monitor = PopoverInteractionMonitor(
            notificationCenter: notificationCenter,
            eventMonitorInstaller: installer
        )
        let expectation = expectation(description: "resign active interaction")

        monitor.start {
            expectation.fulfill()
        }
        notificationCenter.post(name: NSApplication.didResignActiveNotification, object: nil)

        wait(for: [expectation], timeout: 1)
    }

    func testStopRemovesInstalledGlobalMonitor() {
        let notificationCenter = NotificationCenter()
        let installer = FakeEventMonitorInstaller()
        let monitor = PopoverInteractionMonitor(
            notificationCenter: notificationCenter,
            eventMonitorInstaller: installer
        )

        monitor.start {}
        monitor.stop()

        XCTAssertEqual(installer.removeMonitorCallCount, 1)
    }
}

@MainActor
private final class FakePopover: NSObject, PopoverPresenting {
    weak var delegate: NSPopoverDelegate?
    var isShown = false
    var behavior: NSPopover.Behavior = .transient
    var animates = false
    var contentSize = NSSize.zero
    var contentViewController: NSViewController?

    private(set) var showCallCount = 0
    private(set) var closeCallCount = 0

    func show(relativeTo positioningRect: NSRect, of positioningView: NSView, preferredEdge: NSRectEdge) {
        isShown = true
        showCallCount += 1
    }

    func performClose(_ sender: Any?) {
        guard isShown else { return }
        let shouldClose = delegate?.popoverShouldClose?(NSPopover()) ?? true
        guard shouldClose else { return }
        isShown = false
        closeCallCount += 1
        delegate?.popoverDidClose?(Notification(name: NSPopover.didCloseNotification, object: self))
    }
}

private final class PopoverMutableBox<Value> {
    var value: Value

    init(_ value: Value) {
        self.value = value
    }
}

@MainActor
private final class FakePopoverInteractionMonitor: PopoverInteractionMonitoring {
    private(set) var startCallCount = 0
    private(set) var stopCallCount = 0
    private(set) var handler: (@MainActor () -> Void)?

    func start(onInteraction: @escaping @MainActor () -> Void) {
        startCallCount += 1
        handler = onInteraction
    }

    func stop() {
        stopCallCount += 1
        handler = nil
    }

    func triggerInteraction() {
        handler?()
    }
}

private final class FakeEventMonitorInstaller: EventMonitorInstalling {
    private(set) var addGlobalMouseDownMonitorCallCount = 0
    private(set) var removeMonitorCallCount = 0

    private var handler: (() -> Void)?

    func addGlobalMouseDownMonitor(handler: @escaping () -> Void) -> Any? {
        addGlobalMouseDownMonitorCallCount += 1
        self.handler = handler
        return UUID()
    }

    func removeMonitor(_ monitor: Any) {
        removeMonitorCallCount += 1
        handler = nil
    }

    func fireGlobalMouseDown() {
        handler?()
    }
}

@MainActor
private final class FakeEventDetailWindowPresenter: EventDetailWindowPresenting {
    var hasUnsavedChanges = false
    private(set) var closeCallCount = 0
    private(set) var showCallCount = 0
    private(set) var lastEvent: EKEvent?
    private(set) var lastAnchorWindow: NSWindow?
    private(set) var lastOnClose: (() -> Void)?
    private(set) var lastComposerTimeRange: CalendarItemCreationTimeRange?

    func show(
        event: EKEvent,
        anchoredTo anchorWindow: NSWindow?,
        onEdit: @escaping (EKEvent) -> Void,
        onDelete: @escaping (EKEvent) -> Void,
        onJoinMeeting: (() -> Void)? = nil,
        onClose: @escaping () -> Void
    ) {
        showCallCount += 1
        lastEvent = event
        lastAnchorWindow = anchorWindow
        lastOnClose = onClose
    }

    func show(
        reminder: EKReminder,
        anchoredTo anchorWindow: NSWindow?,
        onToggle: @escaping (EKReminder) -> Void,
        onEdit: @escaping (EKReminder) -> Void,
        onDelete: @escaping (EKReminder) -> Void,
        onClose: @escaping () -> Void
    ) {
        showCallCount += 1
        lastAnchorWindow = anchorWindow
        lastOnClose = onClose
    }

    func showComposer(
        kind: CalendarItemCreationKind,
        selectedDate: Date,
        initialTimeRange: CalendarItemCreationTimeRange?,
        smartEntry: SmartEntryContext?,
        eventCalendars: [EKCalendar],
        reminderCalendars: [EKCalendar],
        anchoredTo anchorWindow: NSWindow?,
        onSaveEvent: @escaping (CalendarEventCreationRequest) throws -> Void,
        onSaveReminder: @escaping (ReminderCreationRequest) throws -> Void,
        onClose: @escaping () -> Void
    ) {
        showCallCount += 1
        lastAnchorWindow = anchorWindow
        lastOnClose = onClose
        lastComposerTimeRange = initialTimeRange
    }

    func showEditor(
        mode: CalendarItemComposerMode,
        eventCalendars: [EKCalendar],
        reminderCalendars: [EKCalendar],
        anchoredTo anchorWindow: NSWindow?,
        onSaveEvent: @escaping (CalendarEventCreationRequest) throws -> Void,
        onSaveReminder: @escaping (ReminderCreationRequest) throws -> Void,
        onClose: @escaping () -> Void
    ) {
        showCallCount += 1
        lastAnchorWindow = anchorWindow
        lastOnClose = onClose
    }

    func close() {
        closeCallCount += 1
    }
}
