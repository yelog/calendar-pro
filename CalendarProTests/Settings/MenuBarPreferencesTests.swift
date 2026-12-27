import XCTest
@testable import CalendarPro

final class MenuBarPreferencesTests: XCTestCase {
    @MainActor
    func testDefaultPomodoroPreferencesAreDisabledWithCountdownStyle() {
        XCTAssertFalse(PomodoroPreferences.default.isEnabled)
        XCTAssertEqual(PomodoroPreferences.default.menuBarStyle, .countdown)
        XCTAssertTrue(PomodoroPreferences.default.reminders.notificationsEnabled)
        XCTAssertTrue(PomodoroPreferences.default.reminders.soundEnabled)
        XCTAssertFalse(PomodoroPreferences.default.autoStartNextFocus)
        XCTAssertEqual(PomodoroPreferences.default.preparationMinutes, 5)

        let suiteName = "MenuBarPreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(userDefaults: defaults, launchAtLoginController: MockLaunchAtLoginController())
        XCTAssertEqual(store.pomodoroPreferences, .default)
    }

    @MainActor
    func testPomodoroPreferencesPersistInSettingsStore() {
        let suiteName = "MenuBarPreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(userDefaults: defaults, launchAtLoginController: MockLaunchAtLoginController())
        store.setPomodoroEnabled(true)
        store.setPomodoroMenuBarStyle(.pie)
        store.setPomodoroNotificationsEnabled(false)
        store.setPomodoroSoundEnabled(false)
        store.setPomodoroDuration(12, for: .preparation)
        store.setPomodoroAutoStartNextFocus(true)

        let reloaded = SettingsStore(userDefaults: defaults, launchAtLoginController: MockLaunchAtLoginController())
        XCTAssertTrue(reloaded.pomodoroPreferences.isEnabled)
        XCTAssertEqual(reloaded.pomodoroPreferences.menuBarStyle, .pie)
        XCTAssertFalse(reloaded.pomodoroPreferences.reminders.notificationsEnabled)
        XCTAssertFalse(reloaded.pomodoroPreferences.reminders.soundEnabled)
        XCTAssertEqual(reloaded.pomodoroPreferences.preparationMinutes, 12)
        XCTAssertTrue(reloaded.pomodoroPreferences.autoStartNextFocus)
    }

    func testLegacyPomodoroPreferencesOnlyPreserveAutoStartForExistingUsers() throws {
        let encoded = try JSONEncoder().encode(PomodoroPreferences.default)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "autoStartNextFocus")
        object.removeValue(forKey: "preparationMinutes")
        func decode() throws -> PomodoroPreferences {
            try JSONDecoder().decode(PomodoroPreferences.self, from: JSONSerialization.data(withJSONObject: object))
        }

