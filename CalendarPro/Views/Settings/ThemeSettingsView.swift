import SwiftUI

struct ThemeSettingsView: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    option(.classic, title: L("Classic"), description: L("Classic Theme Description"))
                    option(
                        .liquidGlass,
                        title: L("Liquid Glass"),
                        description: ThemeStyle.supportsLiquidGlass
                            ? L("Liquid Glass Theme Description")
                            : L("Liquid Glass Unavailable")
                    )
                    .disabled(!ThemeStyle.supportsLiquidGlass)
                }
                .frame(maxWidth: 240)
                SettingsCalendarPreview(store: store, previewsTheme: true)
                    .frame(width: PopoverSurfaceMetrics.calendarWidth(compact: false))
            }
            .padding(20)
            .frame(maxWidth: .infinity)
        }
    }

    private func option(_ style: ThemeStyle, title: String, description: String) -> some View {
        let selected = store.themeStyle.effectiveStyle == style
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            store.setThemeStyle(style)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title).font(.headline)
                    Spacer(minLength: 4)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.accentColor)
                    }
                }
                Text(description)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .padding(12)
            .background(selected ? Color.accentColor.opacity(0.08) : Color(nsColor: .controlBackgroundColor), in: shape)
            .overlay {
                shape.strokeBorder(
                    selected ? Color.accentColor : Color(nsColor: .separatorColor),
                    lineWidth: selected ? 2 : 0.5
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(description)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("settings-theme-\(style.rawValue)")
    }
}
