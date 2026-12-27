import Foundation

enum DisplayTokenKind: String, Codable, CaseIterable, Identifiable {
    case date
    case time
    case weekday
    case lunar
    case holiday
    case weather

    var id: String { rawValue }
}

enum DisplayTokenStyle: String, Codable, CaseIterable {
    case numeric
    case numericUnpadded = "numericUnpaddedDay"
    case short
    case shortUnpadded = "shortUnpaddedDay"
    case full
    case chineseMonthDay
    case chineseMonthDayUnpadded = "chineseMonthDayUnpaddedDay"
    case chineseFull
    case chineseFullUnpadded = "chineseFullUnpaddedDay"
    case chineseWeekday
    case weatherTemperature
    case weatherConditionTemperature
    case weatherTemperaturePM25
    case weatherTemperatureAQI
    case weatherFeelsLike
}

enum WeekStart: String, Codable, CaseIterable {
    case sunday
    case monday
}

enum EventListMode: String, Codable, CaseIterable, Identifiable {
    case day
    case overview

    var id: String { rawValue }

    var title: String {
        switch self {
        case .day: return L("Event View Day")
        case .overview: return L("Event View Overview")
        }
    }
}

enum UpcomingDisplayStyle: String, Codable, Sendable {
    case dots, compact, title
}

struct EventAlertPreferences: Codable, Equatable, Sendable {
    static let leadTimes = [0, 5, 10, 15, 30, 60]

    var enabled = false
    var minutesBefore = 5
    var alsoAtStart = false
    var soundEnabled = false
    var meetingsOnly = false
    var skipExistingAlarms = true
}

extension EventAlertPreferences {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        if let minutes = try values.decodeIfPresent(Int.self, forKey: .minutesBefore), Self.leadTimes.contains(minutes) {
            minutesBefore = minutes
        }
        alsoAtStart = try values.decodeIfPresent(Bool.self, forKey: .alsoAtStart) ?? alsoAtStart
        soundEnabled = try values.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? soundEnabled
        meetingsOnly = try values.decodeIfPresent(Bool.self, forKey: .meetingsOnly) ?? meetingsOnly
        skipExistingAlarms = try values.decodeIfPresent(Bool.self, forKey: .skipExistingAlarms) ?? skipExistingAlarms
    }
}

enum PomodoroMenuBarStyle: String, Codable, CaseIterable, Identifiable {
    case countdown
    case progress
    case pie

    var id: String { rawValue }
}

enum PomodoroDuration: CaseIterable {
    case focus, shortBreak, longBreak, preparation

    var range: ClosedRange<Int> {
        switch self {
        case .focus: 1...120
        case .shortBreak, .longBreak: 1...60
        case .preparation: 0...30
        }
    }
}

struct PomodoroPreferences: Codable, Equatable {
    var isEnabled: Bool
    var menuBarStyle: PomodoroMenuBarStyle
    var reminders: PomodoroReminderPreferences
    private(set) var focusMinutes = PomodoroTimerController.focusDuration / 60
    private(set) var shortBreakMinutes = PomodoroTimerController.shortBreakDuration / 60
    private(set) var longBreakMinutes = PomodoroTimerController.longBreakDuration / 60
    private(set) var preparationMinutes = 5
    var autoStartNextFocus = false

    mutating func setDuration(_ minutes: Int, for kind: PomodoroDuration) {
        let value = min(max(minutes, kind.range.lowerBound), kind.range.upperBound)
        switch kind {
        case .focus: focusMinutes = value
        case .shortBreak: shortBreakMinutes = value
        case .longBreak: longBreakMinutes = value
        case .preparation: preparationMinutes = value
        }
    }

    static let `default` = PomodoroPreferences(
        isEnabled: false,
        menuBarStyle: .countdown,
        reminders: .default
    )
}