        XCTAssertFalse(try decode().autoStartNextFocus)
        object["isEnabled"] = true
        let migrated = try decode()
        XCTAssertTrue(migrated.autoStartNextFocus)
        XCTAssertEqual(migrated.preparationMinutes, 5)
        object["autoStartNextFocus"] = false
        object["preparationMinutes"] = 55
        var edited = try decode()
        XCTAssertFalse(edited.autoStartNextFocus)
        XCTAssertEqual(edited.preparationMinutes, 30)
        edited.setDuration(-1, for: .preparation)
        XCTAssertEqual(edited.preparationMinutes, 0)
    }

    func testDefaultShowEventsIsTrue() {
        let prefs = MenuBarPreferences.default
        XCTAssertTrue(prefs.showEvents)
    }

    func testDefaultShowCalendarEventsIsTrue() {
        let prefs = MenuBarPreferences.default
        XCTAssertTrue(prefs.showCalendarEvents)
    }

    func testDefaultTextStyleFollowsSystemMenuBarColor() {
        let prefs = MenuBarPreferences.default

        XCTAssertTrue(prefs.textStyle.isBold)
        XCTAssertNil(prefs.textStyle.foregroundColorHex)
        XCTAssertFalse(prefs.textStyle.usesFilledBackground)
        XCTAssertEqual(prefs.textStyle.backgroundColorHex, MenuBarTextStyle.defaultBackgroundColorHex)
    }

    func testDefaultEnabledCalendarIDsIsEmpty() {
        let prefs = MenuBarPreferences.default
        XCTAssertTrue(prefs.enabledCalendarIDs.isEmpty)
    }

    func testDefaultBoardCompletedRetentionSecondsIsThree() {
        let prefs = MenuBarPreferences.default
        XCTAssertEqual(prefs.boardCompletedRetentionSeconds, 3)
    }

    func testDefaultUpcomingSectionPreferences() {
        let prefs = MenuBarPreferences.default

        XCTAssertTrue(prefs.showUpcomingSection)
        XCTAssertEqual(prefs.upcomingDayLimit, 90)
        XCTAssertTrue(prefs.upcomingIncludeReminders)
        XCTAssertTrue(prefs.upcomingDefaultExpanded)
        XCTAssertTrue(prefs.upcomingEnabledCalendarIDs.isEmpty)
        XCTAssertTrue(prefs.upcomingEnabledReminderCalendarIDs.isEmpty)
    }

    func testEventAlertsAreOptInAndCompactCountdownIsTheNewInstallDefault() {
        let preferences = MenuBarPreferences.default
        XCTAssertTrue(preferences.showUpcomingIndicator)
        XCTAssertEqual(preferences.upcomingReminderMinutes, 15)
        XCTAssertEqual(preferences.upcomingDisplayStyle, .compact)
        XCTAssertTrue(preferences.emphasizeEventStart)
        XCTAssertFalse(preferences.eventAlerts.enabled)
        XCTAssertEqual(preferences.eventAlerts.minutesBefore, 5)
        XCTAssertFalse(preferences.eventAlerts.alsoAtStart)
        XCTAssertFalse(preferences.eventAlerts.soundEnabled)
        XCTAssertFalse(preferences.eventAlerts.meetingsOnly)
        XCTAssertTrue(preferences.eventAlerts.skipExistingAlarms)
    }

    func testLegacyCountdownMigratesWithoutEnablingNotifications() throws {
        let encoded = try JSONEncoder().encode(MenuBarPreferences.default)
        var stored = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        for key in ["upcomingDisplayStyle", "emphasizeEventStart", "eventAlerts", "showMeetingCountdown"] {
            stored.removeValue(forKey: key)
        }
        func decode() throws -> MenuBarPreferences {
            try JSONDecoder().decode(MenuBarPreferences.self, from: JSONSerialization.data(withJSONObject: stored))
        }

        XCTAssertEqual(try decode().upcomingDisplayStyle, .dots)
        stored["showMeetingCountdown"] = false
        XCTAssertEqual(try decode().upcomingDisplayStyle, .dots)
        stored["showMeetingCountdown"] = true
        let migrated = try decode()
        XCTAssertEqual(migrated.upcomingDisplayStyle, .title)
        XCTAssertFalse(migrated.eventAlerts.enabled)
        stored["upcomingDisplayStyle"] = "compact"
        XCTAssertEqual(try decode().upcomingDisplayStyle, .compact)
        stored["upcomingDisplayStyle"] = "future"
        XCTAssertEqual(try decode().upcomingDisplayStyle, .title)
    }

    func testIncompleteAlertPreferencesKeepSafeDefaultsAndOtherChoices() throws {
        let encoded = try JSONEncoder().encode(MenuBarPreferences.default)
        var stored = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        stored["hideMeetingTitles"] = true
        stored["eventAlerts"] = ["meetingsOnly": true, "minutesBefore": -5] as [String: Any]
        let decoded = try JSONDecoder().decode(MenuBarPreferences.self, from: JSONSerialization.data(withJSONObject: stored))
        XCTAssertTrue(decoded.hideMeetingTitles)
        XCTAssertTrue(decoded.eventAlerts.meetingsOnly)
        XCTAssertEqual(decoded.eventAlerts.minutesBefore, 5)
        XCTAssertFalse(decoded.eventAlerts.enabled)
        XCTAssertTrue(decoded.eventAlerts.skipExistingAlarms)
    }

    func testEventListModeUsesEnabledViewWithoutReplacingPreferredMode() {
        var preferences = MenuBarPreferences.default
        XCTAssertEqual(preferences.eventListMode, .day)
        XCTAssertEqual(preferences.effectiveEventListMode, .day)

        preferences.eventListMode = .overview
        XCTAssertEqual(preferences.effectiveEventListMode, .overview)

        preferences.showUpcomingSection = false
        XCTAssertEqual(preferences.effectiveEventListMode, .day)
        XCTAssertEqual(preferences.eventListMode, .overview)

        preferences.showEvents = false
        XCTAssertNil(preferences.effectiveEventListMode)

        preferences.showUpcomingSection = true
        preferences.eventListMode = .day
        XCTAssertEqual(preferences.effectiveEventListMode, .overview)

        preferences.showEvents = true
        XCTAssertEqual(preferences.effectiveEventListMode, .day)
    }

    func testEventListModeDecodesOldAndUnknownValuesAsDay() throws {
        let encoded = try JSONEncoder().encode(MenuBarPreferences.default)
        var stored = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        stored.removeValue(forKey: "eventListMode")
        let legacyData = try JSONSerialization.data(withJSONObject: stored)
        XCTAssertEqual(try JSONDecoder().decode(MenuBarPreferences.self, from: legacyData).eventListMode, .day)

        stored["eventListMode"] = "future-mode"
        let unknownData = try JSONSerialization.data(withJSONObject: stored)
        XCTAssertEqual(try JSONDecoder().decode(MenuBarPreferences.self, from: unknownData).eventListMode, .day)
    }

    func testLegacyDecodingDefaultsUpcomingSectionFields() throws {
        let legacyJSON = """
        {
          "tokens": [{ "token": "date", "isEnabled": true, "order": 0, "style": "short" }],
          "separator": " ",
          "showLunarInMenuBar": false,
          "activeRegionIDs": [],
          "enabledHolidayIDs": [],
          "weekStart": "monday",
          "showEvents": true,
          "enabledCalendarIDs": [],
          "showReminders": true,
          "enabledReminderCalendarIDs": []
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(MenuBarPreferences.self, from: legacyJSON)

        XCTAssertTrue(decoded.showUpcomingSection)
        XCTAssertEqual(decoded.eventListMode, .day)
        XCTAssertEqual(decoded.upcomingDayLimit, 90)
        XCTAssertTrue(decoded.upcomingIncludeReminders)
        XCTAssertTrue(decoded.upcomingDefaultExpanded)
        XCTAssertTrue(decoded.upcomingEnabledCalendarIDs.isEmpty)
        XCTAssertTrue(decoded.upcomingEnabledReminderCalendarIDs.isEmpty)
    }

    func testDecodingPreservesExplicitUpcomingIncludeRemindersFalse() throws {
        // Stored explicit false survives the default flip to true
        let storedJSON = """
        {
          "tokens": [{ "token": "date", "isEnabled": true, "order": 0, "style": "short" }],
          "separator": " ",
          "showLunarInMenuBar": false,
          "activeRegionIDs": [],
          "enabledHolidayIDs": [],
          "weekStart": "monday",
          "showEvents": true,
          "enabledCalendarIDs": [],
          "showReminders": true,
          "enabledReminderCalendarIDs": [],
          "upcomingIncludeReminders": false
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(MenuBarPreferences.self, from: storedJSON)

        XCTAssertFalse(decoded.upcomingIncludeReminders)
    }

    func testCodableRoundTrip() throws {
        let prefs = MenuBarPreferences.default
        let data = try JSONEncoder().encode(prefs)
        let decoded = try JSONDecoder().decode(MenuBarPreferences.self, from: data)
        XCTAssertEqual(prefs, decoded)
    }

    func testCodableRoundTripPreservesChineseStyles() throws {
        var prefs = MenuBarPreferences.default
        if let dateIndex = prefs.tokens.firstIndex(where: { $0.token == .date }) {
            prefs.tokens[dateIndex].style = .chineseMonthDay
        }
        if let weekdayIndex = prefs.tokens.firstIndex(where: { $0.token == .weekday }) {
            prefs.tokens[weekdayIndex].style = .chineseWeekday
        }

        let data = try JSONEncoder().encode(prefs)
        let decoded = try JSONDecoder().decode(MenuBarPreferences.self, from: data)

        XCTAssertEqual(decoded.tokens.first(where: { $0.token == .date })?.style, .chineseMonthDay)
        XCTAssertEqual(decoded.tokens.first(where: { $0.token == .weekday })?.style, .chineseWeekday)
    }

    func testLegacyDecodingDefaultsShowCalendarEventsToShowEvents() throws {
        let legacyJSON = """
        {
          "tokens": [
            { "token": "date", "isEnabled": true, "order": 0, "style": "short" }
          ],
          "separator": " ",
          "showLunarInMenuBar": false,
          "activeRegionIDs": ["mainland-cn"],
          "enabledHolidayIDs": [],
          "weekStart": "monday",
          "showEvents": false,
          "enabledCalendarIDs": [],
          "showReminders": true,
          "enabledReminderCalendarIDs": []
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(MenuBarPreferences.self, from: legacyJSON)

        XCTAssertFalse(decoded.showEvents)
        XCTAssertFalse(decoded.showCalendarEvents)
        XCTAssertTrue(decoded.showReminders)
        XCTAssertEqual(decoded.textStyle, .default)
    }

    func testLegacyDecodingDefaultsBoardCompletedRetentionSecondsToThree() throws {
        let legacyJSON = """
        {
          "tokens": [
            { "token": "date", "isEnabled": true, "order": 0, "style": "short" }
          ],
          "separator": " ",
          "showLunarInMenuBar": false,
          "activeRegionIDs": ["mainland-cn"],
          "enabledHolidayIDs": [],
          "weekStart": "monday",
          "showEvents": true,
          "enabledCalendarIDs": [],
          "showReminders": true,
          "enabledReminderCalendarIDs": [],
          "showRemindersBoard": true,
          "boardShowCompleted": false
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(MenuBarPreferences.self, from: legacyJSON)

        XCTAssertEqual(decoded.boardCompletedRetentionSeconds, 3)
    }

    func testLegacyDecodingAddsMissingWeatherToken() throws {
        let legacyJSON = """
        {
          "tokens": [
            { "token": "date", "isEnabled": true, "order": 0, "style": "short" },
            { "token": "weekday", "isEnabled": true, "order": 1, "style": "short" },
            { "token": "time", "isEnabled": true, "order": 2, "style": "short" },
            { "token": "lunar", "isEnabled": false, "order": 3, "style": "short" },
            { "token": "holiday", "isEnabled": false, "order": 4, "style": "short" }
          ],
          "separator": " ",
          "showLunarInMenuBar": false,
          "activeRegionIDs": ["mainland-cn"],
          "enabledHolidayIDs": [],
          "weekStart": "monday",
          "showEvents": true,
          "enabledCalendarIDs": [],
          "showReminders": true,
          "enabledReminderCalendarIDs": []
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(MenuBarPreferences.self, from: legacyJSON)
        let weatherToken = decoded.tokens.first(where: { $0.token == .weather })

        XCTAssertEqual(weatherToken?.isEnabled, false)
        XCTAssertEqual(weatherToken?.order, 5)
        XCTAssertEqual(weatherToken?.style, .weatherTemperature)
    }

    func testEventsSummaryTextWhenModuleDisabled() {
        var prefs = MenuBarPreferences.default
        prefs.showEvents = false

        XCTAssertEqual(prefs.eventsSummaryText, "日程已关闭")
    }

    func testEventsSummaryTextWhenNoSourcesEnabled() {
        var prefs = MenuBarPreferences.default
        prefs.showCalendarEvents = false
        prefs.showReminders = false

        XCTAssertEqual(prefs.eventsSummaryText, "未启用任何日程来源")
        XCTAssertEqual(prefs.eventListEmptyStateText, "未启用任何日程来源")
    }

    func testDefaultLocationModeIsAutomatic() {
        let prefs = MenuBarPreferences.default
        XCTAssertEqual(prefs.locationMode, .automatic)
        XCTAssertNil(prefs.manualLocation)
        XCTAssertEqual(prefs.weatherProvider, .openMeteo)
        XCTAssertEqual(prefs.qWeatherAPIHost, "")
        XCTAssertEqual(prefs.qWeatherAPIKey, "")
    }

    func testWeatherRequestsWaitForCityInManualMode() {
        var prefs = MenuBarPreferences.default
        prefs.showWeather = true
        prefs.locationMode = .automatic
        XCTAssertTrue(prefs.canFetchWeather)

        prefs.locationMode = .manual
        XCTAssertFalse(prefs.canFetchWeather)
        prefs.manualLocation = WeatherLocation(latitude: 22.3, longitude: 114.2, name: "Hong Kong", country: "HK", admin1: nil)
        XCTAssertTrue(prefs.canFetchWeather)

        prefs.showWeather = false
        XCTAssertFalse(prefs.canFetchWeather)
        prefs.locationMode = .automatic
        XCTAssertFalse(prefs.canFetchWeather)
    }

    func testWeatherProviderDisplayNameUsesAppLanguage() {
        let originalLanguage = UserDefaults.standard.string(forKey: AppLocalization.appLanguageDefaultsKey)
        defer {
            if let originalLanguage {
                UserDefaults.standard.set(originalLanguage, forKey: AppLocalization.appLanguageDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: AppLocalization.appLanguageDefaultsKey)
            }
        }

        UserDefaults.standard.set(AppLanguage.simplifiedChinese.rawValue, forKey: AppLocalization.appLanguageDefaultsKey)
        XCTAssertEqual(WeatherProvider.openMeteo.displayName, "Open-Meteo")
        XCTAssertEqual(WeatherProvider.qWeather.displayName, "和风天气")
        XCTAssertEqual(WeatherProvider.wttrIn.displayName, "wttr.in")
        XCTAssertEqual(WeatherProvider.sevenTimer.displayName, "7Timer")

        UserDefaults.standard.set(AppLanguage.english.rawValue, forKey: AppLocalization.appLanguageDefaultsKey)
        XCTAssertEqual(WeatherProvider.openMeteo.displayName, "Open-Meteo")
        XCTAssertEqual(WeatherProvider.qWeather.displayName, "QWeather")
        XCTAssertEqual(WeatherProvider.wttrIn.displayName, "wttr.in")
        XCTAssertEqual(WeatherProvider.sevenTimer.displayName, "7Timer")
    }

    func testCodableRoundTripPreservesLocationMode() throws {
        var prefs = MenuBarPreferences.default
        prefs.locationMode = .manual
        prefs.manualLocation = WeatherLocation(latitude: 22.3, longitude: 114.2, name: "Hong Kong", country: "HK", admin1: nil)
        prefs.weatherProvider = .sevenTimer
        prefs.qWeatherAPIHost = "abc1234xyz.def.qweatherapi.com"
        prefs.qWeatherAPIKey = "test-key"
        prefs.tokens = [DisplayTokenPreference(token: .weather, isEnabled: true, order: 0, style: .weatherTemperatureAQI)]

        let data = try JSONEncoder().encode(prefs)
        let decoded = try JSONDecoder().decode(MenuBarPreferences.self, from: data)

        XCTAssertEqual(decoded.locationMode, .manual)
        XCTAssertEqual(decoded.manualLocation?.name, "Hong Kong")
        XCTAssertEqual(decoded.manualLocation?.latitude ?? .nan, 22.3, accuracy: 0.01)
        XCTAssertEqual(decoded.weatherProvider, .sevenTimer)
        XCTAssertEqual(decoded.qWeatherAPIHost, "abc1234xyz.def.qweatherapi.com")
        XCTAssertEqual(decoded.qWeatherAPIKey, "test-key")
        XCTAssertEqual(decoded.tokens.first?.style, .weatherTemperatureAQI)
    }

    func testLegacyDecodingDefaultsLocationModeToAutomatic() throws {
        let legacyJSON = """
        {
          "tokens": [{ "token": "date", "isEnabled": true, "order": 0, "style": "short" }],
          "separator": " ",
          "showLunarInMenuBar": false,
          "activeRegionIDs": [],
          "enabledHolidayIDs": [],
          "weekStart": "monday",
          "showEvents": true,
          "enabledCalendarIDs": [],
          "showReminders": true,
          "enabledReminderCalendarIDs": []
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(MenuBarPreferences.self, from: legacyJSON)

        XCTAssertEqual(decoded.locationMode, .automatic)
        XCTAssertNil(decoded.manualLocation)
        XCTAssertEqual(decoded.weatherProvider, .openMeteo)
        XCTAssertEqual(decoded.qWeatherAPIHost, "")
        XCTAssertEqual(decoded.qWeatherAPIKey, "")
    }

    func testAutomaticForegroundColorUsesContrastForFilledBackground() {
        XCTAssertEqual(
            MenuBarTextStyle.automaticForegroundColorHex(for: "#F2F4F7"),
            MenuBarTextStyle.defaultCustomForegroundColorHex
        )
        XCTAssertEqual(
            MenuBarTextStyle.automaticForegroundColorHex(for: "#1F2937"),
            "#FFFFFF"
        )
    }
}

private final class MockLaunchAtLoginController: LaunchAtLoginControlling {
    func status() -> LaunchAtLoginStatus { .enabled }
    func setEnabled(_ enabled: Bool) throws {}
}
