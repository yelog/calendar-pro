import Combine
import XCTest
@testable import CalendarPro

@MainActor
final class MenuBarViewModelTests: XCTestCase {
    func testWorkRegionHintPrioritizesTomorrowWorkdayAndHidesHolidayCountdownDuringBreaks() {
        var prefs = MenuBarPreferences.default
        prefs.activeRegionIDs = ["mainland-cn", "hong-kong"]
        prefs.showHolidayCountdown = true
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        func hint(_ date: String) -> String? {
            MenuBarViewModel.holidayHintText(
                at: ISO8601DateFormatter().date(from: "\(date)T00:30:00+08:00")!,
                preferences: prefs, calendar: calendar, registry: .default
            )
        }
        XCTAssertEqual(hint("2027-01-30"), L("Make-up workday tomorrow"))
        XCTAssertEqual(hint("2027-02-13"), L("Make-up workday tomorrow"))
        XCTAssertNil(hint("2027-02-07"))
        XCTAssertNil(hint("2027-09-07"))
        XCTAssertEqual(hint("2027-09-08"), LF("%@ in %d days", "中秋节", 7))
        XCTAssertEqual(hint("2026-12-31"), LF("%@ tomorrow", "元旦"))
        prefs.enabledHolidayIDs = [MainlandCNProvider.statutoryHolidaySetID]
        XCTAssertEqual(hint("2027-01-30"), LF("%@ in %d days", "春节", 6))
        prefs.enabledHolidayIDs = []
        prefs.activeRegionIDs.reverse()
        XCTAssertNil(hint("2027-09-08"))
        XCTAssertEqual(hint("2027-09-15"), LF("%@ tomorrow", L("Holiday")))
        prefs.showHolidayCountdown = false
        XCTAssertNil(hint("2027-09-15"))
    }

