import Combine
import Foundation

enum ThemeStyle: String {
    case classic
    case liquidGlass

    static var supportsLiquidGlass: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { return true }
        #endif
        return false
    }

    var effectiveStyle: ThemeStyle {
        Self.supportsLiquidGlass ? self : .classic
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    @Published var menuBarPreferences: MenuBarPreferences
    @Published var pomodoroPreferences: PomodoroPreferences
    @Published var appLanguage: AppLanguage
    @Published private(set) var themeStyle: ThemeStyle
    @Published private(set) var timeZoneIdentifier: String?
    @Published private(set) var showDayTimeline: Bool
    @Published private(set) var dayMarkerFilter: CalendarDayMarkerVisibility
    @Published private(set) var showsCalendarWeather: Bool
    @Published var mcpPreferences: MCPPreferences
    @Published private(set) var holidayDataRevision: Int = 0
    @Published private(set) var launchAtLoginStatus: LaunchAtLoginStatus = .disabled
    @Published private(set) var launchAtLoginEnabled: Bool = false
    @Published private(set) var launchAtLoginStatusMessage: String?
    let smartEntry: SmartEntrySettingsStore

    private let userDefaults: UserDefaults
    private let launchAtLoginController: any LaunchAtLoginControlling
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let menuBarPreferencesKey = "menuBarPreferences"
    private let commemorativeFestivalMigrationVersionKey = "commemorativeFestivalMigrationVersion"
    private static let noHolidaySetSelection = ["no-holiday-sets"]
    private let pomodoroPreferencesKey = "pomodoroPreferences"
    private let appLanguageKey = "appLanguage"
    private let themeStyleKey = "themeStyle"
    private let timeZoneIdentifierKey = "appTimeZoneIdentifier"
    private let showDayTimelineKey = "showDayTimeline"
    private let dayMarkerFilterKey = "dayMarkerFilter"
    private let showsCalendarWeatherKey = "showsCalendarWeather"
    private let mcpPreferencesKey = "mcpPreferences"

    init(
        userDefaults: UserDefaults = .standard,
        launchAtLoginController: any LaunchAtLoginControlling = SystemLaunchAtLoginController(),
        smartEntryKeychain: any SmartEntryKeychainStoring = SystemSmartEntryKeychain()
    ) {
        self.userDefaults = userDefaults
        self.launchAtLoginController = launchAtLoginController
        self.smartEntry = SmartEntrySettingsStore(
            userDefaults: userDefaults,
            keychain: smartEntryKeychain
        )
        themeStyle = userDefaults.string(forKey: themeStyleKey).flatMap(ThemeStyle.init(rawValue:)) ?? .classic
        timeZoneIdentifier = Self.validatedTimeZoneIdentifier(userDefaults.string(forKey: timeZoneIdentifierKey))
        showDayTimeline = userDefaults.bool(forKey: showDayTimelineKey)
        dayMarkerFilter = userDefaults.string(forKey: dayMarkerFilterKey)
            .flatMap(CalendarDayMarkerVisibility.init(rawValue:)) ?? .all
        showsCalendarWeather = userDefaults.bool(forKey: showsCalendarWeatherKey)

        if let data = userDefaults.data(forKey: mcpPreferencesKey),
           let decoded = try? decoder.decode(MCPPreferences.self, from: data) {
            mcpPreferences = decoded
        } else {
            mcpPreferences = .default
        }

        if let rawValue = userDefaults.string(forKey: appLanguageKey),
           let appLanguage = AppLanguage(rawValue: rawValue) {
            self.appLanguage = appLanguage
        } else {
            self.appLanguage = .simplifiedChinese
        }

        let savedMenuBarPreferences = userDefaults.data(forKey: menuBarPreferencesKey)
        if
            let data = savedMenuBarPreferences,
            let decoded = try? decoder.decode(MenuBarPreferences.self, from: data)
        {
            menuBarPreferences = decoded
        } else {
            menuBarPreferences = .default
        }

        if
            let data = userDefaults.data(forKey: pomodoroPreferencesKey),
            let decoded = try? decoder.decode(PomodoroPreferences.self, from: data)
        {
            pomodoroPreferences = decoded
        } else {
            pomodoroPreferences = .default
        }

        migrateCommemorativeFestivalSelection(from: savedMenuBarPreferences)
        syncLaunchAtLoginState()
    }

    func setAppLanguage(_ appLanguage: AppLanguage) {
        self.appLanguage = appLanguage
        userDefaults.set(appLanguage.rawValue, forKey: appLanguageKey)
        objectWillChange.send()
    }

    func setThemeStyle(_ style: ThemeStyle) {
        guard style != themeStyle else { return }
        themeStyle = style
        userDefaults.set(style.rawValue, forKey: themeStyleKey)
    }

    var effectiveTimeZone: TimeZone {
        timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? .autoupdatingCurrent
    }

    var displayCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = effectiveTimeZone
        calendar.firstWeekday = menuBarPreferences.weekStart == .monday ? 2 : 1
        return calendar
    }

    func setTimeZoneIdentifier(_ identifier: String?) {
        let validatedIdentifier = Self.validatedTimeZoneIdentifier(identifier)
        timeZoneIdentifier = validatedIdentifier
        if let validatedIdentifier {
            userDefaults.set(validatedIdentifier, forKey: timeZoneIdentifierKey)
        } else {
            userDefaults.removeObject(forKey: timeZoneIdentifierKey)
        }
    }

    private static func validatedTimeZoneIdentifier(_ identifier: String?) -> String? {
        guard let identifier, TimeZone(identifier: identifier) != nil else { return nil }
        return identifier
    }

    func setTokenEnabled(_ isEnabled: Bool, for token: DisplayTokenKind) {
        guard let index = menuBarPreferences.tokens.firstIndex(where: { $0.token == token }) else { return }
        var prefs = menuBarPreferences
        prefs.tokens[index].isEnabled = isEnabled
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setTokenStyle(_ style: DisplayTokenStyle, for token: DisplayTokenKind) {
        guard let index = menuBarPreferences.tokens.firstIndex(where: { $0.token == token }) else { return }
        var prefs = menuBarPreferences
        prefs.tokens[index].style = style
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func moveToken(_ token: DisplayTokenKind, by delta: Int) {
        let sorted = menuBarPreferences.tokens.sorted { $0.order < $1.order }

        guard let currentIndex = sorted.firstIndex(where: { $0.token == token }) else { return }

        let targetIndex = currentIndex + delta
        guard sorted.indices.contains(targetIndex) else { return }

        var reordered = sorted
        reordered.swapAt(currentIndex, targetIndex)

        for index in reordered.indices {
            reordered[index].order = index
        }

        var prefs = menuBarPreferences
        prefs.tokens = reordered
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func reorderTokens(_ tokens: [DisplayTokenKind]) {
        let current = menuBarPreferences.tokens.sorted { $0.order < $1.order }
        guard let order = reordered(current.map(\.token), with: tokens) else { return }
        menuBarPreferences.tokens = order.enumerated().compactMap { index, kind in
            guard var preference = current.first(where: { $0.token == kind }) else { return nil }
            preference.order = index
            return preference
        }
        persistMenuBarPreferences()
    }

    // Leave slots for language-specific items intact when they are not shown.
    private func reordered<Item: Hashable>(_ current: [Item], with visible: [Item]) -> [Item]? {
        let items = Set(visible)
        guard items.count == visible.count, items.isSubset(of: Set(current)) else { return nil }
        var replacement = visible.makeIterator()
        let result = current.map { items.contains($0) ? (replacement.next() ?? $0) : $0 }
        return result == current ? nil : result
    }

    func setSeparator(_ separator: String) {
        var prefs = menuBarPreferences
        prefs.separator = separator
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setMenuBarTextBold(_ isBold: Bool) {
        var prefs = menuBarPreferences
        prefs.textStyle.isBold = isBold
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setMenuBarTextColorHex(_ colorHex: String?) {
        var prefs = menuBarPreferences
        prefs.textStyle.foregroundColorHex = colorHex
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setMenuBarFilledBackground(_ enabled: Bool) {
        var prefs = menuBarPreferences
        prefs.textStyle.usesFilledBackground = enabled
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setMenuBarFillColorHex(_ colorHex: String) {
        var prefs = menuBarPreferences
        prefs.textStyle.backgroundColorHex = colorHex
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func resetMenuBarTextStyle() {
        var prefs = menuBarPreferences
        prefs.textStyle = .default
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setPomodoroEnabled(_ enabled: Bool) {
        var prefs = pomodoroPreferences
        prefs.isEnabled = enabled
        pomodoroPreferences = prefs
        persistPomodoroPreferences()
    }

    func setPomodoroDuration(_ minutes: Int, for kind: PomodoroDuration) {
        pomodoroPreferences.setDuration(minutes, for: kind)
        persistPomodoroPreferences()
    }

    func setPomodoroAutoStartNextFocus(_ enabled: Bool) {
        pomodoroPreferences.autoStartNextFocus = enabled
        persistPomodoroPreferences()
    }

    func setPomodoroMenuBarStyle(_ style: PomodoroMenuBarStyle) {
        var prefs = pomodoroPreferences
        prefs.menuBarStyle = style
        pomodoroPreferences = prefs
        persistPomodoroPreferences()
    }

    func setPomodoroNotificationsEnabled(_ enabled: Bool) {
        var prefs = pomodoroPreferences
        prefs.reminders.notificationsEnabled = enabled
        pomodoroPreferences = prefs
        persistPomodoroPreferences()
    }

    func setPomodoroSoundEnabled(_ enabled: Bool) {
        var prefs = pomodoroPreferences
        prefs.reminders.soundEnabled = enabled
        pomodoroPreferences = prefs
        persistPomodoroPreferences()
    }

    private func migrateCommemorativeFestivalSelection(from data: Data?) {
        guard userDefaults.integer(forKey: commemorativeFestivalMigrationVersionKey) < 1 else { return }
        defer { userDefaults.set(1, forKey: commemorativeFestivalMigrationVersionKey) }

        guard !menuBarPreferences.enabledHolidayIDs.isEmpty else { return }
        guard !menuBarPreferences.enabledHolidayIDs.contains(MainlandCNProvider.commemorativeFestivalSetID) else { return }

        let mainlandSetIDs = [
            MainlandCNProvider.statutoryHolidaySetID,
            MainlandCNProvider.adjustmentWorkdaySetID
        ]
        guard menuBarPreferences.enabledHolidayIDs.contains(where: mainlandSetIDs.contains) else { return }
        guard let data, let savedPreferences = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              savedPreferences["weatherProvider"] == nil else { return }

        var prefs = menuBarPreferences
        prefs.enabledHolidayIDs.append(MainlandCNProvider.commemorativeFestivalSetID)
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setRegionEnabled(_ isEnabled: Bool, regionID: String) {
        var activeRegions = menuBarPreferences.activeRegionIDs

        if isEnabled {
            if !activeRegions.contains(regionID) {
                activeRegions.append(regionID)
            }
        } else {
            activeRegions.removeAll { $0 == regionID }
        }

        var prefs = menuBarPreferences
        prefs.activeRegionIDs = activeRegions
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setWorkRegion(_ regionID: String) {
        guard let index = menuBarPreferences.activeRegionIDs.firstIndex(of: regionID), index > 0 else { return }
        var regions = menuBarPreferences.activeRegionIDs
        regions.remove(at: index)
        regions.insert(regionID, at: 0)
        menuBarPreferences.activeRegionIDs = regions
        persistMenuBarPreferences()
    }

    /// Only restore fields the preset controls. Changes made elsewhere survive undo.
    @discardableResult
    func undoPanelPreset(_ preset: PanelPreset, previous: MenuBarPreferences) -> Bool {
        var restored = menuBarPreferences
        restored.showEvents = previous.showEvents
        restored.showUpcomingSection = previous.showUpcomingSection
        restored.showRemindersBoard = previous.showRemindersBoard
        restored.showWeather = previous.showWeather
        restored.showAlmanac = previous.showAlmanac
        restored.panelOrder = previous.panelOrder
        if preset == .office {
            restored.showCalendarEvents = previous.showCalendarEvents
            restored.showReminders = previous.showReminders
            restored.showUpcomingIndicator = previous.showUpcomingIndicator
            restored.eventListMode = previous.eventListMode
        }
        var expected = restored
        expected.apply(preset)
        guard expected == menuBarPreferences else { return false }
        menuBarPreferences = restored
        persistMenuBarPreferences()
        return true
    }

    func applyPanelPreset(_ preset: PanelPreset) {
        menuBarPreferences.apply(preset)
        persistMenuBarPreferences()
    }

    func movePanelModule(_ module: PanelModule, by delta: Int) {
        var order = menuBarPreferences.panelOrder
        guard let index = order.firstIndex(of: module), order.indices.contains(index + delta) else { return }
        order.swapAt(index, index + delta)
        menuBarPreferences.panelOrder = order
        persistMenuBarPreferences()
    }

    func reorderPanelModules(_ modules: [PanelModule]) {
        guard let order = reordered(menuBarPreferences.panelOrder, with: modules) else { return }
        menuBarPreferences.panelOrder = order
        persistMenuBarPreferences()
    }

    func setShowMeetingCountdown(_ enabled: Bool) {
        menuBarPreferences.showMeetingCountdown = enabled
        persistMenuBarPreferences()
    }

    func setShowHolidayCountdown(_ enabled: Bool) {
        menuBarPreferences.showHolidayCountdown = enabled
        persistMenuBarPreferences()
    }

    func setHideMeetingTitles(_ enabled: Bool) {
        menuBarPreferences.hideMeetingTitles = enabled
        persistMenuBarPreferences()
    }

    func setHolidaySetEnabled(_ isEnabled: Bool, holidaySetID: String, allKnownSetIDs: [String]) {
        let knownSetIDs = Set(allKnownSetIDs)
        guard knownSetIDs.contains(holidaySetID) else { return }
        let currentSelection = menuBarPreferences.enabledHolidayIDs
        var enabledSetIDs = currentSelection.isEmpty ? knownSetIDs : knownSetIDs.intersection(currentSelection)

        if isEnabled {
            enabledSetIDs.insert(holidaySetID)
        } else {
            enabledSetIDs.remove(holidaySetID)
        }

        var prefs = menuBarPreferences
        if enabledSetIDs == knownSetIDs {
            prefs.enabledHolidayIDs = []
        } else if enabledSetIDs.isEmpty {
            prefs.enabledHolidayIDs = Self.noHolidaySetSelection
        } else {
            prefs.enabledHolidayIDs = allKnownSetIDs.filter { enabledSetIDs.contains($0) }
        }
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func noteHolidayDataUpdated() {
        holidayDataRevision += 1
    }

    func setShowEvents(_ show: Bool) {
        var prefs = menuBarPreferences
        prefs.showEvents = show
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setShowCalendarEvents(_ enabled: Bool) {
        var prefs = menuBarPreferences
        prefs.showCalendarEvents = enabled
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    // [] means all sources, including future ones. Never turn the last visible
    // deselection into "all", even if a previously selected account disappeared.
    private func setSourceEnabled(
        _ enabled: Bool,
        calendarID: String,
        allIDs: [String],
        selection: WritableKeyPath<MenuBarPreferences, [String]>
    ) {
        let saved = menuBarPreferences[keyPath: selection]
        var ids = saved.isEmpty ? allIDs : saved
        if enabled {
            if !ids.contains(calendarID) { ids.append(calendarID) }
        } else {
            ids.removeAll { $0 == calendarID }
        }
        if !allIDs.isEmpty {
            let selected = Set(ids)
            ids = allIDs.filter { selected.contains($0) }
            guard !ids.isEmpty else { return }
            if ids.count == allIDs.count { ids = [] }
        }
        guard ids != saved else { return }
        menuBarPreferences[keyPath: selection] = ids
        persistMenuBarPreferences()
    }

    func selectAllSources(_ selection: WritableKeyPath<MenuBarPreferences, [String]>) {
        guard !menuBarPreferences[keyPath: selection].isEmpty else { return }
        menuBarPreferences[keyPath: selection] = []
        persistMenuBarPreferences()
    }

    func setCalendarEnabled(_ enabled: Bool, calendarID: String, allCalendarIDs: [String] = []) {
        setSourceEnabled(enabled, calendarID: calendarID, allIDs: allCalendarIDs, selection: \.enabledCalendarIDs)
    }

    func setShowReminders(_ enabled: Bool) {
        var prefs = menuBarPreferences
        prefs.showReminders = enabled
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setWeekStart(_ weekStart: WeekStart) {
        var prefs = menuBarPreferences
        prefs.weekStart = weekStart
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setHighlightWeekends(_ enabled: Bool) {
        var prefs = menuBarPreferences
        prefs.highlightWeekends = enabled
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setCompactPopover(_ enabled: Bool) {
        menuBarPreferences.compactPopover = enabled
        persistMenuBarPreferences()
    }

    func setFixedSixWeeks(_ enabled: Bool) {
        menuBarPreferences.fixedSixWeeks = enabled
        persistMenuBarPreferences()
    }

    func setShowDayMarkers(_ enabled: Bool) {
        menuBarPreferences.showDayMarkers = enabled
        persistMenuBarPreferences()
    }

    func setDayMarkerFilter(_ filter: CalendarDayMarkerVisibility) {
        guard dayMarkerFilter != filter else { return }
        dayMarkerFilter = filter
        userDefaults.set(filter.rawValue, forKey: dayMarkerFilterKey)
    }

    func setShowsCalendarWeather(_ enabled: Bool) {
        guard showsCalendarWeather != enabled else { return }
        showsCalendarWeather = enabled
        userDefaults.set(enabled, forKey: showsCalendarWeatherKey)
    }

    func setMCPEnabled(_ enabled: Bool) {
        var preferences = mcpPreferences
        preferences.isEnabled = enabled
        mcpPreferences = preferences
        persistMCPPreferences()
    }

    func setMCPWriteMode(_ mode: MCPWriteMode) {
        var preferences = mcpPreferences
        if mode == .readOnly || preferences.writeMode == .readOnly {
            preferences.allowsDelete = false
        }
        preferences.writeMode = mode
        mcpPreferences = preferences
        persistMCPPreferences()
    }

    func setMCPAllowsDelete(_ enabled: Bool) {
        var preferences = mcpPreferences
        preferences.allowsDelete = enabled && preferences.writeMode == .readWrite
        mcpPreferences = preferences
        persistMCPPreferences()
    }

    func setMCPAuditLoggingEnabled(_ enabled: Bool) {
        var preferences = mcpPreferences
        preferences.auditLoggingEnabled = enabled
        mcpPreferences = preferences
        persistMCPPreferences()
    }

    func setMCPAllowedEventCalendarIDs(_ ids: [String]) {
        var preferences = mcpPreferences
        preferences.allowedEventCalendarIDs = ids
        mcpPreferences = preferences
        persistMCPPreferences()
    }

    func setMCPAllowedReminderCalendarIDs(_ ids: [String]) {
        var preferences = mcpPreferences
        preferences.allowedReminderCalendarIDs = ids
        mcpPreferences = preferences
        persistMCPPreferences()
    }

    func setShowGridLunar(_ enabled: Bool) {
        menuBarPreferences.showGridLunar = enabled
        persistMenuBarPreferences()
    }

    func resetCalendarDisplay() {
        let defaults = MenuBarPreferences.defaultsForCurrentLocale()
        var prefs = menuBarPreferences
        prefs.weekStart = defaults.weekStart
        prefs.highlightWeekends = defaults.highlightWeekends
        prefs.compactPopover = defaults.compactPopover
        prefs.fixedSixWeeks = defaults.fixedSixWeeks
        prefs.showDayMarkers = defaults.showDayMarkers
        prefs.showGridLunar = defaults.showGridLunar
        menuBarPreferences = prefs
        persistMenuBarPreferences()
        setDayMarkerFilter(.all)
        setShowsCalendarWeather(false)
    }

    func setShowAlmanac(_ enabled: Bool) {
        var prefs = menuBarPreferences
        prefs.showAlmanac = enabled
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setShowWeather(_ enabled: Bool) {
        var prefs = menuBarPreferences
        prefs.showWeather = enabled
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setLocationMode(_ mode: LocationMode) {
        var prefs = menuBarPreferences
        prefs.locationMode = mode
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setManualLocation(_ location: WeatherLocation?) {
        var prefs = menuBarPreferences
        prefs.manualLocation = location
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setWeatherProvider(_ provider: WeatherProvider) {
        var prefs = menuBarPreferences
        prefs.weatherProvider = provider
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setQWeatherAPIHost(_ apiHost: String) {
        var prefs = menuBarPreferences
        prefs.qWeatherAPIHost = Self.normalizedQWeatherAPIHost(apiHost)
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setQWeatherAPIKey(_ apiKey: String) {
        let trimmedAPIKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var prefs = menuBarPreferences
        prefs.qWeatherAPIKey = trimmedAPIKey
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func weatherProviderConfiguration(for preferences: MenuBarPreferences? = nil) -> WeatherProviderConfiguration {
        let preferences = preferences ?? menuBarPreferences

        switch preferences.weatherProvider {
        case .openMeteo:
            return .openMeteo
        case .qWeather:
            return .qWeather(
                apiHost: preferences.qWeatherAPIHost,
                apiKey: preferences.qWeatherAPIKey
            )
        case .wttrIn:
            return .wttrIn
        case .sevenTimer:
            return .sevenTimer
        }
    }

    func setShowUpcomingIndicator(_ enabled: Bool) {
        var prefs = menuBarPreferences
        prefs.showUpcomingIndicator = enabled
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setUpcomingReminderMinutes(_ minutes: Int) {
        var prefs = menuBarPreferences
        prefs.upcomingReminderMinutes = minutes
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setUpcomingDisplayStyle(_ style: UpcomingDisplayStyle) {
        menuBarPreferences.upcomingDisplayStyle = style
        persistMenuBarPreferences()
    }

    func setEmphasizeEventStart(_ enabled: Bool) {
        menuBarPreferences.emphasizeEventStart = enabled
        persistMenuBarPreferences()
    }

    func setEventAlerts(_ preferences: EventAlertPreferences) {
        guard EventAlertPreferences.leadTimes.contains(preferences.minutesBefore) else { return }
        menuBarPreferences.eventAlerts = preferences
        persistMenuBarPreferences()
    }

    func setShowDayTimeline(_ enabled: Bool) {
        guard showDayTimeline != enabled else { return }
        showDayTimeline = enabled
        userDefaults.set(enabled, forKey: showDayTimelineKey)
    }

    func setEventListMode(_ mode: EventListMode) {
        var prefs = menuBarPreferences
        prefs.eventListMode = mode
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setShowUpcomingSection(_ enabled: Bool) {
        var prefs = menuBarPreferences
        prefs.showUpcomingSection = enabled
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setUpcomingDayLimit(_ days: Int) {
        var prefs = menuBarPreferences
        prefs.upcomingDayLimit = days
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setUpcomingIncludeReminders(_ enabled: Bool) {
        var prefs = menuBarPreferences
        prefs.upcomingIncludeReminders = enabled
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setUpcomingDefaultExpanded(_ enabled: Bool) {
        var prefs = menuBarPreferences
        prefs.upcomingDefaultExpanded = enabled
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setUpcomingCalendarEnabled(_ enabled: Bool, calendarID: String, allCalendarIDs: [String] = []) {
        setSourceEnabled(enabled, calendarID: calendarID, allIDs: allCalendarIDs, selection: \.upcomingEnabledCalendarIDs)
    }

    func setUpcomingReminderCalendarEnabled(_ enabled: Bool, calendarID: String, allCalendarIDs: [String] = []) {
        setSourceEnabled(enabled, calendarID: calendarID, allIDs: allCalendarIDs, selection: \.upcomingEnabledReminderCalendarIDs)
    }

    func setReminderCalendarEnabled(_ enabled: Bool, calendarID: String, allCalendarIDs: [String] = []) {
        setSourceEnabled(enabled, calendarID: calendarID, allIDs: allCalendarIDs, selection: \.enabledReminderCalendarIDs)
    }

    /// Controls the reminder list entry in the calendar footer.
    func setShowRemindersBoard(_ enabled: Bool) {
        var prefs = menuBarPreferences
        prefs.showRemindersBoard = enabled
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    /// Toggles one reminder list for the board; an empty ID array means all selected.
    func setBoardReminderCalendarEnabled(
        _ enabled: Bool,
        calendarID: String,
        allCalendarIDs: [String] = []
    ) {
        setSourceEnabled(enabled, calendarID: calendarID, allIDs: allCalendarIDs, selection: \.boardEnabledReminderCalendarIDs)
    }

    /// Sets the board grouping mode.
    func setBoardGroupingMode(_ mode: RemindersBoardGroupingMode) {
        var prefs = menuBarPreferences
        prefs.boardGroupingMode = mode
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    /// Sets whether the board shows completed reminders.
    func setBoardShowCompleted(_ enabled: Bool) {
        var prefs = menuBarPreferences
        prefs.boardShowCompleted = enabled
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    /// Sets the completed-row retention window in seconds (0 hides immediately).
    func setBoardCompletedRetentionSeconds(_ seconds: Int) {
        var prefs = menuBarPreferences
        prefs.boardCompletedRetentionSeconds = seconds
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    /// Sets the board color mode.
    func setBoardColorMode(_ mode: RemindersBoardColorMode) {
        var prefs = menuBarPreferences
        prefs.boardColorMode = mode
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func restoreBoardColors(_ colors: BoardColorPreferences, preset: BoardColorPreset) {
        var prefs = menuBarPreferences
        prefs.boardColorPreferences = colors
        prefs.boardColorPreset = preset
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    /// Applies a color preset; custom only flips the flag and keeps current colors.
    func setBoardColorPreset(_ preset: BoardColorPreset) {
        var prefs = menuBarPreferences
        prefs.boardColorPreset = preset
        if let palette = preset.colorPreferences {
            prefs.boardColorPreferences = palette
        }
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    /// Sets one board color; any edit flips the preset to custom.
    func setBoardColorHex(_ colorHex: String, for key: BoardColorKey) {
        var prefs = menuBarPreferences
        prefs.boardColorPreferences.setColorHex(colorHex, for: key)
        prefs.boardColorPreset = .custom
        menuBarPreferences = prefs
        persistMenuBarPreferences()
    }

    func setLaunchAtLoginEnabled(_ enabled: Bool) {
        launchAtLoginStatusMessage = nil

        do {
            try launchAtLoginController.setEnabled(enabled)
            syncLaunchAtLoginState()
        } catch {
            syncLaunchAtLoginState()
            launchAtLoginStatusMessage = launchAtLoginFailureMessage(
                requestedState: enabled,
                currentStatus: launchAtLoginStatus,
                error: error
            )
        }
    }

    private func persistMenuBarPreferences() {
        guard let data = try? encoder.encode(menuBarPreferences) else { return }
        userDefaults.set(data, forKey: menuBarPreferencesKey)
    }

    private func persistPomodoroPreferences() {
        guard let data = try? encoder.encode(pomodoroPreferences) else { return }
        userDefaults.set(data, forKey: pomodoroPreferencesKey)
    }

    private func persistMCPPreferences() {
        guard let data = try? encoder.encode(mcpPreferences) else { return }
        userDefaults.set(data, forKey: mcpPreferencesKey)
    }

    func syncLaunchAtLoginState() {
        let status = launchAtLoginController.status()
        launchAtLoginStatus = status
        launchAtLoginEnabled = status.isEnabled
    }

    private func launchAtLoginFailureMessage(
        requestedState: Bool,
        currentStatus: LaunchAtLoginStatus,
        error: Error
    ) -> String {
        switch currentStatus {
        case .requiresApproval:
            return L("Launch approval required")
        case .unavailable:
            return L("Launch unavailable")
        case .enabled, .disabled:
            let action = requestedState ? L("Enable") : L("Disable")
            return LF("Unable to %@ launch at login: %@", action, error.localizedDescription)
        }
    }

    private static func normalizedQWeatherAPIHost(_ apiHost: String) -> String {
        let trimmed = apiHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        if let url = URL(string: trimmed), let host = url.host {
            return host
        }

        let withoutScheme = trimmed
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
        return withoutScheme.split(separator: "/").first.map(String.init) ?? ""
    }
}
