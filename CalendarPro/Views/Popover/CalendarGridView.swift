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

private enum CalendarGridPalette {
    static let events = color(light: 0x3374A8, dark: 0x80B4E4)
    static let reminders = color(light: 0x8751AC, dark: 0xCEABED)
    static let weekend = color(light: 0x9C545D, dark: 0xDB969D)
    static let holiday = color(light: 0xA12136, dark: 0xFFB3B8)
    static let workday = color(light: 0x874605, dark: 0xFFC47A)
    static let holidayFill = color(light: 0xFFE7E7, dark: 0x502B32)
    static let workdayFill = color(light: 0xFFECD0, dark: 0x513A21)
    static let holidayBadge = color(light: 0xC62742, dark: 0xFF7882)
    static let workdayBadge = color(light: 0xF5AE49, dark: 0xFFB655)
    static let holidayLabel = color(light: 0xFFFFFF, dark: 0x3B0910)
    static let workdayLabel = Color(red: 0.26, green: 0.13, blue: 0)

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

struct CalendarDayHighlight {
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
        UnevenRoundedRectangle(
            topLeadingRadius: joinsPrevious ? 0 : 8,
            bottomLeadingRadius: joinsPrevious ? 0 : 8,
            bottomTrailingRadius: joinsNext ? 0 : 8,
            topTrailingRadius: joinsNext ? 0 : 8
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

    @Environment(\.calendar) private var calendar

    var body: some View {
        VStack(spacing: 6) {
            grid
            ForEach(month.summaries, id: \.start) { summary in
                CalendarHolidaySummaryView(summary: summary, onJumpToDate: onJumpToDate)
            }
        }
    }

    private var grid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
        let markerColumns = visibleMarkers.columns(for: dayActivities)
        return LazyVGrid(columns: columns, spacing: 4) {
            ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { index, symbol in
                Text(symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(highlightWeekends && weekendIndices.contains(index) ? CalendarGridPalette.weekend : .secondary)
                    .padding(.bottom, 3)
            }
            ForEach(Array(month.days.enumerated()), id: \.element.id) { index, day in
                CalendarDayCellView(
                    day: day,
                    highlight: CalendarDayHighlight(days: month.days, index: index),
                    activity: dayActivities[calendar.startOfDay(for: day.date)] ?? .zero,
                    availableMarkers: availableMarkers,
                    visibleMarkers: markerColumns,
                    showsActivityCounts: showsActivityCounts && visibleMarkers != .none,
                    showLunar: showLunar && LocaleFeatureAvailability.showLunarFeatures
                ) { onSelectDate(day.date) }
            }
        }
    }
}

private func calendarDateID(_ date: Date, calendar: Calendar) -> String {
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

private struct CalendarDayCellView: View {
    @Environment(\.calendar) private var calendar
    @State private var isHovered = false

    let day: CalendarDay
    let highlight: CalendarDayHighlight?
    let activity: CalendarDayActivity
    let availableMarkers: CalendarDayMarkerVisibility
    let visibleMarkers: CalendarDayMarkerVisibility
    let showsActivityCounts: Bool
    let showLunar: Bool
    let select: () -> Void

    var body: some View {
        let markerAboveSubtitle = !showLunar && !showsActivityCounts
        VStack(spacing: 0) {
            dateNumber
            if markerAboveSubtitle { marker }
            Group {
                if showsActivityCounts {
                    DayActivityMarkerView(activity: activity, visibility: visibleMarkers, showsCounts: true)
                } else {
                    // A long regional holiday name is still available in the tooltip and date detail.
                    ViewThatFits(in: .horizontal) {
                        Text(visibleSubtitle)
                            .font(.system(size: 11))
                            .fixedSize()
                            .foregroundStyle(subtitleColor)
                        Color.clear
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 14)
            if !markerAboveSubtitle { marker }
        }
        .opacity(isAdjacentMonth && highlight == nil ? 0.55 : 1)
        .background(Color.primary.opacity(isHovered ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 7))
        .background {
            if let highlight {
                highlight.shape.fill(
                    highlight.status == .dayOff ? CalendarGridPalette.holidayFill : CalendarGridPalette.workdayFill
                )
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

    private var marker: some View {
        DayActivityMarkerView(activity: activity, visibility: visibleMarkers, showsCounts: false)
            .frame(height: 5)
            .opacity(showsActivityCounts ? 0 : 0.78)
    }

    private var badge: String? {
        switch highlight?.status {
        case .dayOff: L("OFF")
        case .adjustedWorkday: L("WRK")
        case nil: nil
        }
    }

    private var dateNumber: some View {
        let label = badge
        let longLabel = (label?.count ?? 0) > 1
        let diameter: CGFloat = label == nil ? 25 : 21
        return Text(day.solarText)
            .font(.system(size: 15, weight: day.isSelected || day.isToday ? .semibold : .medium))
            .monospacedDigit()
            .foregroundStyle(numberColor)
            .opacity(isAdjacentMonth && highlight != nil ? 0.75 : 1)
            .frame(width: diameter, height: diameter)
            .background {
                if day.isSelected {
                    Circle().fill(Color.accentColor)
                } else if day.isToday {
                    Circle().strokeBorder(Color.accentColor, lineWidth: 1.5)
                }
            }
            // Keep the number still on selection, even in a 44 pt compact column.
            .offset(x: label == nil ? 0 : longLabel ? -8.5 : -3.5)
            .frame(maxWidth: .infinity)
            .frame(height: 25)
            .overlay(alignment: .topTrailing) {
                if let label, let highlight {
                    let off = highlight.status == .dayOff
                    Text(label)
                        .font(.system(size: longLabel ? 9 : 11, weight: .semibold))
                        .fontWidth(longLabel ? .condensed : .standard)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .foregroundStyle(off ? CalendarGridPalette.holidayLabel : CalendarGridPalette.workdayLabel)
                        .frame(width: longLabel ? 18 : 13, height: 14)
                        .background(
                            off ? CalendarGridPalette.holidayBadge : CalendarGridPalette.workdayBadge,
                            in: RoundedRectangle(cornerRadius: 4)
                        )
                        .padding(1)
                }
            }
    }

    private var subtitle: String? {
        if !showLunar, day.subtitleText == day.lunarText {
            return day.badges.first { $0.text == day.subtitleText }?.text
        }
        return day.subtitleText
    }

    private var visibleSubtitle: String {
        guard let subtitle else { return "" }
        if day.lunarTextSemantic == .regular, subtitle == day.lunarText, subtitle.count > 3 {
            return String(subtitle.suffix(2))
        }
        return subtitle
    }

    private var numberColor: Color {
        if day.isSelected { return Color(nsColor: .alternateSelectedControlTextColor) }
        if day.isToday { return .accentColor }
        return .primary
    }

    private var subtitleColor: Color {
        if highlight?.status == .dayOff, day.badges.contains(where: {
            ($0.kind == .publicHoliday || $0.kind == .statutoryHoliday) && $0.text == subtitle
        }) {
            return CalendarGridPalette.holiday
        }
        return .secondary
    }

    private var accessibilityText: String {
        var parts = [day.solarText]
        if let subtitle, !subtitle.isEmpty { parts.append(subtitle) }
        for badge in day.badges where badge.kind != .festival && badge.text != subtitle {
            parts.append(badge.text)
        }
        parts.append(contentsOf: day.supplementalBadges.map(\.text))
        if day.isToday { parts.append(L("Today Nav")) }
        if let badge { parts.append(badge) }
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
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            } else {
                Capsule().frame(width: CalendarDayMarkerScale.width(for: count), height: 2)
            }
        }
        .frame(width: showsCounts ? 19 : 16, alignment: visibility == .all ? alignment : .center)
    }
}
