import AppKit
import Combine

private final class StatusIndicatorOverlayView: NSView {
    var image: NSImage? {
        didSet { needsDisplay = true }
    }
    weak var statusButton: NSStatusBarButton?

    override func layout() {
        super.layout()
        guard let statusButton else { return }
        let imageRect = statusButton.cell?.imageRect(forBounds: statusButton.bounds) ?? statusButton.bounds
        if frame != imageRect {
            frame = imageRect
        }
    }

    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let image else { return }
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private let statusItemAutosaveName = "CalendarProStatusBarItem"

@MainActor
final class StatusBarController {
    private(set) var statusItems: [NSStatusItem] = []
    private(set) var popoverController: PopoverController
    private let menuBarViewModel: MenuBarViewModel
    private let upcomingEventMonitor: UpcomingEventMonitor
    private let eventAlerts: EventAlertCoordinator
    private let textImageRenderer = MenuBarTextImageRenderer()
    private let settingsStore: SettingsStore
    private let eventService: EventService
    private let timeRefreshCoordinator: TimeRefreshCoordinator
    private let pomodoroStatsStore: PomodoroStatsStore
    private let pomodoroReminderService = PomodoroReminderService()
    let pomodoroTimer: PomodoroTimerController
    private var indicatorOverlayViews: [ObjectIdentifier: StatusIndicatorOverlayView] = [:]

    private var cancellables = Set<AnyCancellable>()

    init(
        settingsStore: SettingsStore,
        eventService: EventService,
        pomodoroStatsStore: PomodoroStatsStore = PomodoroStatsStore()
    ) {
        self.settingsStore = settingsStore
        self.eventService = eventService
        self.pomodoroStatsStore = pomodoroStatsStore
        timeRefreshCoordinator = TimeRefreshCoordinator(calendarProvider: { settingsStore.displayCalendar })
        pomodoroTimer = PomodoroTimerController(
            statsStore: pomodoroStatsStore,
            reminderService: pomodoroReminderService,
            reminderPreferences: { settingsStore.pomodoroPreferences.reminders },
            preferences: { settingsStore.pomodoroPreferences },
            schedule: { date, end in
                PomodoroSchedule.read(at: date, through: end, service: eventService, settings: settingsStore)
            }
        )
        upcomingEventMonitor = UpcomingEventMonitor(
            eventService: eventService,
            settingsStore: settingsStore,
            timeRefreshCoordinator: timeRefreshCoordinator,
            calendar: { settingsStore.displayCalendar }
        )
        eventAlerts = EventAlertCoordinator(
            service: eventService, settings: settingsStore, monitor: upcomingEventMonitor
        )
        popoverController = PopoverController(
            settingsStore: settingsStore,
            eventService: eventService,
            timeRefreshCoordinator: timeRefreshCoordinator,
            pomodoroTimer: pomodoroTimer,
            pomodoroStatsStore: pomodoroStatsStore,
            upcomingEventMonitor: upcomingEventMonitor
        )
        menuBarViewModel = MenuBarViewModel(
            settingsStore: settingsStore,
            timeRefreshCoordinator: timeRefreshCoordinator
        )
        upcomingEventMonitor.onJoined = { [weak self] in
            self?.popoverController.closePopover()
        }
        eventAlerts.presentEvents = { [weak self] events, showDetail in
            guard let self, !self.popoverController.isComposerPresented else { return }
            self.showMeetings()
            self.upcomingEventMonitor.showNotificationEvents(events, showDetail: showDetail)
        }
        pomodoroReminderService.shortFocusAlert = { [weak self] id in
            self?.eventAlerts.shortFocusAlert(for: id, near: Date())
        }
        EventNotificationService.shared.onPomodoroBreakAction = { [weak self] action, id in
            guard let self else { return }
            let result = self.pomodoroTimer.handleBreakAction(action, id: id)
            if result == .needsReview, let button = self.statusItems.first?.button {
                self.popoverController.showPomodoroForReview(relativeTo: button)
            }
        }

        configureStatusItems()
        bindViewModel()
        menuBarViewModel.start()
        upcomingEventMonitor.start()
        eventAlerts.start()
        
        // NOTE: 不监听屏幕变化通知。macOS 会自动处理菜单栏布局，
        // autosaveName 会确保位置持久化。重建 StatusItem 会丢失 window ID
        // 导致 Ice 等菜单栏管理器无法识别同一个 item。
    }
    
    nonisolated deinit {
        // StatusBarController 生命周期与应用相同，由 AppDelegate 持有
        // 应用退出时所有 status items 会自动移除
    }

    private func configureStatusItems() {
        guard statusItems.isEmpty else { return }
        
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = statusItemAutosaveName
        configureStatusButton(statusItem.button)
        statusItems.append(statusItem)
    }
    
    private func configureStatusButton(_ button: NSStatusBarButton?) {
        guard let button else { return }
        button.target = self
        button.action = #selector(togglePopover(_:))
        // 默认使用模板图片；自定义颜色或填充背景时切换为彩色图片。
        button.imagePosition = .imageOnly
        applyStatusImage(
            menuBarViewModel.displayText,
            style: settingsStore.menuBarPreferences.textStyle,
            indicator: nil,
            to: button
        )
    }