extension PomodoroPreferences {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            isEnabled: try values.decode(Bool.self, forKey: .isEnabled),
            menuBarStyle: try values.decode(PomodoroMenuBarStyle.self, forKey: .menuBarStyle),
            reminders: try values.decode(PomodoroReminderPreferences.self, forKey: .reminders)
        )
        setDuration(try values.decodeIfPresent(Int.self, forKey: .focusMinutes) ?? focusMinutes, for: .focus)
        setDuration(try values.decodeIfPresent(Int.self, forKey: .shortBreakMinutes) ?? shortBreakMinutes, for: .shortBreak)
        setDuration(try values.decodeIfPresent(Int.self, forKey: .longBreakMinutes) ?? longBreakMinutes, for: .longBreak)
        setDuration(try values.decodeIfPresent(Int.self, forKey: .preparationMinutes) ?? preparationMinutes, for: .preparation)
        // Only people already using the old timer had automatic cycles.
        autoStartNextFocus = try values.decodeIfPresent(Bool.self, forKey: .autoStartNextFocus) ?? isEnabled
    }
}

struct PomodoroReminderPreferences: Codable, Equatable {
    var notificationsEnabled: Bool
    var soundEnabled: Bool

    static let `default` = PomodoroReminderPreferences(
        notificationsEnabled: true,
        soundEnabled: true
    )
}

struct DisplayTokenPreference: Codable, Equatable, Identifiable {
    var token: DisplayTokenKind
    var isEnabled: Bool
    var order: Int
    var style: DisplayTokenStyle

    var id: DisplayTokenKind { token }
}

struct MenuBarTextStyle: Codable, Equatable {
    var isBold: Bool
    var foregroundColorHex: String?
    var usesFilledBackground: Bool
    var backgroundColorHex: String

    static let defaultCustomForegroundColorHex = "#4B5563"
    static let defaultBackgroundColorHex = "#F2F4F7"

    static let `default` = MenuBarTextStyle(
        isBold: true,
        foregroundColorHex: nil,
        usesFilledBackground: false,
        backgroundColorHex: defaultBackgroundColorHex
    )

    static func automaticForegroundColorHex(for backgroundColorHex: String) -> String {
        guard let components = rgbComponents(from: backgroundColorHex) else {
            return defaultCustomForegroundColorHex
        }

        let luminance = 0.2126 * linearized(components.red)
            + 0.7152 * linearized(components.green)
            + 0.0722 * linearized(components.blue)

        return luminance > 0.55 ? defaultCustomForegroundColorHex : "#FFFFFF"
    }

    private static func rgbComponents(from hex: String) -> (red: Double, green: Double, blue: Double)? {
        let value = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard value.count == 6, let integer = UInt64(value, radix: 16) else { return nil }

        return (
            red: Double((integer >> 16) & 0xFF) / 255,
            green: Double((integer >> 8) & 0xFF) / 255,
            blue: Double(integer & 0xFF) / 255
        )
    }

    private static func linearized(_ component: Double) -> Double {
        component <= 0.03928
            ? component / 12.92
            : pow((component + 0.055) / 1.055, 2.4)
    }
}

enum LocationMode: String, Codable, CaseIterable {
    case automatic
    case manual
}

enum WeatherProvider: String, Codable, CaseIterable {
    case openMeteo
    case qWeather
    case wttrIn
    case sevenTimer

    var displayName: String {
        switch self {
        case .openMeteo:
            return L("Weather Provider Open-Meteo")
        case .qWeather:
            return L("Weather Provider QWeather")
        case .wttrIn:
            return L("Weather Provider wttr.in")
        case .sevenTimer:
            return L("Weather Provider 7Timer")
        }
    }
}

struct WeatherLocation: Codable, Equatable, Sendable {
    let latitude: Double
    let longitude: Double
    let name: String
    let country: String?
    let admin1: String?
}

enum PanelModule: String, Codable, CaseIterable {
    case weather, almanac, pomodoro, events

    var title: String {
        switch self {
        case .weather: L("Weather")
        case .almanac: L("Almanac")
        case .pomodoro: L("Pomodoro")
        case .events: L("Events")
        }
    }

    static func normalized(_ stored: [String]) -> [Self] {
        var seen = Set<Self>()
        return (stored.compactMap(Self.init(rawValue:)) + allCases).filter { seen.insert($0).inserted }
    }
}

enum PanelPreset: String, CaseIterable {
    case minimal, office, personal

    var title: String {
        switch self {
        case .minimal: L("Minimal")
        case .office: L("Office")
        case .personal: L("Personal")
        }
    }
}

