import Combine
import Foundation

@MainActor
final class MenuBarViewModel: ObservableObject {
    private struct HolidayHintKey: Equatable {
        let day: Date
        let timeZoneID: String
        let regionID: String
        let holidaySetIDs: [String]
        let revision: Int
        let language: String
    }

    @Published private(set) var displayText: String = ""
    @Published private(set) var refreshGranularity: RefreshGranularity = .minute
    @Published private(set) var weatherDescriptor: WeatherDescriptor = .empty

    private let settingsStore: SettingsStore
    private let renderer: ClockRenderService
    private let registry: HolidayProviderRegistry
    private var weatherService: WeatherService
    private let localeProvider: () -> Locale
    private let calendarProvider: () -> Calendar
    private let timeZoneProvider: () -> TimeZone
    private let timeRefreshCoordinator: TimeRefreshCoordinator

    private var settingsCancellable: AnyCancellable?
    private var timeCancellable: AnyCancellable?
    private var localeEventCancellable: AnyCancellable?
    private var weatherFetchTask: Task<Void, Never>?
    private var weatherNextRefreshDate: Date = .distantPast
    private var weatherFailureCount = 0
    private var isRunning = false
    private var holidayHintCache: (key: HolidayHintKey, text: String?)?

    init(
        settingsStore: SettingsStore,
        renderer: ClockRenderService = ClockRenderService(),
        registry: HolidayProviderRegistry = .live,
        weatherService: WeatherService = WeatherService(locationResolver: CoreLocationWeatherLocationResolver()),
        now: @escaping () -> Date = Date.init,
        localeProvider: @escaping () -> Locale = { AppLocalization.locale },
        calendarProvider: (() -> Calendar)? = nil,
        timeZoneProvider: (() -> TimeZone)? = nil,
        notificationCenter: NotificationCenter = .default,
        timeRefreshCoordinator: TimeRefreshCoordinator? = nil
    ) {
        self.settingsStore = settingsStore
        self.renderer = renderer
        self.registry = registry
        self.weatherService = weatherService
        self.localeProvider = localeProvider
        let calendarProvider = calendarProvider ?? { settingsStore.displayCalendar }
        self.calendarProvider = calendarProvider
        self.timeZoneProvider = timeZoneProvider ?? { calendarProvider().timeZone }
        self.timeRefreshCoordinator = timeRefreshCoordinator ?? TimeRefreshCoordinator(
            now: now,
            calendarProvider: calendarProvider,
            notificationCenter: notificationCenter
        )

        settingsCancellable = Publishers.CombineLatest4(
            settingsStore.$menuBarPreferences,
            settingsStore.$holidayDataRevision,
            settingsStore.$appLanguage,
            settingsStore.$timeZoneIdentifier
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] preferences, _, _, _ in
            guard let self else { return }
            let updatedGranularity: RefreshGranularity = preferences.requiresSecondRefresh ? .second : .minute
            self.refreshGranularity = updatedGranularity
            self.timeRefreshCoordinator.setGranularity(updatedGranularity)
            self.timeRefreshCoordinator.refreshNow()
            self.render(at: self.timeRefreshCoordinator.currentDate, with: preferences)
        }

        localeEventCancellable = notificationCenter.publisher(for: NSLocale.currentLocaleDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.renderNow()
            }

        timeCancellable = self.timeRefreshCoordinator.$currentDate
            .sink { [weak self] currentDate in
                self?.render(at: currentDate)
            }

