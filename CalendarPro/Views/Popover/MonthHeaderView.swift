import SwiftUI

struct MonthHeaderView<Actions: View>: View {
    @Environment(\.calendar) private var calendar
    let displayedMonth: Date
    let onPreviousMonth: () -> Void
    let onNextMonth: () -> Void
    let onSelectYear: () -> Void
    let onSelectMonth: () -> Void
    let onResetToToday: () -> Void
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
            Spacer(minLength: 2)
            navigationButton("chevron.left", label: L("Previous Month"), identifier: "previous-month-button", action: onPreviousMonth)
            Button(action: onResetToToday) {
                Text(L("Today Nav"))
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 4)
                    .frame(height: 28)
                    .contentShape(Rectangle())
            }
            .fixedSize()
            .keyboardShortcut("t", modifiers: .command)
            .accessibilityIdentifier("reset-to-today-button")
            navigationButton("chevron.right", label: L("Next Month"), identifier: "next-month-button", action: onNextMonth)
            actions()
        }
        .buttonStyle(.plain)
    }

    private var yearButton: some View {
        Button(action: onSelectYear) { Text(title("y")).frame(height: 28) }
            .accessibilityIdentifier("calendar-popover-year")
    }

    private var monthButton: some View {
        Button(action: onSelectMonth) { Text(title(LocaleFeatureAvailability.isChineseLocale ? "M" : "MMMM")).frame(height: 28) }
            .accessibilityIdentifier("calendar-popover-month")
    }

    private func navigationButton(_ icon: String, label: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 26, height: 28)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
        .help(label)
    }
}
