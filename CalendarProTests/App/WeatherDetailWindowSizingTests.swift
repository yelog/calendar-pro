import XCTest
@testable import CalendarPro

final class WeatherDetailWindowSizingTests: XCTestCase {
    func testForecastPanelIsNarrowerThanCompactCalendar() {
        let size = WeatherDetailWindowSizing.panelSize(for: CGSize(width: 280, height: 400), availableHeight: 720)

        XCTAssertEqual(size.width, 336)
        XCTAssertLessThan(size.width, PopoverSurfaceMetrics.calendarWidth(compact: true))
    }

    func testShortForecastUsesMeasuredHeightAndLongListStopsAtTenRows() {
        let size = WeatherDetailWindowSizing.panelSize(for: CGSize(width: 400, height: 270), availableHeight: 900)

        XCTAssertEqual(size.height, 270)
        XCTAssertEqual(WeatherDetailWindowSizing.listHeight(dayCount: 0), 0)
        XCTAssertEqual(WeatherDetailWindowSizing.listHeight(dayCount: 3), 114)
        XCTAssertEqual(WeatherDetailWindowSizing.listHeight(dayCount: 16), 380)
    }

    func testClampsForecastPanelToAvailableHeight() {
        let size = WeatherDetailWindowSizing.panelSize(for: CGSize(width: 400, height: 900), availableHeight: 480)

        XCTAssertEqual(size.height, 480)
    }

    func testTemperatureBarsUseCommonScaleAcrossFreezingPoint() throws {
        let scale = try XCTUnwrap(ForecastTemperatureScale(forecasts: [
            forecast(low: -5, high: 3), forecast(low: 0, high: 15), .empty
        ]))

        XCTAssertEqual(scale.fraction(-5), 0)
        XCTAssertEqual(scale.fraction(0), 0.25)
        XCTAssertEqual(scale.fraction(3), 0.4, accuracy: 0.001)
        XCTAssertEqual(scale.fraction(15), 1)
    }

    func testEqualTemperaturesCenterTheBarAndMissingReadingsHaveNoScale() throws {
        let scale = try XCTUnwrap(ForecastTemperatureScale(forecasts: [forecast(low: 10, high: 10)]))

        XCTAssertEqual(scale.fraction(10), 0.5)
        XCTAssertNil(ForecastTemperatureScale(forecasts: [.empty]))
    }

    private func forecast(low: Double, high: Double) -> WeatherDescriptor {
        WeatherDescriptor(
            locationName: "深圳",
            temperatureText: "\(high)° / \(low)°",
            apparentTemperature: nil,
            forecastDate: Date(timeIntervalSince1970: 0),
            weatherCode: 2,
            isDaytime: true,
            isCurrentConditions: false,
            minTemperature: low,
            maxTemperature: high
        )
    }
}