struct MenuBarPreferences: Codable, Equatable {
    var tokens: [DisplayTokenPreference]
    var separator: String
    var textStyle: MenuBarTextStyle = .default
    var showLunarInMenuBar: Bool
    var activeRegionIDs: [String]
    var enabledHolidayIDs: [String]
    var weekStart: WeekStart
    var highlightWeekends: Bool
    var compactPopover = false
    var fixedSixWeeks = false
    var showDayMarkers = true
    var showGridLunar = true
    var showEvents: Bool
    var showCalendarEvents: Bool
    var enabledCalendarIDs: [String]
    var showReminders: Bool
    var enabledReminderCalendarIDs: [String]
    var showAlmanac: Bool
    var showWeather: Bool
    var locationMode: LocationMode = .automatic
    var manualLocation: WeatherLocation? = nil
    var weatherProvider: WeatherProvider = .openMeteo
    var qWeatherAPIHost: String = ""
    var qWeatherAPIKey: String = ""
    var showUpcomingIndicator: Bool
    var upcomingReminderMinutes: Int
    var showRemindersBoard: Bool = true
    var boardEnabledReminderCalendarIDs: [String] = []
    var boardGroupingMode: RemindersBoardGroupingMode = .date
    var boardShowCompleted: Bool = false
    /// Seconds a completed row stays visible; 0 hides immediately.
    /// Legacy data missing this key decodes to the default of 3.
    var boardCompletedRetentionSeconds: Int = 3
    var boardColorMode: RemindersBoardColorMode = .overdue
    var boardColorPreferences: BoardColorPreferences = .classic
    var boardColorPreset: BoardColorPreset = .classic
    var showUpcomingSection: Bool
    var upcomingDayLimit: Int
    var upcomingIncludeReminders: Bool
    var upcomingDefaultExpanded: Bool = true
    var upcomingEnabledCalendarIDs: [String]
    var upcomingEnabledReminderCalendarIDs: [String]
    var eventListMode: EventListMode = .day
    var upcomingDisplayStyle: UpcomingDisplayStyle = .compact
    var emphasizeEventStart = true
    var eventAlerts = EventAlertPreferences()
    var showMeetingCountdown: Bool {
        get { upcomingDisplayStyle == .title }
        set { upcomingDisplayStyle = newValue ? .title : .dots }
    }
    var hideMeetingTitles = false
    var panelOrder = PanelModule.allCases
    var showHolidayCountdown = false

    // The first selected region determines the user's work calendar.
    var workRegionID: String? { activeRegionIDs.first }

    mutating func apply(_ preset: PanelPreset) {
        let office = preset == .office
        showEvents = office
        showUpcomingSection = office
        showRemindersBoard = office
        showWeather = preset == .personal
        showAlmanac = preset == .personal
        panelOrder = office ? [.events, .pomodoro, .weather, .almanac] : PanelModule.allCases
        if office {
            showCalendarEvents = true
            showReminders = true
            showUpcomingIndicator = true
            eventListMode = .day
        }
    }

    var effectiveEventListMode: EventListMode? {
        switch eventListMode {
        case .day where showEvents:
            return .day
        case .overview where showUpcomingSection:
            return .overview
        default:
            if showEvents { return .day }
            if showUpcomingSection { return .overview }
            return nil
        }
    }

    var requiresSecondRefresh: Bool {
        tokens.contains { $0.token == .time && $0.isEnabled && $0.style == .full }
    }

    // WeatherService treats a nil location as permission to resolve a location automatically.
    var canFetchWeather: Bool {
        showWeather && (locationMode == .automatic || manualLocation != nil)
    }

    var hasEnabledEventSources: Bool {
        showCalendarEvents || showReminders
    }

    var needsCalendar: Bool {
        effectiveEventListMode == .overview || (effectiveEventListMode == .day && showCalendarEvents)
    }

    var needsReminders: Bool {
        switch effectiveEventListMode {
        case .day: showReminders
        case .overview: upcomingIncludeReminders
        case nil: false
        }
    }