        refreshGranularity = settingsStore.menuBarPreferences.requiresSecondRefresh ? .second : .minute
        self.timeRefreshCoordinator.setGranularity(refreshGranularity)
        render(at: self.timeRefreshCoordinator.currentDate, with: settingsStore.menuBarPreferences)
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        timeRefreshCoordinator.setGranularity(refreshGranularity)
        timeRefreshCoordinator.start()
    }

    func stop() {
        isRunning = false
        cancelWeatherFetch()
        timeRefreshCoordinator.stop()
    }

    static func delayUntilNextMinuteBoundary(from date: Date, calendar: Calendar) -> TimeInterval {
        TimeRefreshCoordinator.delayUntilNextMinuteBoundary(from: date, calendar: calendar)
    }

    private func renderNow(with preferences: MenuBarPreferences? = nil) {
        render(at: timeRefreshCoordinator.currentDate, with: preferences)
    }

    private func render(at currentDate: Date, with preferences: MenuBarPreferences? = nil) {
        let prefs = preferences ?? settingsStore.menuBarPreferences
        let supplementalText: MenuBarSupplementalText

        if prefs.tokens.contains(where: { $0.isEnabled && ($0.token == .lunar || $0.token == .holiday) }) {
            let factory = CalendarDayFactory(calendar: calendarProvider(), registry: registry, now: { currentDate })
            let day = try? factory.makeDay(for: currentDate, displayedMonth: currentDate, preferences: prefs)
            supplementalText = MenuBarSupplementalText(
                lunarText: day?.lunarText,
                holidayText: day?.badges.first?.text
            )
        } else {
            supplementalText = .empty
        }

        let weatherText = Self.menuBarWeatherText(for: weatherDescriptor, preferences: prefs)

        let fullSupplemental = MenuBarSupplementalText(
            lunarText: supplementalText.lunarText,
            holidayText: supplementalText.holidayText,
            weatherText: weatherText
        )

        let baseText = renderer.render(
            now: currentDate,
            preferences: prefs,
            locale: localeProvider(),
            calendar: calendarProvider(),
            timeZone: timeZoneProvider(),
            supplementalText: fullSupplemental
        )
        displayText = [baseText, holidayHint(at: currentDate, preferences: prefs)]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: "  ")

        // A queued preference update may still describe the previous location mode.
        fetchWeatherIfNeeded(with: settingsStore.menuBarPreferences, currentDate: currentDate)
    }

    private func holidayHint(at now: Date, preferences: MenuBarPreferences) -> String? {
        guard preferences.showHolidayCountdown, let region = preferences.workRegionID else { return nil }
        let calendar = calendarProvider()
        let key = HolidayHintKey(
            day: calendar.startOfDay(for: now),
            timeZoneID: calendar.timeZone.identifier,
            regionID: region,
            holidaySetIDs: preferences.enabledHolidayIDs,
            revision: settingsStore.holidayDataRevision,
            language: AppLocalization.languageCode
        )
        // Cache even an empty week. The clock can tick every second.
        if let cached = holidayHintCache, cached.key == key { return cached.text }
        let hint = Self.holidayHintText(at: now, preferences: preferences, calendar: calendar, registry: registry)
        holidayHintCache = (key, hint)
        return hint
    }

    static func holidayHintText(
        at now: Date,
        preferences: MenuBarPreferences,
        calendar: Calendar,
        registry: HolidayProviderRegistry
    ) -> String? {
        guard preferences.showHolidayCountdown, let region = preferences.workRegionID else { return nil }
        let days = (0...7).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: now).map { calendar.startOfDay(for: $0) }
        }
        guard days.count == 8, let map = try? HolidayResolver(registry: registry, calendar: calendar).holidaysByDay(
            for: days,
            activeRegionIDs: [region],
            enabledHolidaySetIDs: preferences.enabledHolidayIDs
        ) else { return nil }

        if map[days[1]]?.contains(where: { $0.kind == .workingAdjustmentDay }) == true {
            return L("Make-up workday tomorrow")
        }
        for (offset, date) in days.enumerated() {
            guard let holiday = map[date]?.first(where: {
                $0.kind == .statutoryHoliday || $0.kind == .publicHoliday
            }) else { continue }
            guard offset != 0 else { return nil }
            let name = holiday.name.count <= 12 ? holiday.name : L("Holiday")
            return offset == 1 ? LF("%@ tomorrow", name) : LF("%@ in %d days", name, offset)
        }
        return nil
    }

    private func fetchWeatherIfNeeded(with prefs: MenuBarPreferences, currentDate: Date) {
        let weatherTokenEnabled = prefs.tokens.contains(where: { $0.token == .weather && $0.isEnabled })

        guard prefs.canFetchWeather && weatherTokenEnabled else {
            cancelWeatherFetch()
            weatherNextRefreshDate = .distantPast
            weatherFailureCount = 0
            if weatherDescriptor != .empty {
                weatherDescriptor = .empty
                renderNow()
            }
            return
        }

        let expectedLocation = prefs.locationMode == .manual ? prefs.manualLocation : nil
        let expectedProviderConfiguration = settingsStore.weatherProviderConfiguration(for: prefs)
        if weatherService.manualLocation != expectedLocation
            || weatherService.providerConfiguration != expectedProviderConfiguration {
            cancelWeatherFetch()
            weatherService = WeatherService(
                session: weatherService.session,
                now: weatherService.now,
                refreshInterval: weatherService.refreshInterval,
                manualLocation: expectedLocation,
                providerConfiguration: expectedProviderConfiguration,
                locationResolver: CoreLocationWeatherLocationResolver()
            )
            weatherNextRefreshDate = .distantPast
            weatherFailureCount = 0
            if weatherDescriptor != .empty {
                weatherDescriptor = .empty
                renderNow()
            }
        }

        guard weatherFetchTask == nil else { return }
        guard currentDate >= weatherNextRefreshDate else { return }

        let requestDate = currentDate
        let service = weatherService
        weatherFetchTask = Task {
            guard !Task.isCancelled else { return }
            let descriptor = await service.fetchCurrentWeather()
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled else { return }
                self.weatherFetchTask = nil
                let latestPrefs = self.settingsStore.menuBarPreferences
                let latestWeatherTokenEnabled = latestPrefs.tokens.contains(where: { $0.token == .weather && $0.isEnabled })
                guard latestPrefs.canFetchWeather && latestWeatherTokenEnabled else { return }
                guard self.weatherService.manualLocation == expectedLocation else { return }
                guard self.weatherService.providerConfiguration == expectedProviderConfiguration else { return }

                let baseDate = self.timeRefreshCoordinator.currentDate > requestDate
                    ? self.timeRefreshCoordinator.currentDate
                    : requestDate
                if descriptor.hasContent {
                    self.weatherFailureCount = 0
                    self.weatherNextRefreshDate = baseDate.addingTimeInterval(self.weatherService.refreshInterval)
                } else {
                    self.weatherFailureCount += 1
                    self.weatherNextRefreshDate = baseDate.addingTimeInterval(
                        Self.weatherRetryDelay(forFailureCount: self.weatherFailureCount)
                    )
                }

                let changed = self.weatherDescriptor != descriptor
                self.weatherDescriptor = descriptor
                if changed {
                    self.renderNow()
                }
            }
        }
    }

    private func cancelWeatherFetch() {
        weatherFetchTask?.cancel()
        weatherFetchTask = nil
        weatherService.cancelInFlightSnapshot()
    }

    static func menuBarWeatherText(for descriptor: WeatherDescriptor, preferences: MenuBarPreferences) -> String? {
        guard preferences.showWeather else { return nil }
        guard descriptor.hasContent else { return nil }
        guard let style = preferences.tokens.first(where: { $0.token == .weather && $0.isEnabled })?.style else {
            return nil
        }

        switch style {
        case .weatherConditionTemperature:
            return "\(descriptor.description) \(descriptor.temperatureText)"
        case .weatherTemperaturePM25:
            guard let pm25 = descriptor.pm25 else { return descriptor.temperatureText }
            return "\(descriptor.temperatureText) PM2.5 \(Int(pm25.rounded()))"
        case .weatherTemperatureAQI:
            guard let airQualityIndex = descriptor.airQualityIndex else { return descriptor.temperatureText }
            return "\(descriptor.temperatureText) AQI \(airQualityIndex)"
        case .weatherFeelsLike:
            guard let apparentTemperature = descriptor.apparentTemperature else { return descriptor.temperatureText }
            return "\(L("Feels like")) \(Int(apparentTemperature.rounded()))°"
        case .weatherTemperature, .short:
            return descriptor.temperatureText
        default:
            return descriptor.temperatureText
        }
    }

    private static func weatherRetryDelay(forFailureCount failureCount: Int) -> TimeInterval {
        switch failureCount {
        case ...1:
            return 60
        case 2:
            return 2 * 60
        default:
            return 5 * 60
        }
    }
}
