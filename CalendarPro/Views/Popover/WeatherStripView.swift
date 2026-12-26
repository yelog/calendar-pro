import SwiftUI

struct WeatherStripView: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.usesLiquidGlass) private var usesLiquidGlass
    @State private var isHovered = false

    let model: WeatherCalendarModel
    let isDetailPresented: Bool
    let onOpenDetails: () -> Void

    var body: some View {
        Button(action: onOpenDetails) {
            HStack(spacing: 6) {
                if model.isLoading && model.selectedWeather == nil {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 18)
                } else {
                    let symbol = model.selectedWeather?.iconSystemName ?? "cloud"
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(WeatherVisualStyle(iconSystemName: symbol).primary(for: colorScheme))
                        .frame(width: 18)
                }

                ViewThatFits(in: .horizontal) {
                    summary(compact: false)
                    summary(compact: true)
                }
                if isActionEnabled {
                    HStack(spacing: 4) {
                        Image(systemName: offersRetry ? "arrow.clockwise" : "sidebar.left")
                        Text(offersRetry ? L("Retry") : isDetailPresented ? L("Hide forecast") : L("Multi-day forecast"))
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .fixedSize()
                }
            }
            .font(.system(size: 12))
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, minHeight: 35, alignment: .leading)
            .background {
                if !usesLiquidGlass {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.accentColor.opacity(isHovered && isActionEnabled ? 0.14 : 0.07))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isActionEnabled)
        .themePopoverControl(interactive: isActionEnabled, in: .rect(cornerRadius: PopoverSurfaceMetrics.cornerRadius))
        .onHover { isHovered = $0 }
        .accessibilityLabel(Text(verbatim: summaryText))
        .accessibilityHint(Text(verbatim: actionHint))
        .accessibilityIdentifier("calendar-weather-strip")
        .help([summaryText, actionHint].filter { !$0.isEmpty }.joined(separator: "\n"))
    }

    private func summary(compact: Bool) -> some View {
        HStack(spacing: 5) {
            if !locationName.isEmpty {
                Text(verbatim: locationName)
            }
            Text(verbatim: condition)
                .fontWeight(.semibold)
                .layoutPriority(1)
            if let temperature {
                Text(verbatim: temperature)
                    .fontWeight(.semibold)
                    .fixedSize()
            }
            if let secondary = secondaryText(compact: compact) {
                Text(verbatim: secondary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            Spacer(minLength: 0)
        }
    }

    private var offersRetry: Bool { !isDetailPresented && model.canRetry }
    private var isActionEnabled: Bool { isDetailPresented || model.overview.hasContent || offersRetry }

    private var actionHint: String {
        guard isActionEnabled else { return "" }
        if offersRetry { return L("Retry") }
        return isDetailPresented ? L("Close Weather Details") : L("Open Weather Details")
    }

    private var locationName: String {
        model.selectedWeather?.locationName ?? model.overview.current.locationName
    }

    private var isHistorical: Bool {
        calendar.compare(model.selectedDate, to: model.today, toGranularity: .day) == .orderedAscending
    }

    private var condition: String {
        guard let weather = model.selectedWeather else {
            if model.isLoading { return "\(L("Weather")) \(L("Loading"))" }
            if model.canRetry { return L("Weather unavailable") }
            return isHistorical ? L("No historical weather") : L("No forecast for this day")
        }
        if isHistorical { return "\(L("Historical")) \(weather.description)" }
        return weather.isCurrentConditions ? LF("Now %@", weather.description) : weather.description
    }

    private var temperature: String? {
        guard let weather = model.selectedWeather else { return nil }
        return weather.temperatureRangeText ?? weather.temperatureText
    }

    private func secondaryText(compact: Bool) -> String? {
        guard let weather = model.selectedWeather else { return nil }
        if weather.isCurrentConditions {
            let today = model.overview.dailyForecasts.first { forecast in
                guard let date = forecast.forecastDate else { return false }
                return calendar.isDate(date, inSameDayAs: model.today)
            }
            return today?.temperatureRangeText.map { "\(L("Today Nav")) \($0)" }
        }
        guard let amount = weather.precipitation, amount >= 0.05,
              let text = weather.precipitationText else { return nil }
        if compact { return text }
        let label = isHistorical ? L("Precipitation") : L("Expected precipitation")
        return "\(label) \(text)"
    }

    private var summaryText: String {
        let date = model.selectedDate.formatted(Date.FormatStyle(
            date: .abbreviated, time: .omitted, locale: AppLocalization.locale,
            calendar: calendar, timeZone: calendar.timeZone
        ))
        return [date, locationName, condition, temperature, secondaryText(compact: false)]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}

struct WeatherVisualStyle {
    private enum Tone {
        case sunny
        case night
        case rainy
        case stormy
        case snowy
        case cloudy
        case neutral
    }

    private let tone: Tone

    init(iconSystemName: String) {
        if iconSystemName.contains("bolt") {
            tone = .stormy
        } else if iconSystemName.contains("snow") || iconSystemName.contains("sleet") {
            tone = .snowy
        } else if iconSystemName.contains("rain") || iconSystemName.contains("drizzle") || iconSystemName.contains("umbrella") {
            tone = .rainy
        } else if iconSystemName.contains("moon") {
            tone = .night
        } else if iconSystemName.contains("cloud") || iconSystemName.contains("fog") || iconSystemName.contains("smoke") {
            tone = .cloudy
        } else if iconSystemName.contains("sun") {
            tone = .sunny
        } else {
            tone = .neutral
        }
    }

    func primary(for colorScheme: ColorScheme) -> Color {
        switch tone {
        case .sunny:
            return colorScheme == .dark ? Color(red: 1.00, green: 0.80, blue: 0.30) : Color(red: 0.88, green: 0.46, blue: 0.05)
        case .night:
            return colorScheme == .dark ? Color(red: 0.74, green: 0.78, blue: 1.00) : Color(red: 0.34, green: 0.35, blue: 0.78)
        case .rainy:
            return colorScheme == .dark ? Color(red: 0.45, green: 0.78, blue: 1.00) : Color(red: 0.06, green: 0.48, blue: 0.82)
        case .stormy:
            return colorScheme == .dark ? Color(red: 0.84, green: 0.72, blue: 1.00) : Color(red: 0.47, green: 0.28, blue: 0.80)
        case .snowy:
            return colorScheme == .dark ? Color(red: 0.72, green: 0.92, blue: 1.00) : Color(red: 0.04, green: 0.58, blue: 0.76)
        case .cloudy:
            return colorScheme == .dark ? Color(red: 0.76, green: 0.84, blue: 0.94) : Color(red: 0.32, green: 0.46, blue: 0.62)
        case .neutral:
            return colorScheme == .dark ? Color.white.opacity(0.88) : Color.accentColor
        }
    }
}