    func emptyText(calendarAuthorized: Bool, remindersAuthorized: Bool) -> String {
        if (needsCalendar && !calendarAuthorized) || (needsReminders && !remindersAuthorized) {
            return L("No items in connected sources")
        }
        return effectiveEventListMode == .overview ? L("No Events") : eventListEmptyStateText
    }

    var eventsSummaryText: String {
        if !showEvents {
            return L("Events off")
        }

        if !hasEnabledEventSources {
            return L("No event sources enabled")
        }

        let calendarText = showCalendarEvents ? L("Cal on") : L("Cal off")
        let reminderText = showReminders ? L("Rem on") : L("Rem off")
        return "\(calendarText) / \(reminderText)"
    }

    var eventListEmptyStateText: String {
        hasEnabledEventSources ? L("No events today") : L("No event sources enabled")
    }

    static let `default` = defaultsForCurrentLocale()

    static func defaultsForCurrentLocale(
        locale: Locale = AppLocalization.locale
    ) -> MenuBarPreferences {
        let languageCode = locale.language.languageCode?.identifier ?? "en"
        let regionID = locale.region?.identifier ?? ""

        let (defaultRegions, defaultWeekStart): ([String], WeekStart)
        switch (languageCode, regionID) {
        case ("zh", _):
            defaultRegions = ["mainland-cn"]
            defaultWeekStart = .monday
        case ("en", "US"), ("en", "PR"), ("en", "UM"):
            defaultRegions = ["us"]
            defaultWeekStart = .sunday
        case ("en", "GB"), ("en", "UK"):
            defaultRegions = ["uk"]
            defaultWeekStart = .monday
        default:
            defaultRegions = []
            defaultWeekStart = .monday
        }

        let showLunar = languageCode == "zh"

        return MenuBarPreferences(
            tokens: [
                DisplayTokenPreference(token: .date, isEnabled: true, order: 0, style: .short),
                DisplayTokenPreference(token: .time, isEnabled: true, order: 1, style: .short),
                DisplayTokenPreference(token: .weekday, isEnabled: true, order: 2, style: .short),
                DisplayTokenPreference(token: .lunar, isEnabled: false, order: 3, style: .short),
                DisplayTokenPreference(token: .holiday, isEnabled: false, order: 4, style: .short),
                DisplayTokenPreference(token: .weather, isEnabled: false, order: 5, style: .weatherTemperature)
            ],
            separator: " ",
            textStyle: .default,
            showLunarInMenuBar: showLunar,
            activeRegionIDs: defaultRegions,
            enabledHolidayIDs: [],
            weekStart: defaultWeekStart,
            highlightWeekends: true,
            showEvents: true,
            showCalendarEvents: true,
            enabledCalendarIDs: [],
            showReminders: true,
            enabledReminderCalendarIDs: [],
            showAlmanac: false,
            showWeather: false,
            locationMode: .automatic,
            manualLocation: nil,
            weatherProvider: .openMeteo,
            qWeatherAPIHost: "",
            qWeatherAPIKey: "",
            showUpcomingIndicator: true,
            upcomingReminderMinutes: 15,
            showUpcomingSection: true,
            upcomingDayLimit: 90,
            upcomingIncludeReminders: true,
            upcomingDefaultExpanded: true,
            upcomingEnabledCalendarIDs: [],
            upcomingEnabledReminderCalendarIDs: []
        )
    }

    static let previewShort = MenuBarPreferences(
        tokens: [
            DisplayTokenPreference(token: .time, isEnabled: true, order: 0, style: .short),
            DisplayTokenPreference(token: .weekday, isEnabled: true, order: 1, style: .short),
            DisplayTokenPreference(token: .date, isEnabled: true, order: 2, style: .numeric)
        ],
        separator: " ",
        textStyle: .default,
        showLunarInMenuBar: false,
        activeRegionIDs: ["mainland-cn"],
        enabledHolidayIDs: [],
        weekStart: .monday,
        highlightWeekends: true,
        showEvents: true,
        showCalendarEvents: true,
        enabledCalendarIDs: [],
        showReminders: true,
        enabledReminderCalendarIDs: [],
        showAlmanac: false,
        showWeather: false,
        locationMode: .automatic,
        manualLocation: nil,
        weatherProvider: .openMeteo,
        qWeatherAPIHost: "",
        qWeatherAPIKey: "",
        showUpcomingIndicator: true,
        upcomingReminderMinutes: 15,
        showUpcomingSection: true,
        upcomingDayLimit: 90,
        upcomingIncludeReminders: true,
        upcomingDefaultExpanded: true,
        upcomingEnabledCalendarIDs: [],
        upcomingEnabledReminderCalendarIDs: []
    )
}

