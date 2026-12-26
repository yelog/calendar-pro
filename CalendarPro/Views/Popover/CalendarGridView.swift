import SwiftUI

enum CalendarDayMarkerScale {
    static func width(for count: Int) -> CGFloat {
        switch count {
        case ...0: 0
        case 1: 4
        case 2...3: 7
        case 4...6: 10
        case 7...9: 13
        default: 16
        }
    }
}

enum CalendarGridPalette {
    static let events = color(light: 0x3374A8, dark: 0x80B4E4)
    static let reminders = color(light: 0x8751AC, dark: 0xCEABED)
    static let weekend = color(light: 0x9C545D, dark: 0xDB969D)
    static let holiday = color(light: 0xA12136, dark: 0xFFB3B8)
    static let adjacentFestival = color(light: 0xA04E59, dark: 0xD8969C)
    static let solarTerm = color(light: 0x0F6B5C, dark: 0x6FD3BA)
    static let adjacentSolarTerm = color(light: 0x326F66, dark: 0x77B0A0)
    static let workday = color(light: 0x874605, dark: 0xFFC47A)
    static let holidayFill = color(light: 0xFFF0F2, dark: 0x39282C)
    static let workdayFill = color(light: 0xFFF1DF, dark: 0x392F23)
    static let holidayLabel = color(light: 0xAC223D, dark: 0xFF929F)
    static let workdayLabel = color(light: 0x924708, dark: 0xFFC17E)
    static let today = color(light: 0x005DBD, dark: 0x77BEFF)
    static let selectionBorder = color(light: 0x1370D4, dark: 0x5AAAFF)
    static let selectionFill = color(light: 0xE3F0FF, dark: 0x213955)

    private static func color(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat(rgb >> 16) / 255,
                green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255,
                alpha: 1
            )
        })
    }
}

enum CalendarGridSubtitleStyle {
    case regular
    case festival
    case solarTerm

    init(day: CalendarDay, subtitle: String?) {
        guard let subtitle else {
            self = .regular
            return
        }
        if day.badges.contains(where: { $0.text == subtitle && $0.kind != .workingAdjustmentDay }) {
            self = .festival
        } else if subtitle == day.lunarText {
            switch day.lunarTextSemantic {
            case .regular: self = .regular
            case .festival: self = .festival
            case .solarTerm: self = .solarTerm
            }
        } else {
            self = .regular
        }
    }

    func visibleSubtitle(_ subtitle: String?, for day: CalendarDay, hasWeather: Bool) -> String? {
        guard let subtitle else { return nil }
        if self == .regular, subtitle == day.lunarText {
            if hasWeather { return nil }
            if subtitle.count > 3 { return String(subtitle.suffix(2)) }
        }
        return subtitle
    }

    fileprivate var fontWeight: Font.Weight {
        switch self {
        case .regular: .regular
        case .festival: .semibold
        case .solarTerm: .medium
        }
    }

    fileprivate func color(isDimmed: Bool, usesLiquidGlass: Bool) -> Color {
        switch self {
        case .regular: usesLiquidGlass ? .primary.opacity(0.76) : .secondary
        case .festival: isDimmed ? CalendarGridPalette.adjacentFestival : CalendarGridPalette.holiday
        case .solarTerm: isDimmed ? CalendarGridPalette.adjacentSolarTerm : CalendarGridPalette.solarTerm
        }
    }
}

struct CalendarDayHighlight {
    static let cornerRadius: CGFloat = 8

    enum SelectionStyle {
        case none, tinted, outline
    }

    static func selectionStyle(isSelected: Bool, hasWorkStatus: Bool) -> SelectionStyle {
        guard isSelected else { return .none }
        return hasWorkStatus ? .outline : .tinted
    }

    let status: CalendarDay.WorkStatus
    let joinsPrevious: Bool
    let joinsNext: Bool

    init?(days: [CalendarDay], index: Int) {
        guard let status = days[index].workStatus else { return nil }
        self.status = status
        // Only connect horizontal neighbors in this week, regardless of week start.
        joinsPrevious = status == .dayOff && index % 7 != 0 && days[index - 1].workStatus == .dayOff
        joinsNext = status == .dayOff && index % 7 != 6
            && index + 1 < days.count && days[index + 1].workStatus == .dayOff
    }

    var shape: UnevenRoundedRectangle {
        Self.shape(joinsPrevious: joinsPrevious, joinsNext: joinsNext)
    }

