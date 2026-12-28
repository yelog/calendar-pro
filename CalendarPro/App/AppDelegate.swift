import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    enum SettingsWindowConfiguration {
        static let defaultSize = NSSize(width: 920, height: 640)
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
    @Published private(set) var isSettingsCommandDisabled = false
    private var smartEntrySettingsSession: SmartEntrySettingsSession?
    private weak var smartEntryPanelBehindSettings: NSPanel?
    private var holidayFeedRefreshScheduler: HolidayFeedRefreshScheduler?
    private var uiTestPopoverController: PopoverController?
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

    private var hasSettingsDraft: Bool {
        smartEntrySettingsSession?.hasDraft == true
            || (settingsWindow?.firstResponder as? NSTextInputClient)?.hasMarkedText() == true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Sparkle can also finish a prepared update on a normal quit. Recheck here
        // in case editing started after the installer requested a relaunch.
        guard statusBarController?.popoverController.hasUnsavedChanges == true || hasSettingsDraft else {
            return .terminateNow
        }

        let alert = NSAlert()
        alert.messageText = L("Quit without saving?")
        alert.informativeText = L("Unsaved edits will be lost. Saved items won’t be affected.")
        alert.addButton(withTitle: L("Keep Editing"))
        alert.addButton(withTitle: L("Discard and Quit")).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(isUITestPopoverMode ? .regular : .accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        eventService.checkAuthorizationStatus()
        mcpController.refresh()
        if isUITestPopoverMode {
            UpdateChecker.shared.configureForUITests(environment: ProcessInfo.processInfo.environment)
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

        UpdateChecker.shared.canRelaunch = { [weak self] in
            guard let self else { return false }
            return !self.hasSettingsDraft && self.statusBarController?.popoverController.canRelaunchForUpdate == true
        }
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
        statusBarController?.pomodoroTimer.dismissBreakReminder()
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
        guard settingsWindow?.attachedSheet == nil else { return }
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
            guard !window.isKeyWindow, window.attachedSheet == nil else { return }
            centerSettingsWindowOnCurrentScreen(window)
            presentSettingsWindow(window)
            return
        }

        let session = SmartEntrySettingsSession(store: settingsStore.smartEntry)
        let hostingController = NSHostingController(
            rootView: SettingsRootView(
                smartEntrySession: session,
                pomodoroTimer: statusBarController?.pomodoroTimer ?? uiTestPomodoroTimer,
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

        session.window = window
        smartEntrySettingsSession = session
        settingsWindow = window
        presentSettingsWindow(window)
    }

    /// Temporarily switch to `.regular` activation policy so the settings window
    /// appears above all other windows, then restore `.accessory` when it closes.
    private func presentSettingsWindow(_ window: NSWindow) {
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        updateSettingsCommand(notification)
    }

    func windowDidResignKey(_ notification: Notification) {
        updateSettingsCommand(notification)
    }

    func windowWillBeginSheet(_ notification: Notification) {
        updateSettingsCommand(notification)
    }

    func windowDidEndSheet(_ notification: Notification) {
        updateSettingsCommand(notification)
    }

    private func updateSettingsCommand(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        // The sheet can take key status from its parent before it is fully attached.
        isSettingsCommandDisabled = notification.name == NSWindow.willBeginSheetNotification
            || window.isKeyWindow || window.attachedSheet != nil
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === settingsWindow else { return true }
        return smartEntrySettingsSession?.shouldClose(sender) ?? true
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }

        if window === settingsWindow {
            isSettingsCommandDisabled = false
            if let panel = smartEntryPanelBehindSettings, panel.isVisible {
                panel.level = .floating
                panel.makeKeyAndOrderFront(nil)
            }
            smartEntryPanelBehindSettings = nil
            DispatchQueue.main.async { [weak self] in
                self?.settingsWindow = nil
                self?.smartEntrySettingsSession = nil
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

    private var uiTestWeather: WeatherForecastOverview? {
        guard ProcessInfo.processInfo.environment["CALENDAR_PRO_UI_TEST_WEATHER"] == "1" else { return nil }
        let now = uiTestTimeRefreshCoordinator.currentDate
        let calendar = settingsStore.displayCalendar
        let today = calendar.startOfDay(for: now)
        let days = [
            (0, 7, 13), (0, 7, 15), (2, 10, 17), (61, 17, 21), (2, 17, 23),
            (2, 13, 23), (2, 10, 18), (3, 8, 13), (3, 8, 14), (3, 9, 18)
        ]
        return WeatherForecastOverview(
            current: WeatherDescriptor(
                locationName: "深圳", temperatureText: "11°", apparentTemperature: 7, forecastDate: nil,
                weatherCode: 3, isDaytime: true, isCurrentConditions: true, humidity: 45, windSpeed: 35, airQualityIndex: 92
            ),
            dailyForecasts: days.enumerated().map { offset, values in
                let (code, low, high) = values
                return WeatherDescriptor(
                    locationName: "深圳", temperatureText: "\(high)° / \(low)°", apparentTemperature: nil,
                    forecastDate: calendar.date(byAdding: .day, value: offset, to: today),
                    weatherCode: code, isDaytime: true, isCurrentConditions: false,
                    precipitation: code == 61 ? 0.3 : 0, windSpeed: 3, uvIndex: code == 61 ? 1 : 4,
                    minTemperature: Double(low), maxTemperature: Double(high)
                )
            },
            fetchedAt: now
        )
    }

    private func presentUITestWindow() {
        uiTestTimeRefreshCoordinator.start()
        // Use production window routing (including list → detail/editor) in the test host.
        let popover = NSPopover()
        uiTestPopoverController = PopoverController(
            settingsStore: settingsStore,
            eventService: eventService,
            popover: popover,
            timeRefreshCoordinator: uiTestTimeRefreshCoordinator,
            pomodoroTimer: uiTestPomodoroTimer,
            pomodoroStatsStore: pomodoroStatsStore,
            viewModel: uiTestPopoverViewModel
        )
        guard let hostingController = popover.contentViewController as? PopoverSizingHostingController else {
            preconditionFailure("Missing calendar content controller")
        }
        hostingController.rootView = AnyView(hostingController.rootView
            .environment(\.sampleWeather, uiTestWeather)
            .environment(\.smartEntryPasteSource, .sample(ProcessInfo.processInfo.environment["CALENDAR_PRO_UI_TEST_PASTE"])))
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