    func testHolidayHintCachesEmptyResultsAndRefreshesOnDateOrDataRevisionChange() {
        let store = makeStore(name: #function)
        store.setTimeZoneIdentifier("Asia/Shanghai")
        store.menuBarPreferences.activeRegionIDs = ["mainland-cn"]
        store.menuBarPreferences.showHolidayCountdown = true
        let source = CountingMainlandHolidayProvider()
        let date = MutableBox(ISO8601DateFormatter().date(from: "2027-09-07T23:59:58+08:00")!)
        let coordinator = TimeRefreshCoordinator(now: { date.value }, calendarProvider: { store.displayCalendar })
        let viewModel = MenuBarViewModel(
            settingsStore: store,
            registry: HolidayProviderRegistry(providers: [source]),
            timeRefreshCoordinator: coordinator
        )
        XCTAssertEqual(source.loadCount, 1)
        date.value.addTimeInterval(1)
        coordinator.refreshNow()
        XCTAssertEqual(source.loadCount, 1)
        date.value.addTimeInterval(1)
        coordinator.refreshNow()
        XCTAssertEqual(source.loadCount, 2)
        XCTAssertTrue(viewModel.displayText.hasSuffix(LF("%@ in %d days", "中秋节", 7)))
        store.noteHolidayDataUpdated()
        coordinator.refreshNow()
        XCTAssertEqual(source.loadCount, 3)
        store.setTimeZoneIdentifier("America/Los_Angeles")
        coordinator.refreshNow()
        XCTAssertEqual(source.loadCount, 4)
        XCTAssertFalse(viewModel.displayText.contains("中秋节"))
    }

    func testMenuBarSchedulerUsesMinuteGranularityByDefault() {
        let store = makeStore(name: #function)
        let viewModel = makeViewModel(store: store)

        XCTAssertEqual(viewModel.refreshGranularity, .minute)
    }

    func testMenuBarSchedulerUsesSecondGranularityWhenStyleIsFull() async {
        let store = makeStore(name: #function)
        let viewModel = makeViewModel(store: store)

        store.setTokenStyle(.full, for: .time)
        await Task.yield()

        XCTAssertEqual(viewModel.refreshGranularity, .second)
    }

    func testLocaleChangeNotificationRerendersDisplayText() async {
        let store = makeStore(name: #function)
        let notificationCenter = NotificationCenter()
        let localeBox = MutableBox(Locale(identifier: "en_US_POSIX"))
        let viewModel = MenuBarViewModel(
            settingsStore: store,
            registry: .default,
            now: { Date(timeIntervalSince1970: 0) },
            localeProvider: { localeBox.value },
            calendarProvider: { .gregorianMondayFirst },
            timeZoneProvider: { TimeZone(secondsFromGMT: 0)! },
            notificationCenter: notificationCenter
        )

        let initialText = viewModel.displayText
        localeBox.value = Locale(identifier: "zh_CN")
        notificationCenter.post(name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        await Task.yield()

        XCTAssertNotEqual(viewModel.displayText, initialText)
    }

    func testWeekdayPickerDistinguishesLocalizedAndFixedChineseStyles() throws {
        let store = makeStore(name: #function)
        store.setTimeZoneIdentifier("UTC")
        let calendar = store.displayCalendar
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 12)))
        let settingsView = MenuBarSettingsView(store: store)

        withAppLanguage(.simplifiedChinese) {
            let options = settingsView.stylePreviews(for: .weekday, at: monday, calendar: calendar, timeZone: calendar.timeZone)

            XCTAssertEqual(options.map(\.style), [.short, .full, .chineseWeekday])
            XCTAssertEqual(options.map(\.label), ["周一（随语言）", "星期一", "周一（固定）"])
        }
    }

    func testSettingsPreviewsMatchLiveMenuBarInBothAppLanguages() throws {
        let store = makeStore(name: #function)
        store.setTimeZoneIdentifier("UTC")
        store.menuBarPreferences.tokens = [
            DisplayTokenPreference(token: .weekday, isEnabled: true, order: 0, style: .full)
        ]
        store.pomodoroPreferences = .default
        let calendar = store.displayCalendar
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 12)))
        let settingsView = MenuBarSettingsView(store: store)
        let expectedWeekdays: [(AppLanguage, String)] = [(.simplifiedChinese, "星期一"), (.english, "Monday")]

        for (language, expectedWeekday) in expectedWeekdays {
            withAppLanguage(language) {
                let viewModel = MenuBarViewModel(settingsStore: store, registry: .default, now: { monday })
                let preview = settingsView.previewText(at: monday, calendar: calendar, timeZone: calendar.timeZone)
                let options = settingsView.stylePreviews(for: .weekday, at: monday, calendar: calendar, timeZone: calendar.timeZone)

                XCTAssertEqual(viewModel.displayText, expectedWeekday)
                XCTAssertEqual(preview, viewModel.displayText)
                XCTAssertEqual(options.first { $0.style == .full }?.label, viewModel.displayText)
            }
        }
    }

    func testLocaleChangeNotificationPostedOffMainThreadRerendersDisplayText() async {
        let store = makeStore(name: #function)
        let notificationCenter = NotificationCenter()
        let localeBox = MutableBox(Locale(identifier: "en_US_POSIX"))
        let viewModel = MenuBarViewModel(
            settingsStore: store,
            registry: .default,
            now: { Date(timeIntervalSince1970: 0) },
            localeProvider: { localeBox.value },
            calendarProvider: { .gregorianMondayFirst },
            timeZoneProvider: { TimeZone(secondsFromGMT: 0)! },
            notificationCenter: notificationCenter
        )

        let initialText = viewModel.displayText
        let rerendered = expectation(description: "display text rerendered after off-main locale change")
        var cancellable: AnyCancellable?
        cancellable = viewModel.$displayText
            .dropFirst()
            .sink { updatedText in
                if updatedText != initialText {
                    rerendered.fulfill()
                    cancellable?.cancel()
                }
            }

        localeBox.value = Locale(identifier: "zh_CN")
        DispatchQueue.global(qos: .userInitiated).async {
            notificationCenter.post(name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        }

        await fulfillment(of: [rerendered], timeout: 2.0)
        XCTAssertNotEqual(viewModel.displayText, initialText)
        cancellable?.cancel()
    }

    func testSystemClockChangeNotificationRerendersDisplayText() async {
        let store = makeStore(name: #function)
        let notificationCenter = NotificationCenter()
        let currentTime = MutableBox(Date(timeIntervalSince1970: 0))
        let viewModel = MenuBarViewModel(
            settingsStore: store,
            registry: .default,
            now: { currentTime.value },
            localeProvider: { Locale(identifier: "en_US_POSIX") },
            calendarProvider: { .gregorianMondayFirst },
            timeZoneProvider: { TimeZone(secondsFromGMT: 0)! },
            notificationCenter: notificationCenter
        )

        let initialText = viewModel.displayText
        currentTime.value = Date(timeIntervalSince1970: 60)
        notificationCenter.post(name: .NSSystemClockDidChange, object: nil)
        await Task.yield()

        XCTAssertNotEqual(viewModel.displayText, initialText)
    }

    func testDelayUntilNextMinuteBoundaryUsesRemainingSecondsInCurrentMinute() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 4, day: 5, hour: 11, minute: 28, second: 31))!

        let delay = MenuBarViewModel.delayUntilNextMinuteBoundary(from: date, calendar: calendar)

        XCTAssertEqual(delay, 29, accuracy: 0.001)
    }

    func testDelayUntilNextMinuteBoundaryAdvancesFullMinuteWhenAlreadyAligned() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 4, day: 5, hour: 11, minute: 28, second: 0))!

        let delay = MenuBarViewModel.delayUntilNextMinuteBoundary(from: date, calendar: calendar)

        XCTAssertEqual(delay, 60, accuracy: 0.001)
    }

    func testMenuBarWeatherTextUsesSelectedFormat() {
        var preferences = MenuBarPreferences.default
        preferences.showWeather = true
        preferences.tokens = [
            DisplayTokenPreference(token: .weather, isEnabled: true, order: 0, style: .weatherTemperaturePM25)
        ]

        let text = MenuBarViewModel.menuBarWeatherText(
            for: makeWeatherDescriptor(pm25: 18.4),
            preferences: preferences
        )

        XCTAssertEqual(text, "23° PM2.5 18")
    }

    func testMenuBarWeatherTextFallsBackToTemperatureWhenMetricMissing() {
        var preferences = MenuBarPreferences.default
        preferences.showWeather = true
        preferences.tokens = [
            DisplayTokenPreference(token: .weather, isEnabled: true, order: 0, style: .weatherTemperatureAQI)
        ]

        let text = MenuBarViewModel.menuBarWeatherText(
            for: makeWeatherDescriptor(airQualityIndex: nil),
            preferences: preferences
        )

        XCTAssertEqual(text, "23°")
    }

    func testMenuBarWeatherTextRequiresWeatherSwitchAndToken() {
        var preferences = MenuBarPreferences.default
        preferences.showWeather = false
        preferences.tokens = [
            DisplayTokenPreference(token: .weather, isEnabled: true, order: 0, style: .weatherConditionTemperature)
        ]

        XCTAssertNil(MenuBarViewModel.menuBarWeatherText(for: makeWeatherDescriptor(), preferences: preferences))

        preferences.showWeather = true
        preferences.tokens = [
            DisplayTokenPreference(token: .weather, isEnabled: false, order: 0, style: .weatherConditionTemperature)
        ]

        XCTAssertNil(MenuBarViewModel.menuBarWeatherText(for: makeWeatherDescriptor(), preferences: preferences))
    }

    private func withAppLanguage(_ language: AppLanguage, perform: () -> Void) {
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let originalArguments = defaults.volatileDomain(forName: domain)
        var arguments = originalArguments
        arguments[AppLocalization.appLanguageDefaultsKey] = language.rawValue
        defaults.setVolatileDomain(arguments, forName: domain)
        defer { defaults.setVolatileDomain(originalArguments, forName: domain) }

        perform()
    }

    private func makeStore(name: String) -> SettingsStore {
        let userDefaults = UserDefaults(suiteName: name)!
        userDefaults.removePersistentDomain(forName: name)
        return SettingsStore(userDefaults: userDefaults)
    }

    private func makeViewModel(store: SettingsStore) -> MenuBarViewModel {
        MenuBarViewModel(
            settingsStore: store,
            registry: .default,
            now: { Date(timeIntervalSince1970: 0) },
            localeProvider: { Locale(identifier: "en_US_POSIX") },
            calendarProvider: { .gregorianMondayFirst },
            timeZoneProvider: { TimeZone(secondsFromGMT: 0)! },
            notificationCenter: NotificationCenter()
        )
    }

    private func makeWeatherDescriptor(
        airQualityIndex: Int? = 42,
        pm25: Double? = 18.4
    ) -> WeatherDescriptor {
        WeatherDescriptor(
            locationName: "Beijing",
            temperatureText: "23°",
            apparentTemperature: 28,
            forecastDate: nil,
            weatherCode: 2,
            isDaytime: true,
            isCurrentConditions: true,
            airQualityIndex: airQualityIndex,
            pm25: pm25
        )
    }
}

private final class CountingMainlandHolidayProvider: HolidayProvider {
    private let provider = MainlandCNProvider()
    var descriptor: HolidayProviderDescriptor { provider.descriptor }
    private(set) var loadCount = 0

    func holidays(forYear year: Int) throws -> [HolidayOccurrence] {
        loadCount += 1
        return try provider.holidays(forYear: year)
    }

    func datasetAvailability(forYear year: Int) -> HolidayDatasetAvailability {
        provider.datasetAvailability(forYear: year)
    }
}

private final class MutableBox<Value> {
    var value: Value

    init(_ value: Value) {
        self.value = value
    }
}
