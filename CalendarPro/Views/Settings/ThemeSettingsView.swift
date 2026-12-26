import SwiftUI

/// Theme and date controls share a single, stateful preview even when the window resizes.
struct CalendarDisplaySettingsView: View {
    @ObservedObject var store: SettingsStore
    @State private var confirmsReset = false
    @State private var showingPreview = false

    private var prefs: MenuBarPreferences { store.menuBarPreferences }
    private var previewWidth: CGFloat { PopoverSurfaceMetrics.calendarWidth(compact: prefs.compactPopover) }

    var body: some View {
        GeometryReader { geometry in
            let stacked = geometry.size.width < (AppLocalization.languageCode == "zh" ? 648 : 708)
            let layout = stacked
                ? AnyLayout(VStackLayout(alignment: .center, spacing: 20))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 20))
            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    if stacked {
                        HStack {
                            Spacer()
                            Button {
                                proxy.scrollTo(showingPreview ? "controls" : "preview", anchor: .top)
                            } label: {
                                Label(
                                    showingPreview ? L("Back to Options") : L("View Preview"),
                                    systemImage: showingPreview ? "chevron.up" : "chevron.down"
                                )
                            }
                            .buttonStyle(.link)
                            .accessibilityIdentifier("settings-jump-preview")
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 10)
                    }
                    ScrollView {
                        layout {
                            controls.id("controls")
                            preview
                                .id("preview")
                                .onGeometryChange(for: Bool.self) { geometry in
                                    geometry.frame(in: .named("calendarSettings")).minY < 160
                                } action: { nearTop in
                                    showingPreview = nearTop
                                }
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 18)
                    }
                    .coordinateSpace(name: "calendarSettings")
                }
            }
        }
        .alert(L("Restore calendar display defaults?"), isPresented: $confirmsReset) {
            Button(L("Restore Defaults")) { store.resetCalendarDisplay() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("This resets marker filters and hides weather on the calendar. Your theme, layout, and sources stay unchanged."))
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 20) {
            GeneralSettingsSection(L("Appearance")) {
                GeneralSettingsRow(title: L("Theme Style")) {
                    HStack(spacing: 2) {
                        themeButton(.classic, label: L("Classic"))
                        themeButton(.liquidGlass, label: L("Liquid Glass"))
                            .disabled(!ThemeStyle.supportsLiquidGlass)
                    }
                    .padding(2)
                    .background(.quaternary, in: .rect(cornerRadius: 8))
                } detail: {
                    if !ThemeStyle.supportsLiquidGlass {
                        Text(L("Liquid Glass Unavailable")).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .settingsTarget("theme")
                Divider()
                GeneralSettingsRow(title: L("Panel Width")) {
                    Picker(L("Panel Width"), selection: Binding(
                        get: { prefs.compactPopover },
                        set: { compact in Task { @MainActor in store.setCompactPopover(compact) } }
                    )) {
                        Text(L("Standard")).tag(false)
                        Text(L("Compact")).tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .accessibilityIdentifier("settings-compactPopover")
                }
                .settingsTarget("width")
            }
            GeneralSettingsSection(L("Date Layout")) {
                GeneralSettingsRow(title: L("Week Starts On")) {
                    Picker(L("Week Starts On"), selection: Binding(
                        get: { prefs.weekStart },
                        set: { day in Task { @MainActor in store.setWeekStart(day) } }
                    )) {
                        Text(L("Monday")).tag(WeekStart.monday)
                        Text(L("Sunday")).tag(WeekStart.sunday)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                .settingsTarget("week")
                Divider()
                option("Always show six weeks", id: "fixedSixWeeks", value: prefs.fixedSixWeeks, set: store.setFixedSixWeeks)
                    .settingsTarget("sixWeeks")
                Divider()
                option("Highlight Weekends", id: "weekends", value: prefs.highlightWeekends, set: store.setHighlightWeekends)
                    .settingsTarget("weekend")
            }
            GeneralSettingsSection(L("Date Content")) {
                option("Activity Markers", id: "showDayMarkers", value: prefs.showDayMarkers, set: store.setShowDayMarkers)
                    .settingsTarget("markers")
                if LocaleFeatureAvailability.showLunarFeatures {
                    Divider()
                    option("Show lunar dates", id: "showGridLunar", value: prefs.showGridLunar, set: store.setShowGridLunar)
                        .settingsTarget("lunar")
                }
            }
            Button(L("Restore Calendar Display Defaults…")) { confirmsReset = true }
                .buttonStyle(.link)
                .accessibilityIdentifier("settings-resetCalendarDisplay")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func option(_ key: String, id: String, value: Bool, set: @escaping @MainActor (Bool) -> Void) -> some View {
        GeneralSettingsRow(title: L(key)) {
            Toggle(L(key), isOn: Binding(get: { value }, set: set))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityIdentifier("settings-\(id)")
        }
    }

    private func themeButton(_ style: ThemeStyle, label: String) -> some View {
        let selected = store.themeStyle.effectiveStyle == style
        return Button {
            store.setThemeStyle(style)
        } label: {
            Text(label)
                .font(.callout.weight(selected ? .medium : .regular))
                .padding(.horizontal, 10)
                .frame(minHeight: 22)
                .background(selected ? Color(nsColor: .controlBackgroundColor) : .clear, in: .rect(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(L(style == .classic ? "Classic Theme Description" : "Liquid Glass Theme Description"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("settings-theme-\(style.rawValue)")
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("Calendar Preview")).fontWeight(.semibold)
                Spacer()
                Text(LF("Sample data · %d pt", Int(previewWidth)))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            SettingsCalendarPreview(store: store)
                .frame(maxWidth: .infinity)
                .padding(.vertical, store.themeStyle.effectiveStyle == .liquidGlass ? 6 : 0)
            if prefs.showDayMarkers {
                HStack(spacing: 16) {
                    legend(L("Left: events"), color: .blue, visible: store.dayMarkerFilter.showsEvents)
                    legend(L("Right: open reminders"), color: .purple, visible: store.dayMarkerFilter.showsReminders)
                }
            }
            Text(L("Light and dark follow macOS. Select a date or change months to preview."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: PopoverSurfaceMetrics.calendarWidth(compact: false))
    }

    private func legend(_ title: String, color: Color, visible: Bool) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(color).frame(width: 12, height: 3)
            Text(title).strikethrough(!visible)
        }
        .font(.callout)
        .help(L("Click the counts on the calendar panel to change which markers are visible."))
    }
}

struct SettingsCalendarPreview: View {
    @ObservedObject var store: SettingsStore
    @StateObject private var preview = CalendarPopoverViewModel()
    @Environment(\.usesLiquidGlass) private var usesLiquidGlass

    var body: some View {
        let calendar = store.displayCalendar
        let preferences = store.menuBarPreferences
        let factory = CalendarDayFactory(calendar: calendar, registry: .live)
        let month = factory.makeVisibleMonth(
            for: preview.displayedMonth,
            preferences: preferences,
            selectedDate: preview.selectedDate
        )
        let weekends = Set(month.days.prefix(7).indices.filter { month.days[$0].isWeekend })
        let samples = [
            3: CalendarDayActivity(eventCount: 3, reminderCount: 1),
            9: CalendarDayActivity(eventCount: 10, reminderCount: 7),
            14: CalendarDayActivity(eventCount: 4, reminderCount: 0),
            22: CalendarDayActivity(eventCount: 0, reminderCount: 4)
        ]
        var sampleActivities: [Date: CalendarDayActivity] = [:]
        for day in month.days where day.isInDisplayedMonth {
            sampleActivities[calendar.startOfDay(for: day.date)] = samples[calendar.component(.day, from: day.date)]
        }

        let monthTitle = preview.displayedMonth.formatted(Date.FormatStyle(
            locale: AppLocalization.locale, calendar: calendar, timeZone: calendar.timeZone
        ).year().month(.wide))
        return VStack(spacing: PopoverSurfaceMetrics.sectionSpacing) {
            HStack {
                Text(verbatim: monthTitle).font(.system(size: 17, weight: .semibold))
                Spacer()
                MonthNavigationButtons(
                    onPreviousMonth: { preview.showPreviousMonth(using: calendar) },
                    onNextMonth: { preview.showNextMonth(using: calendar) },
                    onResetToToday: {
                        preview.resetToToday()
                        preview.selectCurrentDate()
                    },
                    isPreview: true
                )
            }
            CalendarGridView(
                weekdaySymbols: preview.weekdaySymbols(using: calendar),
                month: month,
                highlightWeekends: preferences.highlightWeekends,
                weekendIndices: weekends,
                onSelectDate: { preview.selectDate($0) },
                dayActivities: preferences.showDayMarkers ? sampleActivities : [:],
                availableMarkers: preferences.showDayMarkers ? .all : .none,
                visibleMarkers: preferences.showDayMarkers ? store.dayMarkerFilter : .none,
                showLunar: preferences.showGridLunar,
                onJumpToDate: { date in
                    preview.showMonth(containing: date, calendar: calendar)
                    preview.selectDate(date)
                }
            )
        }
        .padding(PopoverSurfaceMetrics.outerPadding)
        .frame(width: PopoverSurfaceMetrics.calendarWidth(compact: preferences.compactPopover))
        .themePanelBackground(material: .thinMaterial) {
            RoundedRectangle(cornerRadius: PopoverSurfaceMetrics.cornerRadius, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        }
        .background {
            // This preview sits in an opaque settings window, not a translucent NSPopover.
            if usesLiquidGlass {
                RoundedRectangle(cornerRadius: PopoverSurfaceMetrics.cornerRadius + 8, style: .continuous)
                    .fill(LinearGradient(
                        colors: [.cyan, .blue, .indigo, .orange],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                    .opacity(0.52)
                    .padding(-8)
            }
        }
        .overlay {
            if usesLiquidGlass {
                RoundedRectangle(cornerRadius: PopoverSurfaceMetrics.cornerRadius, style: .continuous)
                    .strokeBorder(.separator, lineWidth: 0.5)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Calendar Preview"))
        .accessibilityIdentifier("settings-calendarPreview")
    }
}