extension MenuBarPreferences {
    private enum CodingKeys: String, CodingKey {
        case tokens
        case separator
        case textStyle
        case showLunarInMenuBar
        case activeRegionIDs
        case enabledHolidayIDs
        case weekStart
        case highlightWeekends
        case compactPopover
        case fixedSixWeeks
        case showDayMarkers
        case showGridLunar
        case showEvents
        case showCalendarEvents
        case enabledCalendarIDs
        case showReminders
        case enabledReminderCalendarIDs
        case showAlmanac
        case showWeather
        case locationMode
        case manualLocation
        case weatherProvider
        case qWeatherAPIHost
        case qWeatherAPIKey
        case showUpcomingIndicator
        case upcomingReminderMinutes
        case showRemindersBoard
        case boardEnabledReminderCalendarIDs
        case boardGroupingMode
        case boardShowCompleted
        case boardCompletedRetentionSeconds
        case boardColorMode
        case boardColorPreferences
        case boardColorPreset
        case showUpcomingSection
        case upcomingDayLimit
        case upcomingIncludeReminders
        case upcomingDefaultExpanded
        case upcomingEnabledCalendarIDs
        case upcomingEnabledReminderCalendarIDs
        case eventListMode
        case upcomingDisplayStyle
        case emphasizeEventStart
        case eventAlerts
        case showMeetingCountdown
        case hideMeetingTitles
        case panelOrder
        case showHolidayCountdown
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let showEvents = try container.decode(Bool.self, forKey: .showEvents)
        let decodedTokens = try container.decode([DisplayTokenPreference].self, forKey: .tokens)
        // Compact countdown is the new-install default. Preserve the old menu bar width on upgrade.
        let legacyCountdown = try container.decodeIfPresent(Bool.self, forKey: .showMeetingCountdown) ?? false
        let displayStyle = try? container.decode(UpcomingDisplayStyle.self, forKey: .upcomingDisplayStyle)