    private func bindViewModel() {
        bindPomodoroSchedule()
        Publishers.Merge(
            settingsStore.$timeZoneIdentifier.dropFirst().map { _ in () },
            timeRefreshCoordinator.$dayChangeRevision.dropFirst().map { _ in () }
        )
            .receive(on: RunLoop.main)
            .sink { [weak self] in
                self?.pomodoroStatsStore.refreshTimeContext()
            }
            .store(in: &cancellables)

        let menuBarStylePublisher = settingsStore.$menuBarPreferences
            .map { $0.textStyle }
            .removeDuplicates()

        Publishers.CombineLatest(
            Publishers.CombineLatest4(
                menuBarViewModel.$displayText,
                menuBarStylePublisher,
                upcomingEventMonitor.$activeIndicator,
                pomodoroTimer.$state
            ),
            settingsStore.$pomodoroPreferences.removeDuplicates()
        )
            .receive(on: RunLoop.main)
            .sink { [weak self] combined, pomodoroPreferences in
                guard let self else { return }
                let (text, style, indicator, pomodoroState) = combined
                self.statusItems.forEach {
                    if let button = $0.button {
                        self.applyStatusImage(
                            text,
                            style: style,
                            indicator: indicator,
                            pomodoroState: pomodoroState,
                            pomodoroPreferences: pomodoroPreferences,
                            to: button
                        )
                    }
                }
            }
            .store(in: &cancellables)

        settingsStore.$pomodoroPreferences
            .map { ($0.isEnabled, $0.reminders.notificationsEnabled) }
            .removeDuplicates(by: ==)
            .receive(on: RunLoop.main)
            .sink { [weak self] isEnabled, notificationsEnabled in
                if !isEnabled {
                    self?.pomodoroTimer.end()
                } else if !notificationsEnabled {
                    self?.pomodoroTimer.dismissBreakReminder()
                }
            }
            .store(in: &cancellables)
    }

    private func bindPomodoroSchedule() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.willSleepNotification)
            .sink { [weak self] _ in
                guard let self, self.settingsStore.pomodoroPreferences.isEnabled else { return }
                self.pomodoroTimer.willSleep()
            }
            .store(in: &cancellables)
        workspace.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in
                guard let self, self.settingsStore.pomodoroPreferences.isEnabled else { return }
                self.pomodoroTimer.didWake()
            }
            .store(in: &cancellables)

        Publishers.MergeMany([
            settingsStore.$menuBarPreferences
                .map { MenuBarEventSources($0, requireIndicator: false)?.calendarIDs }
                .removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settingsStore.$timeZoneIdentifier.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settingsStore.$pomodoroPreferences.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher(),
            eventService.$storeChangeRevision.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            eventService.$isAuthorized.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            timeRefreshCoordinator.$currentDate.map { Int($0.timeIntervalSince1970 / 60) }
                .removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher()
        ])
        .receive(on: RunLoop.main)
        .sink { [weak self] in
            guard let self, self.settingsStore.pomodoroPreferences.isEnabled,
                  self.popoverController.isShown || self.pomodoroTimer.state.isActive else { return }
            self.pomodoroTimer.refreshPlan()
        }
        .store(in: &cancellables)
    }

    private func applyStatusImage(
        _ text: String,
        style: MenuBarTextStyle,
        indicator: MenuBarEventIndicator?,
        pomodoroState: PomodoroTimerController.State = .idle,
        pomodoroPreferences: PomodoroPreferences = .default,
        to button: NSStatusBarButton
    ) {
        let suffix = PomodoroMenuBarFormatter.suffix(
            for: pomodoroState, preferences: pomodoroPreferences, prioritizeEvent: indicator?.prioritizesEventTime == true
        )
        let displayText = [text, indicator?.countdownText, suffix].compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: "  ")
        let renderResult = textImageRenderer.render(text: displayText, style: style, indicator: indicator)
        button.image = renderResult.image
        applyIndicatorOverlay(renderResult.indicatorOverlayImage, to: button)
        // Avoid reading the visual suffix (including its progress glyphs) twice.
        func description(_ timer: String?) -> String {
            [indicator?.tooltipText, timer, text].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
        }
        let timer = pomodoroPreferences.isEnabled ? pomodoroState : .idle
        button.toolTip = description(PomodoroMenuBarFormatter.tooltip(for: timer))
        button.setAccessibilityLabel(description(PomodoroMenuBarFormatter.accessibilityText(for: timer)))
    }

    private func applyIndicatorOverlay(_ image: NSImage?, to button: NSStatusBarButton) {
        let key = ObjectIdentifier(button)
        guard let image else {
            indicatorOverlayViews.removeValue(forKey: key)?.removeFromSuperview()
            return
        }

        let overlay = indicatorOverlayViews[key] ?? {
            let view = StatusIndicatorOverlayView(frame: .zero)
            view.statusButton = button
            button.addSubview(view)
            indicatorOverlayViews[key] = view
            return view
        }()

        overlay.image = image
        overlay.frame = button.cell?.imageRect(forBounds: button.bounds) ?? button.bounds
    }

    @objc
    private func togglePopover(_ sender: AnyObject?) {
        guard let button = sender as? NSStatusBarButton else { return }
        popoverController.toggle(relativeTo: button)
    }

    func joinNextMeeting() {
        if !upcomingEventMonitor.joinNextMeeting() { showMeetings() }
    }

    private func showMeetings() {
        guard let button = statusItems.first?.button else { return }
        NSApp.activate()
        if popoverController.isShown {
            popoverController.popoverContentWindow()?.makeKeyAndOrderFront(nil)
        } else {
            popoverController.toggle(relativeTo: button)
        }
    }

    func popoverContentWindow() -> NSWindow? {
        popoverController.popoverContentWindow()
    }
}