    static func shape(joinsPrevious: Bool, joinsNext: Bool) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: joinsPrevious ? 0 : Self.cornerRadius,
            bottomLeadingRadius: joinsPrevious ? 0 : Self.cornerRadius,
            bottomTrailingRadius: joinsNext ? 0 : Self.cornerRadius,
            topTrailingRadius: joinsNext ? 0 : Self.cornerRadius
        )
    }
}

struct CalendarGridView: View {
    let weekdaySymbols: [String]
    let month: CalendarMonthDisplay
    let highlightWeekends: Bool
    let weekendIndices: Set<Int>
    let onSelectDate: (Date) -> Void
    var dayActivities: [Date: CalendarDayActivity] = [:]
    let availableMarkers: CalendarDayMarkerVisibility
    let visibleMarkers: CalendarDayMarkerVisibility
    var showsActivityCounts = false
    var showLunar = true
    let onJumpToDate: (Date) -> Void
    var weatherByDay: [Date: WeatherDescriptor] = [:]
    var weatherHoverDate: Date?

    @Environment(\.calendar) private var calendar

    var body: some View {
        VStack(spacing: 6) {
            // A single click should select the day even when the reminder list is key.
            if #available(macOS 15, *) {
                grid.allowsWindowActivationEvents(true)
            } else {
                grid
            }
            ForEach(month.summaries, id: \.start) { summary in
                CalendarHolidaySummaryView(summary: summary, onJumpToDate: onJumpToDate)
            }
        }
    }

    private var grid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
        let markerColumns = visibleMarkers.columns(for: dayActivities)
        let showsLunar = showLunar && LocaleFeatureAvailability.showLunarFeatures
        let hoverDay = weatherHoverDate.map { calendar.startOfDay(for: $0) }
        // Keep day markers on one baseline, even when only some dates have a forecast.
        let markersBelowSubtitle = showsLunar || (!weatherByDay.isEmpty && month.days.contains {
            weatherByDay[calendar.startOfDay(for: $0.date)]?.hasContent == true
        })
        return LazyVGrid(columns: columns, spacing: 4) {
            ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { index, symbol in
                CalendarGridWeekday(symbol: symbol, highlighted: highlightWeekends && weekendIndices.contains(index))
            }
            ForEach(Array(month.days.enumerated()), id: \.element.id) { index, day in
                let dayStart = calendar.startOfDay(for: day.date)
                let weather = weatherByDay[dayStart]
                CalendarDayCellView(
                    day: day,
                    highlight: CalendarDayHighlight(days: month.days, index: index),
                    activity: dayActivities[dayStart] ?? .zero,
                    availableMarkers: availableMarkers,
                    visibleMarkers: markerColumns,
                    showsActivityCounts: showsActivityCounts && visibleMarkers != .none,
                    markersBelowSubtitle: markersBelowSubtitle,
                    subtitle: CalendarDayDisplayMetadata.gridSubtitle(for: day, showsLunar: showsLunar),
                    weather: weather?.hasContent == true ? weather : nil,
                    isForecastHovered: hoverDay == dayStart
                ) { onSelectDate(day.date) }
            }
        }
    }
}

func calendarDateID(_ date: Date, calendar: Calendar) -> String {
    var gregorian = Calendar(identifier: .gregorian)
    gregorian.timeZone = calendar.timeZone
    let c = gregorian.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}

private struct CalendarHolidaySummaryView: View {
    @Environment(\.calendar) private var calendar

    let summary: CalendarHolidaySummary
    let onJumpToDate: (Date) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                holiday.fixedSize()
                Spacer(minLength: 0)
                workdays.fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                holiday.fixedSize(horizontal: false, vertical: true)
                SummaryChipFlowLayout(horizontalSpacing: 12, verticalSpacing: 2) {
                    workdays
                }
            }
        }
        .font(.system(size: 12, weight: .medium))
        .monospacedDigit()
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var dateStyle: Date.FormatStyle {
        Date.FormatStyle(locale: AppLocalization.locale, calendar: calendar, timeZone: calendar.timeZone)
            .month(.defaultDigits).day()
    }

    private var holiday: some View {
        let start = summary.start.formatted(dateStyle)
        let range = summary.dayCount == 1 ? start : start + "–" + summary.end.formatted(dateStyle)
        return Button {
            onJumpToDate(summary.start)
        } label: {
            HStack(spacing: 6) {
                Text(summary.name)
                Text(range).fixedSize()
                Text(summary.dayCount == 1 ? L("Day off") : LF("%d days off", summary.dayCount)).fixedSize()
            }
            .foregroundStyle(CalendarGridPalette.holiday)
            .frame(minHeight: 22)
            .contentShape(Rectangle())
        }
        .help(L("Go to the first day of this break"))
        .accessibilityIdentifier("calendar-holiday-start-\(calendarDateID(summary.start, calendar: calendar))")
    }

    private var workdays: some View {
        ForEach(summary.workdays, id: \.self) { date in
            Button {
                onJumpToDate(date)
            } label: {
                HStack(spacing: 3) {
                    Text(date.formatted(dateStyle.weekday(.abbreviated)))
                    Text(L("Make-up day"))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(CalendarGridPalette.workday)
                .frame(minHeight: 22)
                .contentShape(Rectangle())
            }
            .help(L("Go to this make-up day outside the visible calendar"))
            .accessibilityIdentifier("calendar-holiday-workday-\(calendarDateID(date, calendar: calendar))")
        }
    }
}

