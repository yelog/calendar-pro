import SwiftUI

struct CalendarGridView: View {
    let weekdaySymbols: [String]
    let monthDays: [CalendarDay]
    let highlightWeekends: Bool
    let weekendIndices: Set<Int>
    let onSelectDate: (Date) -> Void
    var markedDays: Set<Date> = []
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
                    marked: markedDays.contains(calendar.startOfDay(for: day.date)),
                    showLunar: showLunar && LocaleFeatureAvailability.showLunarFeatures
                ) { onSelectDate(day.date) }
            }
        }
    }
}

private struct CalendarDayCellView: View {
    @Environment(\.calendar) private var calendar
    @State private var isHovered = false

    let day: CalendarDay
    let highlightWeekends: Bool
    let marked: Bool
    let showLunar: Bool
    let select: () -> Void

    var body: some View {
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
            Text(visibleSubtitle)
                .font(.system(size: 11))
                .lineLimit(1)
                .foregroundStyle(subtitleColor)
                .frame(maxWidth: .infinity, minHeight: 14)
            Circle()
                .fill(marked ? Color.accentColor : .clear)
                .frame(width: 4, height: 4)
                .padding(.top, 1)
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
        if marked { parts.append(L("Has scheduled items")) }
        return parts.joined(separator: ", ")
    }

    private var dayIdentifier: String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let c = gregorian.dateComponents([.year, .month, .day], from: day.date)
        return String(format: "calendar-day-%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
