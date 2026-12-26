import Foundation
import Observation

/// The month grid, summary and floating panel share one forecast and selection.
/// Dates are keyed by the start of the day in the calendar displayed by the app.
@MainActor
@Observable
final class WeatherCalendarModel {
    private(set) var overview = WeatherForecastOverview.empty
    private(set) var weatherByDay: [Date: WeatherDescriptor] = [:]
    private(set) var selectedDate = Date()
    private(set) var today = Date()
    private(set) var isLoading = false
    var hoveredDate: Date?
    var eventCounts: [Date: Int]?

    @ObservationIgnored private var service = WeatherService(locationResolver: CoreLocationWeatherLocationResolver())
    @ObservationIgnored private var task: Task<Void, Never>?
    private var lastRefresh: Date?
    @ObservationIgnored private var timeZoneID: String?

    var providerName: String { service.providerConfiguration.weatherProvider.displayName }
    var hasProviderPrecipitationProbability: Bool { service.providerConfiguration != .sevenTimer }
    var canRetry: Bool { !isLoading && !overview.hasContent && lastRefresh != nil }

    var selectedWeather: WeatherDescriptor? {
        // 7Timer Civil Light has daily highs and lows only. Its synthesized
        // "current" temperature is the high, not an observation.
        if selectedDate == today, service.providerConfiguration != .sevenTimer, overview.current.hasContent {
            return overview.current
        }
        if selectedDate < today {
            return overview.history.first { $0.forecastDate == selectedDate && $0.hasContent }
        }
        return weatherByDay[selectedDate]
    }

    func select(_ date: Date, calendar: Calendar) {
        selectedDate = calendar.startOfDay(for: date)
    }

    func needsRefresh(at date: Date) -> Bool {
        guard !isLoading else { return false }
        guard let lastRefresh else { return true }
        return date.timeIntervalSince(lastRefresh) >= 15 * 60 || date < lastRefresh
    }

    func refresh(
        now: Date,
        calendar: Calendar,
        location: WeatherLocation?,
        provider: WeatherProviderConfiguration,
        sample: WeatherForecastOverview? = nil
    ) {
        let day = calendar.startOfDay(for: now)
        if service.manualLocation != location || service.providerConfiguration != provider {
            clear()
            service = WeatherService(
                manualLocation: location,
                providerConfiguration: provider,
                locationResolver: CoreLocationWeatherLocationResolver()
            )
        } else if today != day || timeZoneID != calendar.timeZone.identifier {
            clear()
        }

        guard needsRefresh(at: now) else { return }
        today = day
        timeZoneID = calendar.timeZone.identifier
        lastRefresh = now
        if let sample {
            apply(sample)
            return
        }

        isLoading = true
        task = Task { [weak self, service] in
            let result = await service.forecastOverview(days: .max, calendar: calendar)
            guard let self, !Task.isCancelled else { return }
            self.apply(result)
            self.isLoading = false
            self.task = nil
        }
    }

    func cancelLoad() {
        guard let task else { return }
        task.cancel()
        self.task = nil
        service.cancelInFlightSnapshot()
        isLoading = false
        lastRefresh = nil
    }

    func clear() {
        cancelLoad()
        lastRefresh = nil
        hoveredDate = nil
        eventCounts = nil
        apply(.empty)
    }

    private func apply(_ result: WeatherForecastOverview) {
        overview = result
        weatherByDay = result.dailyForecasts.reduce(into: [:]) { days, descriptor in
            guard let date = descriptor.forecastDate, descriptor.hasContent else { return }
            days[date] = descriptor
        }
    }

    func setEventCounts(from activities: [Date: CalendarDayActivity]) {
        // EventKit returns only occupied days. Missing days are zero only after a
        // successful, authorized range query. Never count reminders as events.
        eventCounts = Dictionary(uniqueKeysWithValues: weatherByDay.keys.map { ($0, activities[$0]?.eventCount ?? 0) })
    }
}