        self.init(
            tokens: Self.normalizedTokens(decodedTokens),
            separator: try container.decode(String.self, forKey: .separator),
            textStyle: try container.decodeIfPresent(MenuBarTextStyle.self, forKey: .textStyle) ?? .default,
            showLunarInMenuBar: try container.decode(Bool.self, forKey: .showLunarInMenuBar),
            activeRegionIDs: try container.decode([String].self, forKey: .activeRegionIDs),
            enabledHolidayIDs: try container.decode([String].self, forKey: .enabledHolidayIDs),
            weekStart: try container.decode(WeekStart.self, forKey: .weekStart),
            highlightWeekends: try container.decodeIfPresent(Bool.self, forKey: .highlightWeekends) ?? true,
            compactPopover: try container.decodeIfPresent(Bool.self, forKey: .compactPopover) ?? false,
            fixedSixWeeks: try container.decodeIfPresent(Bool.self, forKey: .fixedSixWeeks) ?? false,
            showDayMarkers: try container.decodeIfPresent(Bool.self, forKey: .showDayMarkers) ?? true,
            showGridLunar: try container.decodeIfPresent(Bool.self, forKey: .showGridLunar) ?? true,
            showEvents: showEvents,
            showCalendarEvents: try container.decodeIfPresent(Bool.self, forKey: .showCalendarEvents) ?? showEvents,
            enabledCalendarIDs: try container.decode([String].self, forKey: .enabledCalendarIDs),
            showReminders: try container.decode(Bool.self, forKey: .showReminders),
            enabledReminderCalendarIDs: try container.decode([String].self, forKey: .enabledReminderCalendarIDs),
            showAlmanac: try container.decodeIfPresent(Bool.self, forKey: .showAlmanac) ?? false,
            showWeather: try container.decodeIfPresent(Bool.self, forKey: .showWeather) ?? false,
            locationMode: try container.decodeIfPresent(LocationMode.self, forKey: .locationMode) ?? .automatic,
            manualLocation: try container.decodeIfPresent(WeatherLocation.self, forKey: .manualLocation),
            weatherProvider: try container.decodeIfPresent(WeatherProvider.self, forKey: .weatherProvider) ?? .openMeteo,
            qWeatherAPIHost: try container.decodeIfPresent(String.self, forKey: .qWeatherAPIHost) ?? "",
            qWeatherAPIKey: try container.decodeIfPresent(String.self, forKey: .qWeatherAPIKey) ?? "",
            showUpcomingIndicator: try container.decodeIfPresent(Bool.self, forKey: .showUpcomingIndicator) ?? true,
            upcomingReminderMinutes: try container.decodeIfPresent(Int.self, forKey: .upcomingReminderMinutes) ?? 15,
            showRemindersBoard: try container.decodeIfPresent(Bool.self, forKey: .showRemindersBoard) ?? true,
            boardEnabledReminderCalendarIDs: try container.decodeIfPresent(
                [String].self,
                forKey: .boardEnabledReminderCalendarIDs
            ) ?? [],
            boardGroupingMode: try container.decodeIfPresent(
                RemindersBoardGroupingMode.self,
                forKey: .boardGroupingMode
            ) ?? .date,
            boardShowCompleted: try container.decodeIfPresent(Bool.self, forKey: .boardShowCompleted) ?? false,
            boardCompletedRetentionSeconds: try container.decodeIfPresent(
                Int.self,
                forKey: .boardCompletedRetentionSeconds
            ) ?? 3,
            boardColorMode: try container.decodeIfPresent(
                RemindersBoardColorMode.self,
                forKey: .boardColorMode
            ) ?? .overdue,
            boardColorPreferences: try container.decodeIfPresent(
                BoardColorPreferences.self,
                forKey: .boardColorPreferences
            ) ?? .classic,
            boardColorPreset: try container.decodeIfPresent(
                BoardColorPreset.self,
                forKey: .boardColorPreset
            ) ?? .classic,
            showUpcomingSection: try container.decodeIfPresent(Bool.self, forKey: .showUpcomingSection) ?? true,
            upcomingDayLimit: try container.decodeIfPresent(Int.self, forKey: .upcomingDayLimit) ?? 90,
            // decodeIfPresent, not a plain default: stored explicit false must
            // survive the default flip to true, only missing keys take true
            upcomingIncludeReminders: try container.decodeIfPresent(Bool.self, forKey: .upcomingIncludeReminders) ?? true,
            upcomingDefaultExpanded: try container.decodeIfPresent(Bool.self, forKey: .upcomingDefaultExpanded) ?? true,
            upcomingEnabledCalendarIDs: try container.decodeIfPresent([String].self, forKey: .upcomingEnabledCalendarIDs) ?? [],
            upcomingEnabledReminderCalendarIDs: try container.decodeIfPresent([String].self, forKey: .upcomingEnabledReminderCalendarIDs) ?? [],
            eventListMode: EventListMode(
                rawValue: try container.decodeIfPresent(String.self, forKey: .eventListMode) ?? ""
            ) ?? .day,
            upcomingDisplayStyle: displayStyle ?? (legacyCountdown ? .title : .dots),
            emphasizeEventStart: try container.decodeIfPresent(Bool.self, forKey: .emphasizeEventStart) ?? true,
            eventAlerts: (try? container.decode(EventAlertPreferences.self, forKey: .eventAlerts)) ?? EventAlertPreferences(),
            hideMeetingTitles: try container.decodeIfPresent(Bool.self, forKey: .hideMeetingTitles) ?? false,
            panelOrder: PanelModule.normalized(try container.decodeIfPresent([String].self, forKey: .panelOrder) ?? []),
            showHolidayCountdown: try container.decodeIfPresent(Bool.self, forKey: .showHolidayCountdown) ?? false
        )
    }

