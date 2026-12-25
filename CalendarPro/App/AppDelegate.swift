import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    enum SettingsWindowConfiguration {
        static let defaultSize = NSSize(width: 840, height: 560)
        static let minimumSize = NSSize(width: 760, height: 520)
        static let autosaveName = "CalendarProSettingsWindowFrame"
    }

    let settingsStore: SettingsStore = {
        let environment = ProcessInfo.processInfo.environment
        if environment["CALENDAR_PRO_UI_TEST_MODE"] == "popover-window",
           let suiteName = environment["CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE"],
           let userDefaults = UserDefaults(suiteName: suiteName) {
            return SettingsStore(userDefaults: userDefaults)
        }
        return SettingsStore()
    }()
    lazy var eventService = EventService(calendarProvider: { [weak self] in
        self?.settingsStore.displayCalendar ?? .autoupdatingCurrent
    })
    lazy var pomodoroStatsStore = PomodoroStatsStore(calendarProvider: { [weak self] in
        self?.settingsStore.displayCalendar ?? .autoupdatingCurrent
    })
    lazy var mcpController = MCPController(
        settingsStore: settingsStore,
        eventService: eventService,
        calendarProvider: { [weak self] in
            self?.settingsStore.displayCalendar ?? .autoupdatingCurrent
        }
    )

    private var statusBarController: StatusBarController?
    private let shortcutController = GlobalShortcutController()
    private var connectingSource = false
    private var uiTestWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private weak var smartEntryPanelBehindSettings: NSPanel?
    private var holidayFeedRefreshScheduler: HolidayFeedRefreshScheduler?
    private lazy var uiTestEventDetailWindowController = EventDetailWindowController(settingsStore: settingsStore)
    private let uiTestVacationGuideWindowController = VacationGuideWindowController()
    private lazy var uiTestWeatherDetailWindowController = WeatherDetailWindowController(settingsStore: settingsStore)
    private lazy var uiTestPomodoroStatisticsWindowController = PomodoroStatisticsWindowController(settingsStore: settingsStore)
    private lazy var uiTestPopoverViewModel = CalendarPopoverViewModel(
        now: { [weak self] in self?.uiTestTimeRefreshCoordinator.currentDate ?? Date() },
        calendarProvider: { [weak self] in self?.settingsStore.displayCalendar ?? .autoupdatingCurrent }
    )
    private lazy var uiTestTimeRefreshCoordinator = TimeRefreshCoordinator(
        now: { Self.uiTestCurrentDate() },
        calendarProvider: { [weak self] in self?.settingsStore.displayCalendar ?? .autoupdatingCurrent }
    )
    private lazy var uiTestPomodoroTimer = PomodoroTimerController(
        preferences: { [weak self] in self?.settingsStore.pomodoroPreferences ?? .default }
    )

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(isUITestPopoverMode ? .regular : .accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        eventService.checkAuthorizationStatus()
        mcpController.refresh()
        if isUITestPopoverMode {
            presentUITestWindow()
            return
        } else {
            statusBarController = StatusBarController(
                settingsStore: settingsStore,
                eventService: eventService,
                pomodoroStatsStore: pomodoroStatsStore
            )
            shortcutController.onAction = { [weak self] action in
                self?.handleShortcut(action)
            }
            shortcutController.start()
        }

        // 初始化 Sparkle 自动更新
        UpdateChecker.shared.initialize()

        if let client = HolidayFeedClient.configuredClient() {
            let scheduler = HolidayFeedRefreshScheduler(client: client) { [weak self] _ in
                self?.settingsStore.noteHolidayDataUpdated()
            }
            holidayFeedRefreshScheduler = scheduler
            scheduler.start()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        eventService.checkAuthorizationStatus()
        mcpController.refresh()
        settingsStore.syncLaunchAtLoginState()
    }

    func applicationWillTerminate(_ notification: Notification) {
        mcpController.stop()
        shortcutController.stop()
    }

    private func handleShortcut(_ action: GlobalShortcutAction) {
        guard let statusBarController, let button = statusBarController.statusItems.first?.button else { return }
        let popover = statusBarController.popoverController
        guard !popover.isComposerPresented, !connectingSource else { return }
        switch action {
        case .togglePopover:
            if !popover.isShown { NSApp.activate() }
            popover.toggle(relativeTo: button)
        case .joinMeeting:
            statusBarController.joinNextMeeting()
        case .newEvent, .newReminder:
            let kind: CalendarItemCreationKind = action == .newEvent ? .event : .reminder
            connectingSource = true
            Task {
                defer { connectingSource = false }
                guard await kind.connect(to: eventService) else { return }
                NSApp.activate()
                popover.quickCreate(kind, relativeTo: button)
            }
        }
    }

    @objc func openSmartEntrySettings() {
        if let panel = NSApp.keyWindow as? NSPanel, panel.level == .floating {
            smartEntryPanelBehindSettings = panel
            panel.level = .normal
        }
        openSettings()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .openSmartEntrySettings, object: nil)
        }
    }

    @objc func openSettings() {
        if let window = settingsWindow {
            centerSettingsWindowOnCurrentScreen(window)
            presentSettingsWindow(window)
            return
        }

        let hostingController = NSHostingController(
            rootView: SettingsRootView(
                store: settingsStore,
                eventService: eventService,
                pomodoroStatsStore: pomodoroStatsStore,
                shortcutController: shortcutController,
                mcpController: mcpController,
                holidayRefreshScheduler: holidayFeedRefreshScheduler
            )
        )
        // A sidebar selection should never shrink the resizable settings window to its content.
        hostingController.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: SettingsWindowConfiguration.defaultSize),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hostingController
        window.setContentSize(SettingsWindowConfiguration.defaultSize)
        window.title = L("Settings")
        window.minSize = SettingsWindowConfiguration.minimumSize
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName(SettingsWindowConfiguration.autosaveName)
        window.setFrameUsingName(SettingsWindowConfiguration.autosaveName, force: false)
        window.delegate = self
        centerSettingsWindowOnCurrentScreen(window)

        presentSettingsWindow(window)
        settingsWindow = window
    }

    /// Temporarily switch to `.regular` activation policy so the settings window
    /// appears above all other windows, then restore `.accessory` when it closes.
    private func presentSettingsWindow(_ window: NSWindow) {
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }

        if window === settingsWindow {
            if let panel = smartEntryPanelBehindSettings, panel.isVisible {
                panel.level = .floating
                panel.makeKeyAndOrderFront(nil)
            }
            smartEntryPanelBehindSettings = nil
            DispatchQueue.main.async { [weak self] in
                self?.settingsWindow = nil
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    private func centerSettingsWindowOnCurrentScreen(_ settingsWindow: NSWindow) {
        let targetScreen = settingsTargetScreen()
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let targetScreen else { return }

        let visibleFrame = targetScreen.visibleFrame
        let windowSize = settingsWindow.frame.size
        let centeredOrigin = NSPoint(
            x: visibleFrame.midX - windowSize.width / 2,
            y: visibleFrame.midY - windowSize.height / 2
        )

        let clampedOrigin = NSPoint(
            x: max(visibleFrame.minX, min(centeredOrigin.x, visibleFrame.maxX - windowSize.width)),
            y: max(visibleFrame.minY, min(centeredOrigin.y, visibleFrame.maxY - windowSize.height))
        )

        settingsWindow.setFrameOrigin(clampedOrigin)
    }

    private func settingsTargetScreen() -> NSScreen? {
        if let popoverScreen = statusBarController?.popoverContentWindow()?.screen {
            return popoverScreen
        }

        if let keyWindowScreen = NSApp.keyWindow?.screen {
            return keyWindowScreen
        }

        let mouseLocation = NSEvent.mouseLocation
        if let mouseScreen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) {
            return mouseScreen
        }

        return nil
    }

    private var isUITestPopoverMode: Bool {
        ProcessInfo.processInfo.environment["CALENDAR_PRO_UI_TEST_MODE"] == "popover-window"
    }

    private static func uiTestCurrentDate() -> Date {
        let environment = ProcessInfo.processInfo.environment
        if environment["CALENDAR_PRO_UI_TEST_MODE"] == "popover-window",
           let value = environment["CALENDAR_PRO_UI_TEST_NOW"],
           let date = ISO8601DateFormatter().date(from: value) {
            return date
        }
        return Date()
    }

    private func presentUITestWindow() {
        uiTestTimeRefreshCoordinator.start()
        let hostingController = NSHostingController(
            rootView: RootPopoverView(
                settingsStore: settingsStore,
                eventService: eventService,
                viewModel: uiTestPopoverViewModel,
                timeRefreshCoordinator: uiTestTimeRefreshCoordinator,
                pomodoroTimer: uiTestPomodoroTimer,
                pomodoroStatsStore: pomodoroStatsStore,
                upcomingEventMonitor: nil,
                onPresentEventDetailWindow: { [weak self] event, onEdit, onDelete, onClose in
                    self?.uiTestVacationGuideWindowController.close()
                    self?.uiTestWeatherDetailWindowController.close()
                    self?.uiTestEventDetailWindowController.show(
                        event: event,
                        anchoredTo: self?.uiTestWindow,
                        onEdit: onEdit,
                        onDelete: onDelete,
                        onClose: onClose
                    )
                },
                onPresentReminderDetailWindow: { [weak self] reminder, onToggle, onEdit, onDelete, onClose in
                    self?.uiTestVacationGuideWindowController.close()
                    self?.uiTestWeatherDetailWindowController.close()
                    self?.uiTestEventDetailWindowController.show(
                        reminder: reminder,
                        anchoredTo: self?.uiTestWindow,
                        onToggle: onToggle,
                        onEdit: onEdit,
                        onDelete: onDelete,
                        onClose: onClose
                    )
                },
                onPresentItemComposer: { [weak self] kind, selectedDate, initialTimeRange, smartEntry, eventCalendars, reminderCalendars, onSaveEvent, onSaveReminder, onClose in
                    self?.uiTestVacationGuideWindowController.close()
                    self?.uiTestWeatherDetailWindowController.close()
                    self?.uiTestEventDetailWindowController.showComposer(
                        kind: kind,
                        selectedDate: selectedDate,
                        initialTimeRange: initialTimeRange,
                        smartEntry: smartEntry,
                        eventCalendars: eventCalendars,
                        reminderCalendars: reminderCalendars,
                        anchoredTo: self?.uiTestWindow,
                        onSaveEvent: onSaveEvent,
                        onSaveReminder: onSaveReminder,
                        onClose: onClose
                    )
                },
                onPresentItemEditor: { [weak self] mode, eventCalendars, reminderCalendars, onSaveEvent, onSaveReminder, onClose in
                    self?.uiTestVacationGuideWindowController.close()
                    self?.uiTestWeatherDetailWindowController.close()
                    self?.uiTestEventDetailWindowController.showEditor(
                        mode: mode,
                        eventCalendars: eventCalendars,
                        reminderCalendars: reminderCalendars,
                        anchoredTo: self?.uiTestWindow,
                        onSaveEvent: onSaveEvent,
                        onSaveReminder: onSaveReminder,
                        onClose: onClose
                    )
                },
                onPresentVacationGuide: { [weak self] month, onLocate in
                    guard let self else { return }
                    self.uiTestEventDetailWindowController.close()
                    self.uiTestWeatherDetailWindowController.close()
                    self.uiTestVacationGuideWindowController.show(
                        referenceMonth: month,
                        settingsStore: self.settingsStore,
                        eventService: self.eventService,
                        anchoredTo: self.uiTestWindow
                    ) { date in
                        onLocate(date)
                    }
                },
                onPresentWeatherDetailWindow: { [weak self] overview, onClose in
                    guard let self else { return }
                    self.uiTestEventDetailWindowController.close()
                    self.uiTestVacationGuideWindowController.close()
                    self.uiTestWeatherDetailWindowController.show(
                        overview: overview,
                        anchoredTo: self.uiTestWindow,
                        onClose: onClose
                    )
                },
                onPresentPomodoroStatisticsWindow: { [weak self] onClose in
                    self?.uiTestPomodoroStatisticsWindowController.show(
                        statsStore: self?.pomodoroStatsStore ?? PomodoroStatsStore(),
                        anchoredTo: self?.uiTestWindow,
                        onClose: onClose
                    )
                },
                onDismissEventDetailWindow: { [weak self] in
                    self?.uiTestEventDetailWindowController.close()
                },
                onDismissWeatherDetailWindow: { [weak self] in
                    self?.uiTestWeatherDetailWindowController.close()
                },
                onDismissPomodoroStatisticsWindow: { [weak self] in
                    self?.uiTestPomodoroStatisticsWindowController.close()
                },
                onQuit: { NSApp.terminate(nil) }
            )
            .environment(\.smartEntryPasteSource, .sample(ProcessInfo.processInfo.environment["CALENDAR_PRO_UI_TEST_PASTE"]))
        )
        if #available(macOS 13.0, *) {
            hostingController.sizingOptions = NSHostingSizingOptions.preferredContentSize
        }
        let window = NSWindow(
            contentRect: NSRect(
                x: 0, y: 0,
                width: PopoverSurfaceMetrics.calendarWidth(compact: settingsStore.menuBarPreferences.compactPopover),
                height: 400
            ),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hostingController
        window.title = "Calendar Pro"
        window.setContentSize(hostingController.view.fittingSize)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        uiTestWindow = window
    }
}
