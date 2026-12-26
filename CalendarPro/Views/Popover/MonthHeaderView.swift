import SwiftUI

struct MonthHeaderView<Actions: View>: View {
    @Environment(\.calendar) private var calendar
    let displayedMonth: Date
    let onPreviousMonth: () -> Void
    let onNextMonth: () -> Void
    let onSelectYear: () -> Void
    let onSelectMonth: () -> Void
    let onResetToToday: () -> Void
    var showsCalendarWeather = false
    var onToggleCalendarWeather: (() -> Void)?
    @ViewBuilder var actions: () -> Actions

    private func title(_ template: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = AppLocalization.locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: displayedMonth)
    }

    var body: some View {
        HStack(spacing: 2) {
            HStack(spacing: LocaleFeatureAvailability.isChineseLocale ? 0 : 4) {
                if LocaleFeatureAvailability.isChineseLocale {
                    yearButton
                    monthButton
                } else {
                    monthButton
                    yearButton
                }
            }
            .font(.system(size: 17, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.86)
            .layoutPriority(1)
            if let onToggleCalendarWeather {
                weatherButton(action: onToggleCalendarWeather)
                    .padding(.leading, 4)
            }
            Spacer(minLength: 2)
            MonthNavigationButtons(
                onPreviousMonth: onPreviousMonth,
                onNextMonth: onNextMonth,
                onResetToToday: onResetToToday
            )
            actions()
        }
        .buttonStyle(.plain)
        .themeGlassGroup()
    }

    private var yearButton: some View {
        Button(action: onSelectYear) { Text(title("y")).frame(height: 28) }
            .accessibilityIdentifier("calendar-popover-year")
    }

    private var monthButton: some View {
        Button(action: onSelectMonth) {
            ViewThatFits(in: .horizontal) {
                if LocaleFeatureAvailability.isChineseLocale {
                    Text(title("M"))
                } else {
                    Text(title("MMMM")).fixedSize()
                    Text(title("MMM"))
                }
            }
            .frame(height: 28)
        }
        .accessibilityIdentifier("calendar-popover-month")
    }

    private func weatherButton(action: @escaping () -> Void) -> some View {
        let hint = showsCalendarWeather ? L("Hide weather on calendar") : L("Show weather on calendar")
        let icon = Image(systemName: showsCalendarWeather ? "cloud.fill" : "cloud")
        return Button(action: action) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    icon
                    Text(L("Weather"))
                }
                .fixedSize()
                icon
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(showsCalendarWeather ? CalendarGridPalette.today : Color.secondary)
            .padding(.horizontal, 6)
            .frame(height: 23)
            .background(
                showsCalendarWeather ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .help(hint)
        .accessibilityLabel(hint)
        .accessibilityAddTraits(showsCalendarWeather ? [.isSelected] : [])
        .accessibilityIdentifier("calendar-weather-toggle")
    }
}

struct MonthNavigationButtons: View {
    @Environment(\.usesLiquidGlass) private var usesLiquidGlass
    let onPreviousMonth: () -> Void
    let onNextMonth: () -> Void
    let onResetToToday: () -> Void
    var isPreview = false

    var body: some View {
        HStack(spacing: 2) {
            navigationButton("chevron.left", label: L("Previous Month"), identifier: "previous-month-button", action: onPreviousMonth)
            Button(action: onResetToToday) {
                Text(L("Today Nav"))
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 4)
                    .frame(height: 28)
                    .contentShape(Rectangle())
            }
            .fixedSize()
            .keyboardShortcut(isPreview ? nil : KeyboardShortcut("t", modifiers: .command))
            .accessibilityIdentifier(isPreview ? "settings-preview-today" : "reset-to-today-button")
            navigationButton("chevron.right", label: L("Next Month"), identifier: "next-month-button", action: onNextMonth)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, usesLiquidGlass ? 3 : 0)
        .padding(.vertical, usesLiquidGlass ? 2 : 0)
        .themePopoverControl()
    }

    private func navigationButton(_ icon: String, label: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 26, height: 28)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(isPreview ? "settings-preview-\(identifier)" : identifier)
        .help(label)
    }
}