    private static func normalizedTokens(_ tokens: [DisplayTokenPreference]) -> [DisplayTokenPreference] {
        var normalized = tokens
        let defaultTokens = MenuBarPreferences.default.tokens
        var nextOrder = (normalized.map(\.order).max() ?? -1) + 1

        for defaultToken in defaultTokens where !normalized.contains(where: { $0.token == defaultToken.token }) {
            normalized.append(
                DisplayTokenPreference(
                    token: defaultToken.token,
                    isEnabled: defaultToken.isEnabled,
                    order: nextOrder,
                    style: defaultToken.style
                )
            )
            nextOrder += 1
        }

        return normalized
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(tokens, forKey: .tokens)
        try container.encode(separator, forKey: .separator)
        try container.encode(textStyle, forKey: .textStyle)
        try container.encode(showLunarInMenuBar, forKey: .showLunarInMenuBar)
        try container.encode(activeRegionIDs, forKey: .activeRegionIDs)
        try container.encode(enabledHolidayIDs, forKey: .enabledHolidayIDs)
        try container.encode(weekStart, forKey: .weekStart)
        try container.encode(highlightWeekends, forKey: .highlightWeekends)
        try container.encode(compactPopover, forKey: .compactPopover)
        try container.encode(fixedSixWeeks, forKey: .fixedSixWeeks)
        try container.encode(showDayMarkers, forKey: .showDayMarkers)
        try container.encode(showGridLunar, forKey: .showGridLunar)
        try container.encode(showEvents, forKey: .showEvents)
        try container.encode(showCalendarEvents, forKey: .showCalendarEvents)
        try container.encode(enabledCalendarIDs, forKey: .enabledCalendarIDs)
        try container.encode(showReminders, forKey: .showReminders)
        try container.encode(enabledReminderCalendarIDs, forKey: .enabledReminderCalendarIDs)
        try container.encode(showAlmanac, forKey: .showAlmanac)
        try container.encode(showWeather, forKey: .showWeather)
        try container.encode(locationMode, forKey: .locationMode)
        try container.encodeIfPresent(manualLocation, forKey: .manualLocation)
        try container.encode(weatherProvider, forKey: .weatherProvider)
        try container.encode(qWeatherAPIHost, forKey: .qWeatherAPIHost)
        try container.encode(qWeatherAPIKey, forKey: .qWeatherAPIKey)
        try container.encode(showUpcomingIndicator, forKey: .showUpcomingIndicator)
        try container.encode(upcomingReminderMinutes, forKey: .upcomingReminderMinutes)
        try container.encode(showRemindersBoard, forKey: .showRemindersBoard)
        try container.encode(boardEnabledReminderCalendarIDs, forKey: .boardEnabledReminderCalendarIDs)
        try container.encode(boardGroupingMode, forKey: .boardGroupingMode)
        try container.encode(boardShowCompleted, forKey: .boardShowCompleted)
        try container.encode(
            boardCompletedRetentionSeconds,
            forKey: .boardCompletedRetentionSeconds
        )
        try container.encode(boardColorMode, forKey: .boardColorMode)
        try container.encode(boardColorPreferences, forKey: .boardColorPreferences)
        try container.encode(boardColorPreset, forKey: .boardColorPreset)
        try container.encode(showUpcomingSection, forKey: .showUpcomingSection)
        try container.encode(upcomingDayLimit, forKey: .upcomingDayLimit)
        try container.encode(upcomingIncludeReminders, forKey: .upcomingIncludeReminders)
        try container.encode(upcomingDefaultExpanded, forKey: .upcomingDefaultExpanded)
        try container.encode(upcomingEnabledCalendarIDs, forKey: .upcomingEnabledCalendarIDs)
        try container.encode(upcomingEnabledReminderCalendarIDs, forKey: .upcomingEnabledReminderCalendarIDs)
        try container.encode(eventListMode, forKey: .eventListMode)
        try container.encode(upcomingDisplayStyle, forKey: .upcomingDisplayStyle)
        try container.encode(emphasizeEventStart, forKey: .emphasizeEventStart)
        try container.encode(eventAlerts, forKey: .eventAlerts)
        try container.encode(showMeetingCountdown, forKey: .showMeetingCountdown)
        try container.encode(hideMeetingTitles, forKey: .hideMeetingTitles)
        try container.encode(panelOrder, forKey: .panelOrder)
        try container.encode(showHolidayCountdown, forKey: .showHolidayCountdown)
    }
}
