import SwiftUI

/// Each day's low and high share the full forecast's scale, including across zero.
struct ForecastTemperatureScale {
    let limits: ClosedRange<Double>

    init?(forecasts: [WeatherDescriptor]) {
        guard let low = forecasts.compactMap(\.minTemperature).min(),
              let high = forecasts.compactMap(\.maxTemperature).max(),
              low <= high else { return nil }
        limits = low...high
    }

    func fraction(_ temperature: Double) -> CGFloat {
        let span = limits.upperBound - limits.lowerBound
        guard span > 0 else { return 0.5 }
        return min(max((temperature - limits.lowerBound) / span, 0), 1)
    }
}

struct WeatherDetailWindowView: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.colorScheme) private var colorScheme
    @State private var rowWidth: CGFloat?
    let model: WeatherCalendarModel
    let onSelectDate: (Date) -> Void
    let onClose: () -> Void
    let onPreferredHeightChange: ((CGFloat) -> Void)?

    private var forecasts: [WeatherDescriptor] { model.overview.dailyForecasts }
    private var listHeight: CGFloat { WeatherDetailWindowSizing.listHeight(dayCount: forecasts.count) }
    private var headerHeight: CGFloat { forecasts.isEmpty ? 28 : 58 }
    private var selectedDay: Date { model.selectedDate }
    private var location: String {
        let current = model.overview.current.locationName
        return current.isEmpty ? forecasts.first?.locationName ?? "" : current
    }

    var body: some View {
        if #available(macOS 15, *) {
            content.allowsWindowActivationEvents(true)
        } else {
            content
        }
    }

    private var content: some View {
        let fixedHeight = headerHeight + listHeight + 2 * PopoverSurfaceMetrics.outerPadding
        return VStack(alignment: .leading, spacing: 0) {
            header.frame(height: headerHeight, alignment: .topLeading)
            if !forecasts.isEmpty {
                forecastList
                    .frame(idealHeight: listHeight, maxHeight: listHeight, alignment: .top)
            }
            VStack(alignment: .leading, spacing: 12) {
                if !forecasts.isEmpty { Divider() }
                selection
                footer
            }
            .padding(.top, 6)
            .fixedSize(horizontal: false, vertical: true)
            // Measure outside the scroll area to avoid feeding a clipped list's height back into the panel.
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height + fixedHeight
            } action: { height in
                onPreferredHeightChange?(ceil(height))
            }
        }
        .calendarToolPanel()
        .frame(width: WeatherDetailWindowSizing.width)
        .onDisappear { model.hoveredDate = nil }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(forecasts.isEmpty ? L("Weather Details") : LF("%d-Day Forecast", forecasts.count))
                    .font(.system(size: 16, weight: .semibold))
                    .fixedSize()
                    .accessibilityIdentifier("weather-forecast-title")
                if !location.isEmpty {
                    Label(location, systemImage: "location.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(location)
                }
                Spacer(minLength: 0)
                PanelCloseButton(action: onClose)
                    .help(L("Close Weather Details"))
                    .accessibilityIdentifier("weather-detail-close")
            }
            if !forecasts.isEmpty {
                HStack(spacing: 0) {
                    Text(L("Date")).frame(width: Column.day, alignment: .leading)
                    Text(L("Weather")).frame(width: Column.weather)
                    Text(L("Precip.")).frame(width: Column.precipitation)
                    HStack(spacing: 0) {
                        Text(L("Forecast low"))
                        Spacer(minLength: 0)
                        Text(L("Forecast high"))
                    }
                    .padding(.horizontal, 4)
                    if model.eventCounts != nil {
                        Text(L("Events")).frame(width: Column.events)
                    }
                }
                .foregroundStyle(.secondary)
                .font(.system(size: 11))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, Column.inset)
                .frame(width: rowWidth)
                .frame(height: 29)
                Divider()
            }
        }
    }

    private var forecastList: some View {
        let scale = ForecastTemperatureScale(forecasts: forecasts)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(forecasts, id: \.forecastDate) { item in
                        if let day = item.forecastDate {
                            let selected = selectedDay == day
                            let description = rowDescription(item, day: day)
                            Button { onSelectDate(day) } label: {
                                forecastRow(item, day: day, scale: scale)
                                    .frame(height: WeatherDetailWindowSizing.rowHeight)
                                    .background { rowBackground(for: day, selected: selected) }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .onHover { inside in
                                if inside {
                                    model.hoveredDate = day
                                } else if model.hoveredDate == day {
                                    model.hoveredDate = nil
                                }
                            }
                            .help(description)
                            .accessibilityLabel(description)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityIdentifier("weather-forecast-\(calendarDateID(day, calendar: calendar))")
                            .id(day)
                        }
                    }
                }
                // macOS can reserve a gutter for a persistent scroll bar. Align
                // the headings to the actual rows in either scroll bar mode.
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
            }
            .task(id: selectedDay) {
                // Let AppKit size the viewport before deciding whether a row is
                // already visible. Avoid shifting the list under the pointer.
                await Task.yield()
                guard !Task.isCancelled else { return }
                proxy.scrollTo(selectedDay)
            }
        }
    }

    private enum Column {
        static let inset: CGFloat = 6
        static let day: CGFloat = 62
        static let weather: CGFloat = 48
        static let precipitation: CGFloat = 48
        static let events: CGFloat = 32
    }

    private func forecastRow(_ item: WeatherDescriptor, day: Date, scale: ForecastTemperatureScale?) -> some View {
        let isToday = day == model.today
        let weekday = day.formatted(dateStyle.weekday(.abbreviated))
        let displayDate = "\(calendar.component(.month, from: day))/\(calendar.component(.day, from: day))"
        let amount = precipitation(item)
        let wet = item.precipitation.map { $0 >= 0.05 } ?? ((probability(item) ?? 0) > 0)
        return HStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(isToday ? L("All Today") : weekday)
                    .fontWeight(.medium)
                    .foregroundStyle(day == selectedDay ? Color.accentColor : .primary)
                Text(displayDate)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .frame(width: Column.day, alignment: .leading)
            HStack(spacing: 3) {
                Image(systemName: item.iconSystemName)
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(WeatherVisualStyle(iconSystemName: item.iconSystemName).primary(for: colorScheme))
                if item.description.count <= 2 {
                    Text(item.description)
                }
            }
            .frame(width: Column.weather)
            Text(amount ?? "—")
                .font(.system(size: 11.5, weight: wet ? .semibold : .regular))
                .foregroundStyle(wet ? Color.accentColor : .secondary)
                .frame(width: Column.precipitation)
            if let low = item.minTemperature, let high = item.maxTemperature, let scale {
                HStack(spacing: 3) {
                    Text(temperature(low)).foregroundStyle(.secondary).frame(width: 24, alignment: .trailing)
                    temperatureBar(low: low, high: high, scale: scale)
                    Text(temperature(high)).fontWeight(.medium).frame(width: 24, alignment: .leading)
                }
            } else {
                Text(item.temperatureText).frame(maxWidth: .infinity)
            }
            if let counts = model.eventCounts {
                Text(counts[day].map(String.init) ?? "—")
                    .foregroundStyle(counts[day] == 0 ? Color.secondary : .primary)
                    .frame(width: Column.events)
            }
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .monospacedDigit()
        .padding(.horizontal, Column.inset)
    }

    private func temperatureBar(low: Double, high: Double, scale: ForecastTemperatureScale) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let left = scale.fraction(low) * width
            let right = scale.fraction(high) * width
            let length = max(right - left, 5)
            Capsule().fill(.primary.opacity(0.12))
            LinearGradient(colors: [.blue, .mint, .yellow, .orange], startPoint: .leading, endPoint: .trailing)
                .mask(alignment: .leading) {
                    Capsule()
                        .frame(width: length)
                        .offset(x: max(0, min(width - length, (left + right - length) / 2)))
                }
        }
        .frame(height: 5)
    }

    @ViewBuilder
    private func rowBackground(for day: Date, selected: Bool) -> some View {
        if selected {
            RoundedRectangle(cornerRadius: 7)
                .fill(Color.accentColor.opacity(0.16))
                .overlay(alignment: .leading) { Capsule().fill(Color.accentColor).frame(width: 2, height: 18) }
        } else if model.hoveredDate == day {
            RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.07))
        } else {
            Color.clear.overlay(alignment: .bottom) { Divider().padding(.horizontal, Column.inset).opacity(0.5) }
        }
    }

    private var dateStyle: Date.FormatStyle {
        Date.FormatStyle(locale: AppLocalization.locale, calendar: calendar, timeZone: calendar.timeZone)
    }

    private var selection: some View {
        let weather = model.selectedWeather
        let title = selectedDay.formatted(dateStyle.month(.abbreviated).day().weekday(.abbreviated))
        let past = selectedDay < model.today
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(title).fontWeight(.semibold).fixedSize()
                Text(selectionSummary(weather, past: past))
                    .foregroundStyle(.secondary)
                    .font(.system(size: 12))
                    .lineLimit(2)
            }
            .font(.system(size: 13))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("weather-selected-summary")
            if let weather {
                metricGrid(metrics(for: weather))
            }
        }
    }

    @ViewBuilder
    private func metricGrid(_ items: [Metric]) -> some View {
        if !items.isEmpty {
            let column = GridItem(.flexible(), spacing: 8, alignment: .leading)
            let columns = items.count == 4 && LocaleFeatureAvailability.isChineseLocale ? 4 : 3
            LazyVGrid(columns: Array(repeating: column, count: columns), alignment: .leading, spacing: 8) {
                ForEach(items, id: \.title) { metric in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(metric.title).font(.system(size: 11)).foregroundStyle(.secondary)
                        Text(metric.value).font(.system(size: 12, weight: .medium)).monospacedDigit()
                    }
                    .lineLimit(2)
                    .minimumScaleFactor(0.82)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Text(model.providerName)
            Spacer(minLength: 0)
            if let fetchedAt = model.overview.fetchedAt {
                Text(LF("Updated %@", fetchedAt.formatted(dateStyle.hour().minute())))
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }

    private func selectionSummary(_ weather: WeatherDescriptor?, past: Bool) -> String {
        guard let weather else { return past ? L("No historical weather") : L("No forecast for this day") }
        let summary = "\(weather.description) \(weather.temperatureRangeText ?? weather.temperatureText)"
        if weather.isCurrentConditions { return LF("Now %@", summary) }
        return "\(past ? L("Historical") : L("Daily forecast")) · \(summary)"
    }

    private func rowDescription(_ item: WeatherDescriptor, day: Date) -> String {
        var parts = [day.formatted(dateStyle.month().day().weekday()), item.description,
                     item.temperatureRangeText ?? item.temperatureText]
        if let amount = item.precipitationText {
            parts.append("\(L("Precipitation")) \(amount)")
        }
        if let probability = probability(item) {
            parts.append("\(L("Peak precip. chance")) \(probability)%")
        }
        if let count = model.eventCounts?[day] {
            parts.append(LF("Events: %d", count))
        }
        return parts.joined(separator: ", ")
    }

    private func precipitation(_ item: WeatherDescriptor) -> String? {
        item.precipitationText ?? probability(item).map { "\($0)%" }
    }

    private func probability(_ item: WeatherDescriptor) -> Int? {
        model.hasProviderPrecipitationProbability ? item.precipitationProbability : nil
    }

    private func temperature(_ value: Double) -> String {
        "\(Int(value.rounded()))°"
    }

    private struct Metric {
        let title: String
        let value: String
    }

    private func metrics(for weather: WeatherDescriptor) -> [Metric] {
        var items: [Metric] = []
        if let value = weather.apparentTemperature {
            items.append(Metric(title: L("Feels like"), value: temperature(value)))
        }
        if let high = weather.maxTemperature,
           let yesterday = calendar.date(byAdding: .day, value: -1, to: selectedDay),
           let previous = model.weatherByDay[yesterday]?.maxTemperature {
            let delta = Int(high.rounded()) - Int(previous.rounded())
            items.append(Metric(title: L("High change"), value: delta == 0 ? "0°" : String(format: "%+d°", delta)))
        }
        if let speed = weather.windSpeed {
            let title = weather.isCurrentConditions ? L("Wind") : L("Max wind")
            let direction = windDirection(weather.windDirection)
            items.append(Metric(title: title, value: "\(Int(speed.rounded())) km/h\(direction)"))
        }
        if let humidity = weather.humidity {
            items.append(Metric(title: L("Humidity"), value: "\(humidity)%"))
        }
        if let uv = weather.uvIndex {
            items.append(Metric(title: L("UV"), value: String(format: "%.1f", uv)))
        }
        if let index = weather.airQualityIndex {
            items.append(Metric(title: L("AQI"), value: "\(index) \(airQualityLevelText(for: index))"))
        } else if let pm = weather.pm25 {
            items.append(Metric(title: "PM2.5", value: "\(Int(pm.rounded())) µg/m³"))
        }
        // The row already shows the daily amount. Keep the current or historical amount
        // here, and label a separate peak probability only when the provider supplies it.
        if weather.isCurrentConditions || selectedDay < model.today, let amount = weather.precipitationText {
            items.append(Metric(title: L("Precipitation"), value: amount))
        }
        if let probability = probability(weather) {
            items.append(Metric(title: L("Peak precip. chance"), value: "\(probability)%"))
        }
        if let cloud = weather.cloudCover {
            items.append(Metric(title: L("Cloud cover"), value: "\(cloud)%"))
        }
        return items
    }

    private func windDirection(_ degrees: Double?) -> String {
        guard let degrees else { return "" }
        let normalized = (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        let directions = [
            L("Wind Direction N"), L("Wind Direction NE"), L("Wind Direction E"), L("Wind Direction SE"),
            L("Wind Direction S"), L("Wind Direction SW"), L("Wind Direction W"), L("Wind Direction NW")
        ]
        return " " + directions[Int((normalized / 45).rounded()) % directions.count]
    }

    private func airQualityLevelText(for value: Int) -> String {
        switch value {
        case ...50: L("AQI Level Good")
        case 51...100: L("AQI Level Moderate")
        case 101...150: L("AQI Level Unhealthy Sensitive")
        case 151...200: L("AQI Level Unhealthy")
        case 201...300: L("AQI Level Very Unhealthy")
        default: L("AQI Level Hazardous")
        }
    }
}