struct CalendarDayMarkerSummaryView: View {
    let activity: CalendarDayActivity
    let availableMarkers: CalendarDayMarkerVisibility
    let visibleMarkers: CalendarDayMarkerVisibility
    let pinsMonthCounts: Bool
    let isLoading: Bool
    let onToggleVisibility: (CalendarDayMarkerVisibility) -> Void
    let onToggleCounts: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if availableMarkers.showsEvents {
                marker(
                    kind: .events,
                    title: L("Events"),
                    accessibilityTitle: L("Events"),
                    count: activity.eventCount,
                    color: CalendarGridPalette.events,
                    hint: visibleMarkers.showsEvents ? L("Hide event markers") : L("Show event markers"),
                    identifier: "calendar-day-marker-events-filter"
                )
            }
            if availableMarkers.showsReminders {
                marker(
                    kind: .reminders,
                    title: L("Reminders"),
                    accessibilityTitle: L("Incomplete reminders"),
                    count: activity.reminderCount,
                    color: CalendarGridPalette.reminders,
                    hint: visibleMarkers.showsReminders ? L("Hide reminder markers") : L("Show reminder markers"),
                    identifier: "calendar-day-marker-reminders-filter"
                )
            }
            Spacer(minLength: 2)
            countsButton
                .disabled(visibleMarkers == .none)
        }
        .frame(minHeight: 22)
    }

    private func marker(
        kind: CalendarDayMarkerVisibility,
        title: String,
        accessibilityTitle: String,
        count: Int,
        color: Color,
        hint: String,
        identifier: String
    ) -> some View {
        let isActive = visibleMarkers == .all || visibleMarkers == kind
        let spokenCount = isLoading ? L("Loading") : "\(count)"
        return Button {
            onToggleVisibility(kind)
        } label: {
            HStack(spacing: 4) {
                Group {
                    if isActive {
                        Capsule().fill(color)
                    } else {
                        Capsule().strokeBorder(.secondary, lineWidth: 1)
                    }
                }
                .frame(width: 12, height: 4)
                Text(title)
                Text(isLoading ? "—" : "\(count)")
                    .monospacedDigit()
            }
            .lineLimit(1)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(isActive ? Color.primary : Color.secondary)
            .padding(.horizontal, 4)
            .frame(minHeight: 22)
            .background(color.opacity(isActive ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(accessibilityTitle), \(spokenCount)")
        .accessibilityHint(hint)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier(identifier)
        .help(hint)
    }

    private var countsButton: some View {
        let hint = visibleMarkers == .none
            ? L("Turn on a marker to see month counts")
            : pinsMonthCounts
                ? L("Hide exact counts for the month")
                : L("Click to keep counts visible, or hold Option temporarily")
        return Button(action: onToggleCounts) {
            HStack(spacing: 3) {
                Text("⌥")
                    .font(.system(size: 10, weight: .semibold))
                Text(L("Month counts"))
                    .lineLimit(1)
            }
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(pinsMonthCounts ? Color.accentColor : Color.secondary)
            .padding(.horizontal, 6)
            .frame(minHeight: 22)
            .background(
                pinsMonthCounts ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            pinsMonthCounts
                ? L("Hide exact counts for the month")
                : L("Show exact counts for the month")
        )
        .accessibilityHint(hint)
        .accessibilityAddTraits(pinsMonthCounts ? .isSelected : [])
        .accessibilityIdentifier("calendar-day-marker-counts-toggle")
        .help(hint)
    }
}

struct CalendarGridWeekday: View {
    let symbol: String
    let highlighted: Bool

    var body: some View {
        Text(symbol)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(highlighted ? CalendarGridPalette.weekend : .secondary)
            .padding(.bottom, 3)
    }
}

private struct CalendarDayCellView: View {
    @Environment(\.calendar) private var calendar
    @State private var isHovered = false

    let day: CalendarDay
    let highlight: CalendarDayHighlight?
    let activity: CalendarDayActivity
    let availableMarkers: CalendarDayMarkerVisibility
    let visibleMarkers: CalendarDayMarkerVisibility
    let showsActivityCounts: Bool
    let markersBelowSubtitle: Bool
    let subtitle: String?
    let weather: WeatherDescriptor?
    let isForecastHovered: Bool
    let select: () -> Void

    var body: some View {
        let selection = CalendarDayHighlight.selectionStyle(isSelected: day.isSelected, hasWorkStatus: highlight != nil)
        let cell = RoundedRectangle(cornerRadius: CalendarDayHighlight.cornerRadius)
        VStack(spacing: 0) {
            CalendarGridDayNumber(
                day: day, badge: badge,
                badgeColor: highlight?.status == .dayOff ? CalendarGridPalette.holidayLabel : CalendarGridPalette.workdayLabel,
                numberOpacity: isAdjacentMonth && highlight != nil ? 0.75 : 1
            )
            .opacity(ordinaryContentOpacity)
            if !markersBelowSubtitle && !showsActivityCounts { marker.frame(height: 5) }
            Group {
                if showsActivityCounts {
                    DayActivityMarkerView(activity: activity, visibility: visibleMarkers, showsCounts: true)
                        .opacity(ordinaryContentOpacity)
                } else {
                    CalendarGridDaySubtitle(day: day, subtitle: subtitle, isDimmed: dimsOrdinaryContent, weather: weather)
                }
            }
            .padding(.horizontal, 2.5)
            .frame(maxWidth: .infinity)
            .frame(height: 13)
            if markersBelowSubtitle && !showsActivityCounts { marker.frame(height: 7) }
        }
        // Reserve the same space for the border on every day so selection never moves the content.
        .frame(height: 44, alignment: .top)
        .background {
            if let highlight {
                highlight.shape.fill(
                    highlight.status == .dayOff ? CalendarGridPalette.holidayFill : CalendarGridPalette.workdayFill
                )
            }
            if selection == .tinted {
                cell.fill(CalendarGridPalette.selectionFill)
            }
            if selection != .none {
                cell.strokeBorder(CalendarGridPalette.selectionBorder, lineWidth: 1.5)
            } else if isHovered || isForecastHovered {
                cell.fill(Color.primary.opacity(0.07))
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: select)
        .help(accessibilityText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(day.date.formatted(Date.FormatStyle(
            date: .complete, time: .omitted, locale: AppLocalization.locale, calendar: calendar, timeZone: calendar.timeZone
        ))))
        .accessibilityValue(Text(accessibilityText))
        .accessibilityAddTraits(day.isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { select() }
        .accessibilityIdentifier("calendar-day-\(calendarDateID(day.date, calendar: calendar))")
    }

    private var isAdjacentMonth: Bool {
        !day.isInDisplayedMonth && !day.isSelected && !day.isToday
    }

    private var dimsOrdinaryContent: Bool {
        isAdjacentMonth && highlight == nil
    }

    private var ordinaryContentOpacity: Double {
        dimsOrdinaryContent ? 0.55 : 1
    }

    private var marker: some View {
        DayActivityMarkerView(activity: activity, visibility: visibleMarkers, showsCounts: false)
            .opacity(0.78 * ordinaryContentOpacity)
    }

    private var badge: String? {
        switch highlight?.status {
        case .dayOff: L("OFF")
        case .adjustedWorkday: L("WRK")
        case nil: nil
        }
    }

    private var accessibilityText: String {
        var parts = [day.solarText]
        if let subtitle, !subtitle.isEmpty { parts.append(subtitle) }
        for badge in day.badges where badge.kind != .festival && badge.text != subtitle {
            parts.append(badge.text)
        }
        parts.append(contentsOf: day.supplementalBadges.map(\.text).filter { $0 != subtitle })
        if day.isToday { parts.append(L("Today Nav")) }
        if let badge { parts.append(badge) }
        if let weather {
            parts.append(contentsOf: [L("Weather"), weather.description, weather.temperatureRangeText ?? weather.temperatureText])
        }
        if !activity.isEmpty {
            if availableMarkers.showsEvents {
                parts.append(LF("Events: %d", activity.eventCount))
            }
            if availableMarkers.showsReminders {
                parts.append(LF("Incomplete reminders: %d", activity.reminderCount))
            }
        }
        return parts.joined(separator: ", ")
    }
}

struct CalendarGridDayNumber: View {
    let day: CalendarDay
    let badge: String?
    let badgeColor: Color
    var numberOpacity: Double = 1
    var month: Int?

    var body: some View {
        let text = month.map { "\($0)/\(day.solarText)" } ?? day.solarText
        let longLabel = (badge?.count ?? 0) > 1
        let reserveBadgeSpace = longLabel || (badge != nil && text.count > 1)
        let badgeWidth: CGFloat = longLabel ? 16 : 11
        return Text(text)
            .font(.system(size: 15, weight: day.isToday ? .bold : day.isSelected ? .semibold : .medium))
            .monospacedDigit()
            .fontWidth(longLabel ? .condensed : .standard)
            .foregroundStyle(day.isToday ? CalendarGridPalette.today : .primary)
            .opacity(numberOpacity)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .overlay(alignment: .leading) {
                if day.isToday {
                    Circle()
                        .fill(CalendarGridPalette.today)
                        .frame(width: 4, height: 4)
                        .offset(x: -6)
                }
            }
            .frame(maxWidth: .infinity)
            // Keep the dot and badge clear of the outline, even with a non-overlay scrollbar.
            .padding(.leading, reserveBadgeSpace ? 8.5 : 0)
            .padding(.trailing, reserveBadgeSpace ? badgeWidth + 3.5 : 0)
            .frame(height: 23)
            .overlay(alignment: .topTrailing) {
                if let badge {
                    Text(badge)
                        .font(.system(size: longLabel ? 9 : 11, weight: .semibold))
                        .fontWidth(longLabel ? .condensed : .standard)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .foregroundStyle(badgeColor)
                        .frame(width: badgeWidth, height: 13)
                        .padding(3)
                }
            }
    }
}

struct CalendarGridDaySubtitle: View {
    @Environment(\.usesLiquidGlass) private var usesLiquidGlass
    @Environment(\.colorScheme) private var colorScheme
    let day: CalendarDay
    let subtitle: String?
    let isDimmed: Bool
    var weather: WeatherDescriptor?

    var body: some View {
        let style = CalendarGridSubtitleStyle(day: day, subtitle: subtitle)
        if let text = style.visibleSubtitle(subtitle, for: day, hasWeather: weather != nil) {
            let label = Text(text)
                .font(.system(size: 11, weight: style.fontWeight))
                .fixedSize()
                .foregroundStyle(style.color(isDimmed: isDimmed, usesLiquidGlass: usesLiquidGlass))
                .opacity(style == .regular && isDimmed ? 0.55 : 1)
            // Prioritize a holiday or solar term. Long names remain available in the tooltip.
            ViewThatFits(in: .horizontal) {
                if let weather {
                    HStack(spacing: 2) {
                        weatherIcon(weather, size: 9)
                        label
                    }
                    .fixedSize()
                }
                label
                if let weather {
                    weatherIcon(weather, size: 11)
                } else {
                    Color.clear
                }
            }
        } else if let weather {
            weatherIcon(weather, size: 11)
        } else {
            Color.clear
        }
    }

    private func weatherIcon(_ weather: WeatherDescriptor, size: CGFloat) -> some View {
        Image(systemName: weather.iconSystemName)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(WeatherVisualStyle(iconSystemName: weather.iconSystemName).primary(for: colorScheme))
            .accessibilityHidden(true)
    }
}

private struct DayActivityMarkerView: View {
    let activity: CalendarDayActivity
    let visibility: CalendarDayMarkerVisibility
    let showsCounts: Bool

    var body: some View {
        HStack(spacing: 4) {
            if visibility.showsEvents {
                markerSlot(count: activity.eventCount, alignment: .trailing)
                    .foregroundStyle(CalendarGridPalette.events)
            }
            if visibility.showsReminders {
                markerSlot(count: activity.reminderCount, alignment: .leading)
                    .foregroundStyle(CalendarGridPalette.reminders)
            }
        }
    }

    private func markerSlot(count: Int, alignment: Alignment) -> some View {
        Group {
            if showsCounts {
                Text(count > 99 ? "99+" : count > 0 ? "\(count)" : "")
                    .font(.system(size: 10, weight: .medium))
                    .fontWidth(count > 99 ? .condensed : .standard)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            } else {
                Capsule().frame(width: CalendarDayMarkerScale.width(for: count), height: 2)
            }
        }
        .frame(width: 16, alignment: visibility == .all ? alignment : .center)
    }
}
