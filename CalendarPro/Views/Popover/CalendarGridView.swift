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

enum CalendarDayMarkerPalette {
    static let events = Color(nsColor: .systemBlue)
    static let reminders = Color(nsColor: .systemPurple)
}

struct CalendarGridView: View {
    let weekdaySymbols: [String]
    let monthDays: [CalendarDay]
    let highlightWeekends: Bool
    let weekendIndices: Set<Int>
    let onSelectDate: (Date) -> Void
    var dayActivities: [Date: CalendarDayActivity] = [:]
    let availableMarkers: CalendarDayMarkerVisibility
    let visibleMarkers: CalendarDayMarkerVisibility
    var showsActivityCounts = false
    var showLunar = true

    @Environment(\.calendar) private var calendar

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { index, symbol in
                Text(symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(highlightWeekends && weekendIndices.contains(index) ? Color.red : .secondary)
                    .padding(.bottom, 3)
            }
            ForEach(monthDays) { day in
                CalendarDayCellView(
                    day: day,
                    highlightWeekends: highlightWeekends,
                    activity: dayActivities[calendar.startOfDay(for: day.date)] ?? .zero,
                    availableMarkers: availableMarkers,
                    visibleMarkers: visibleMarkers,
                    showsActivityCounts: showsActivityCounts && visibleMarkers != .none,
                    showLunar: showLunar && LocaleFeatureAvailability.showLunarFeatures
                ) { onSelectDate(day.date) }
            }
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
                    color: CalendarDayMarkerPalette.events,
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
                    color: CalendarDayMarkerPalette.reminders,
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
    let highlightWeekends: Bool
    let activity: CalendarDayActivity
    let availableMarkers: CalendarDayMarkerVisibility
    let visibleMarkers: CalendarDayMarkerVisibility
    let showsActivityCounts: Bool
    let showLunar: Bool
    let select: () -> Void

    var body: some View {
        let marker = DayActivityMarkerView(activity: activity, visibility: visibleMarkers)
            .padding(.top, 1)
        let markerAboveSubtitle = visibleMarkers != .none && !showLunar && !showsActivityCounts
        VStack(spacing: 0) {
            Text(day.solarText)
                .font(.system(size: 15, weight: day.isSelected || day.isToday ? .semibold : .medium))
                .monospacedDigit()
                .foregroundStyle(numberColor)
                .frame(width: 25, height: 25)
                .background {
                    if day.isSelected {
                        Circle().fill(Color.accentColor)
                    } else if day.isToday {
                        Circle().strokeBorder(Color.accentColor, lineWidth: 1.5)
                    }
                }
            if markerAboveSubtitle { marker }
            Group {
                if showsActivityCounts {
                    activityCounts
                } else {
                    Text(visibleSubtitle)
                        .font(.system(size: 11))
                        .lineLimit(1)
                        .foregroundStyle(subtitleColor)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 14)
            if !markerAboveSubtitle { marker }
        }
        .opacity(day.isInDisplayedMonth || day.isSelected || day.isToday ? 1 : 0.55)
        .background(Color.primary.opacity(isHovered ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 7))
        .overlay(alignment: .topTrailing) {
            if let badge, badge.text.count == 1 {
                Text(badge.text)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(badge.color)
                    .offset(y: -2)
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
        .accessibilityIdentifier(dayIdentifier)
    }

    private var activityCounts: some View {
        HStack(spacing: 4) {
            Text(displayCount(activity.eventCount))
                .foregroundStyle(CalendarDayMarkerPalette.events)
                .opacity(visibleMarkers.showsEvents ? 1 : 0)
                .frame(width: 16, alignment: .trailing)
            Text(displayCount(activity.reminderCount))
                .foregroundStyle(CalendarDayMarkerPalette.reminders)
                .opacity(visibleMarkers.showsReminders ? 1 : 0)
                .frame(width: 16, alignment: .leading)
        }
        .font(.system(size: 10, weight: .medium, design: .rounded))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private func displayCount(_ count: Int) -> String {
        guard count > 0 else { return "" }
        return count > 99 ? "99+" : "\(count)"
    }

    private var badge: (text: String, color: Color)? {
        if day.badges.contains(where: { $0.kind == .workingAdjustmentDay }) {
            return (L("WRK"), PopoverSurfaceMetrics.workdayColor)
        }
        if day.badges.contains(where: { $0.kind == .publicHoliday || $0.kind == .statutoryHoliday }) {
            return (L("OFF"), .red)
        }
        return nil
    }

    private var subtitle: String? {
        if !showLunar, day.subtitleText == day.lunarText {
            return day.badges.first { $0.text == day.subtitleText }?.text
        }
        return day.subtitleText
    }

    private var visibleSubtitle: String {
        // Longer localized badges (OFF, WRK) use the whole second line.
        if let badge, badge.text.count > 1 { return badge.text }
        guard let subtitle else { return "" }
        if day.lunarTextSemantic == .regular, subtitle == day.lunarText, subtitle.count > 3 {
            return String(subtitle.suffix(2))
        }
        return subtitle
    }

    private var numberColor: Color {
        if day.isSelected { return Color(nsColor: .alternateSelectedControlTextColor) }
        if day.isToday { return .accentColor }
        if highlightWeekends, day.isWeekend, badge == nil { return .red }
        return .primary
    }

    private var subtitleColor: Color {
        if let badge, badge.text.count > 1 { return badge.color }
        if subtitle != nil, subtitle != day.lunarText || day.lunarTextSemantic != .regular { return .red }
        return .secondary
    }

    private var accessibilityText: String {
        var parts = [day.solarText]
        if let subtitle, !subtitle.isEmpty { parts.append(subtitle) }
        parts.append(contentsOf: day.supplementalBadges.map(\.text))
        if day.isToday { parts.append(L("Today Nav")) }
        if let badge { parts.append(badge.text) }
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

    private var dayIdentifier: String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let c = gregorian.dateComponents([.year, .month, .day], from: day.date)
        return String(format: "calendar-day-%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

private struct DayActivityMarkerView: View {
    let activity: CalendarDayActivity
    let visibility: CalendarDayMarkerVisibility

    var body: some View {
        HStack(spacing: 4) {
            markerSlot(
                count: visibility.showsEvents ? activity.eventCount : 0,
                color: CalendarDayMarkerPalette.events,
                alignment: .trailing
            )
            markerSlot(
                count: visibility.showsReminders ? activity.reminderCount : 0,
                color: CalendarDayMarkerPalette.reminders,
                alignment: .leading
            )
        }
        .frame(height: 4)
    }

    private func markerSlot(count: Int, color: Color, alignment: Alignment) -> some View {
        Capsule()
            .fill(count > 0 ? color : Color.clear)
            .frame(width: CalendarDayMarkerScale.width(for: count), height: 3)
            .frame(width: 16, height: 4, alignment: alignment)
    }
}
