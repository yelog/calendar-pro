import SwiftUI
import XCTest
@testable import CalendarPro

@MainActor
final class WeatherCalendarModelTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 16))!
    }

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
    }

    private func forecast(_ offset: Int) -> WeatherDescriptor {
        WeatherDescriptor(
            locationName: "深圳", temperatureText: "13° / 7°", apparentTemperature: nil,
            forecastDate: day(offset), weatherCode: 0, isDaytime: true, isCurrentConditions: false,
            precipitation: 0, minTemperature: 7, maxTemperature: 13
        )
    }

    private func model(provider: WeatherProviderConfiguration = .openMeteo) -> WeatherCalendarModel {
        let model = WeatherCalendarModel()
        let current = WeatherDescriptor(
            locationName: "深圳", temperatureText: "11°", apparentTemperature: 7,
            forecastDate: nil, weatherCode: 3, isDaytime: true, isCurrentConditions: true
        )
        model.select(now, calendar: calendar)
        model.refresh(
            now: now, calendar: calendar, location: nil, provider: provider,
            sample: WeatherForecastOverview(current: current, dailyForecasts: [forecast(0), forecast(1)], history: [forecast(-1)])
        )
        return model
    }

    func testSelectionUsesCurrentTodayAndDailyForecastAcrossYearBoundary() {
        let model = model()
        XCTAssertEqual(model.selectedWeather?.temperatureText, "11°")
        XCTAssertEqual(model.weatherByDay[day(0)]?.temperatureRangeText, "7°–13°")
        model.hoveredDate = day(1)
        XCTAssertEqual(model.selectedDate, day(0))
        model.select(day(1).addingTimeInterval(7200), calendar: calendar)
        XCTAssertEqual(model.selectedWeather, forecast(1))
        model.select(day(2), calendar: calendar)
        XCTAssertNil(model.selectedWeather)
        XCTAssertTrue(model.overview.hasContent)
        model.select(day(-1), calendar: calendar)
        XCTAssertEqual(model.selectedWeather, forecast(-1))
        XCTAssertNil(model.weatherByDay[day(-1)])
        XCTAssertFalse(model.needsRefresh(at: now))
    }

    func testEventCountsDistinguishUnavailableAndZeroAndExcludeReminders() {
        let model = model()
        XCTAssertNil(model.eventCounts)
        model.setEventCounts(from: [
            day(-1): CalendarDayActivity(eventCount: 5, reminderCount: 0),
            day(0): CalendarDayActivity(eventCount: 2, reminderCount: 3)
        ])
        XCTAssertEqual(model.eventCounts, [day(0): 2, day(1): 0])
        model.hoveredDate = day(0)
        model.clear()
        XCTAssertNil(model.hoveredDate)
        XCTAssertNil(model.eventCounts)
        XCTAssertNil(model.selectedWeather)
        XCTAssertTrue(model.weatherByDay.isEmpty)
    }

    func testSevenTimerUsesDailyRangeAndHidesDerivedProbabilities() {
        let model = model(provider: .sevenTimer)
        XCTAssertFalse(model.hasProviderPrecipitationProbability)
        XCTAssertEqual(model.selectedWeather, forecast(0))
    }

    func testRetryIsOfferedOnlyWhenTheEntireForecastIsUnavailable() {
        let model = model()
        model.select(day(20), calendar: calendar)
        XCTAssertFalse(model.canRetry)
        model.clear()
        XCTAssertFalse(model.canRetry)
        model.refresh(now: now, calendar: calendar, location: nil, provider: .openMeteo, sample: .empty)
        XCTAssertTrue(model.canRetry)
        model.clear()
        XCTAssertTrue(model.needsRefresh(at: now))
    }

    func testLongForecastWithEventCountsScrollsToSelectionWithoutHorizontalOverflow() async throws {
        let model = WeatherCalendarModel()
        let days = (0..<16).map { offset in
            let code = [0, 2, 3, 61][offset % 4]
            let low = 7 + offset % 6
            let high = low + 4 + offset % 5
            return WeatherDescriptor(
                locationName: "深圳", temperatureText: "\(high)° / \(low)°", apparentTemperature: nil,
                forecastDate: day(offset), weatherCode: code, isDaytime: true, isCurrentConditions: false,
                precipitation: code == 61 ? 0.3 : 0, windSpeed: 8, uvIndex: 3,
                minTemperature: Double(low), maxTemperature: Double(high)
            )
        }
        model.select(day(3), calendar: calendar)
        model.refresh(now: now, calendar: calendar, location: nil, provider: .openMeteo,
                      sample: WeatherForecastOverview(current: .empty, dailyForecasts: days, fetchedAt: now))
        model.setEventCounts(from: [
            day(0): CalendarDayActivity(eventCount: 2, reminderCount: 5),
            day(3): CalendarDayActivity(eventCount: 1, reminderCount: 0),
            day(5): CalendarDayActivity(eventCount: 12, reminderCount: 0)
        ])
        let view = WeatherDetailWindowView(
            model: model, onSelectDate: { _ in }, onClose: {}, onPreferredHeightChange: nil
        )
        .environment(\.calendar, calendar)
        .environment(\.colorScheme, .dark)
        let size = CGSize(width: WeatherDetailWindowSizing.width, height: 580)
        let panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        panel.contentViewController = host
        panel.setContentSize(size)
        let content = try XCTUnwrap(panel.contentView)
        content.layoutSubtreeIfNeeded()
        await Task.yield()
        content.layoutSubtreeIfNeeded()
        func scrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            for child in view.subviews {
                if let scroll = scrollView(in: child) { return scroll }
            }
            return nil
        }
        let scroll = try XCTUnwrap(scrollView(in: content))
        let document = try XCTUnwrap(scroll.documentView)
        XCTAssertEqual(scroll.contentSize.height, WeatherDetailWindowSizing.listHeight(dayCount: 10), accuracy: 1)
        XCTAssertEqual(document.bounds.height, WeatherDetailWindowSizing.rowHeight * 16, accuracy: 1)
        XCTAssertLessThanOrEqual(document.bounds.width, scroll.contentSize.width + 1)
        XCTAssertEqual(scroll.documentVisibleRect.minY, 0, accuracy: 1)
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let image = NSImage(size: size)
        image.addRepresentation(bitmap)
        let attachment = XCTAttachment(image: image)
        attachment.name = "weather-forecast-counts"
        attachment.lifetime = .keepAlways
        add(attachment)

        model.select(day(15), calendar: calendar)
        let deadline = ContinuousClock.now + .seconds(2)
        while scroll.documentVisibleRect.maxY < document.bounds.maxY - 1, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
            content.layoutSubtreeIfNeeded()
        }
        XCTAssertEqual(scroll.documentVisibleRect.maxY, document.bounds.maxY, accuracy: 1)
    }
}
