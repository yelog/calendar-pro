import EventKit
import SwiftUI

struct MenuBarSettingsView: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone
    @EnvironmentObject private var navigation: SettingsNavigation
    @ObservedObject var store: SettingsStore
    private var scene: PreviewScene { navigation.menuBarScene }
    @State private var editingSeparator = false
    @State private var customSeparator = ""

    enum PreviewScene: Hashable {
        case normal, upcoming, focus
    }

    private let clockRenderer = ClockRenderService()
    private let textImageRenderer = MenuBarTextImageRenderer()
    private var preferences: MenuBarPreferences { store.menuBarPreferences }

    var body: some View {
        VStack(spacing: 0) {
            preview
                .padding(.horizontal, 24)
                .padding(.top, 18)
                .padding(.bottom, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    displayItems.settingsTarget("menuItems")
                    extras.settingsTarget("menuExtras")
                    fontStyleControls.settingsTarget("fontStyle")
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
            }
        }
    }

    private var displayItems: some View {
        GeneralSettingsSection(L("Display Items")) {
            SettingsOrderList(order: visibleTokens, name: tokenDisplayName, save: store.reorderTokens) { token in
                let weatherUnavailable = token == .weather && !preferences.showWeather
                let enabled = enabledBinding(for: token)
                Toggle(tokenDisplayName(token), isOn: enabled)
                    .toggleStyle(.checkbox)
                    .disabled(weatherUnavailable)
                    .accessibilityIdentifier("settings-token-\(token.rawValue)")
                Spacer()
                if weatherUnavailable {
                    Button(L("Set up weather…")) {
                        navigation.open(.weather, from: "order-weather")
                    }
                    .buttonStyle(.link)
                    .accessibilityIdentifier("settings-menu-weather")
                } else if styleOptions(for: token).count > 1 {
                    stylePicker(for: token)
                        .frame(width: 184, alignment: .trailing)
                        .disabled(!enabled.wrappedValue)
                        .accessibilityLabel(LF("%@ format", tokenDisplayName(token)))
                } else {
                    Text(L("Shown on holidays")).foregroundStyle(.secondary)
                }
            }
            Divider()
            separatorRow.settingsTarget("separator")
        }
        .overlay(alignment: .topTrailing) {
            Text(L("Drag or use the arrows to reorder")).font(.callout).foregroundStyle(.secondary)
        }
    }

    private var visibleTokens: [DisplayTokenKind] {
        preferences.tokens.sorted { $0.order < $1.order }.map(\.token)
            .filter { $0 != .lunar || LocaleFeatureAvailability.showLunarFeatures }
    }

    private var separatorRow: some View {
        GeneralSettingsRow(title: L("Separator")) {
            HStack(spacing: 12) {
                Picker(L("Separator"), selection: Binding(
                    get: { preferences.separator },
                    set: store.setSeparator
                )) {
                    Text(L("Space")).tag(" ")
                    Text(L("No separator")).tag("")
                    Text(" | ").tag(" | ")
                    Text(" · ").tag(" · ")
                    if ![" ", "", " | ", " · "].contains(preferences.separator) {
                        Text(verbatim: preferences.separator).tag(preferences.separator)
                    }
                }
                .labelsHidden()
                .frame(width: 110, alignment: .trailing)
                Button(L("Custom…")) {
                    customSeparator = preferences.separator
                    editingSeparator = true
                }
                .buttonStyle(.link)
                .popover(isPresented: $editingSeparator) {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField(L("Custom separator"), text: $customSeparator)
                            .textFieldStyle(.roundedBorder)
                        HStack {
                            Spacer()
                            Button(L("Cancel")) { editingSeparator = false }
                                .keyboardShortcut(.cancelAction)
                            Button(L("Use separator")) {
                                store.setSeparator(customSeparator)
                                editingSeparator = false
                            }
                            .keyboardShortcut(.defaultAction)
                        }
                    }
                    .padding(14)
                    .frame(width: 280)
                }
            }
        }
    }

    private var extras: some View {
        GeneralSettingsSection(L("Additional Indicators")) {
            let title = L("Show tomorrow's make-up workday and holidays within 7 days")
            GeneralSettingsRow(title: title) {
                Toggle(title, isOn: Binding(
                    get: { preferences.showHolidayCountdown },
                    set: store.setShowHolidayCountdown
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            } detail: {
                if preferences.showHolidayCountdown && preferences.workRegionID == nil {
                    Button(L("Choose a work region…")) {
                        navigation.open(.region, target: "workRegion", from: "menuExtras")
                    }
                    .buttonStyle(.link)
                }
            }
            Divider()
            GeneralSettingsRow(title: L("Event Alerts")) {
                Button {
                    navigation.open(.eventAlerts, target: "indicator", from: "menuAlerts")
                } label: {
                    HStack(spacing: 5) {
                        Text(preferences.showUpcomingIndicator
                             ? LF("%d minutes before", preferences.upcomingReminderMinutes) : L("Disabled"))
                        Image(systemName: "chevron.right").font(.caption)
                    }
                }
                .buttonStyle(.link)
                .accessibilityLabel(L("Event Alerts"))
                .accessibilityIdentifier("settings-openEventAlerts")
            }
            .settingsTarget("menuAlerts")
            Divider()
            GeneralSettingsRow(title: L("Pomodoro"), description: L("Pomodoro Menu Bar Display Hint")) {
                HStack(spacing: 12) {
                    Picker(L("Pomodoro display format"), selection: Binding(
                        get: { store.pomodoroPreferences.menuBarStyle },
                        set: store.setPomodoroMenuBarStyle
                    )) {
                        ForEach(PomodoroMenuBarStyle.allCases) { style in
                            let prefs = PomodoroPreferences(isEnabled: true, menuBarStyle: style, reminders: .default)
                            Text(PomodoroMenuBarFormatter.suffix(for: Self.sampleTimer, preferences: prefs) ?? L("Countdown"))
                                .tag(style)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 132, alignment: .trailing)
                    Button(store.pomodoroPreferences.isEnabled ? L("Manage") : L("Go to enable")) {
                        navigation.open(.pomodoro, from: "menuExtras")
                    }
                    .buttonStyle(.link)
                }
            }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text(L("Menu Bar Preview")).fontWeight(.semibold)
                        Text(L("Sample")).foregroundStyle(.secondary).font(.callout)
                    }
                    Text(L("Sample")).fontWeight(.semibold)
                }
                Spacer()
                Picker(L("Preview scenario"), selection: $navigation.menuBarScene) {
                    Text(L("Normal")).tag(PreviewScene.normal)
                    Text(L("Upcoming event")).tag(PreviewScene.upcoming)
                    Text(L("Focusing")).tag(PreviewScene.focus)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                .accessibilityIdentifier("settings-menu-preview-scene")
            }
            if preferences.requiresSecondRefresh {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    previewMenuBarText(at: context.date)
                }
            } else {
                TimelineView(.everyMinute) { context in
                    previewMenuBarText(at: context.date)
                }
            }
            if scene == .focus && !store.pomodoroPreferences.isEnabled {
                HStack {
                    Text(L("Pomodoro is off.")).foregroundStyle(.secondary)
                    Button(L("Go to enable")) { navigation.open(.pomodoro, from: "menuExtras") }
                        .buttonStyle(.link)
                }
            } else if scene == .upcoming && MenuBarEventSources(preferences)?.calendarIDs == nil {
                HStack {
                    Text(L("Turn on the menu bar indicator and include a calendar.")).foregroundStyle(.secondary)
                    Button(L("Check settings")) {
                        navigation.open(.eventAlerts, target: "indicator", from: "menuExtras")
                    }
                    .buttonStyle(.link)
                }
            }
        }
    }

    private static let sampleTimer = PomodoroTimerController.State(
        phase: .focus, remainingSeconds: 18 * 60 + 42,
        totalSeconds: PomodoroTimerController.focusDuration, completedFocusCount: 1, isPaused: false
    )

    // A detached sample exercises the same title privacy, timing and indicator rules as the status item.
    private static let previewStore = EKEventStore()

    func previewIndicator(at now: Date, calendar: Calendar) -> MenuBarEventIndicator? {
        guard MenuBarEventSources(preferences)?.calendarIDs != nil else { return nil }
        let event = EKEvent(eventStore: Self.previewStore)
        event.calendar = EKCalendar(for: .event, eventStore: Self.previewStore)
        event.calendar.color = .systemBlue
        event.title = L("Design review")
        event.startDate = now.addingTimeInterval(4 * 60)
        event.endDate = event.startDate.addingTimeInterval(30 * 60)
        event.timeZone = calendar.timeZone
        return MenuBarEventIndicator.make(items: [.event(event)], now: now, calendar: calendar, preferences: preferences)
    }

    func previewText(at now: Date, calendar: Calendar, timeZone: TimeZone, scene: PreviewScene = .normal) -> String {
        let indicator = scene == .upcoming ? previewIndicator(at: now, calendar: calendar) : nil
        return previewText(at: now, calendar: calendar, timeZone: timeZone, scene: scene, indicator: indicator)
    }

    private func previewText(
        at now: Date, calendar: Calendar, timeZone: TimeZone, scene: PreviewScene, indicator: MenuBarEventIndicator?
    ) -> String {
        let factory = CalendarDayFactory(calendar: calendar, registry: .live)
        let day = try? factory.makeDay(for: now, displayedMonth: now, preferences: store.menuBarPreferences)

        let baseText = clockRenderer.render(
            now: now,
            preferences: store.menuBarPreferences,
            locale: AppLocalization.locale,
            calendar: calendar,
            timeZone: timeZone,
            supplementalText: MenuBarSupplementalText(
                lunarText: day?.lunarText,
                holidayText: day?.badges.first?.text,
                weatherText: MenuBarViewModel.menuBarWeatherText(
                    for: Self.previewWeatherDescriptor,
                    preferences: store.menuBarPreferences
                )
            )
        )

        let hint = MenuBarViewModel.holidayHintText(
            at: now, preferences: preferences, calendar: calendar, registry: .live
        )
        let suffix = scene == .focus
            ? PomodoroMenuBarFormatter.suffix(for: Self.sampleTimer, preferences: store.pomodoroPreferences)
            : nil
        return [baseText, hint, indicator?.countdownText, suffix].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ")
    }

    private static let previewWeatherDescriptor = WeatherDescriptor(
        locationName: "Beijing",
        temperatureText: "23°",
        apparentTemperature: 28,
        forecastDate: nil,
        weatherCode: 2,
        isDaytime: true,
        isCurrentConditions: true,
        airQualityIndex: 42,
        pm25: 18
    )

    private var textStyle: MenuBarTextStyle {
        store.menuBarPreferences.textStyle
    }

    private func previewMenuBarText(at date: Date) -> some View {
        let indicator = scene == .upcoming ? previewIndicator(at: date, calendar: calendar) : nil
        let text = previewText(at: date, calendar: calendar, timeZone: timeZone, scene: scene, indicator: indicator)
        let rendered = textImageRenderer.render(text: text, style: textStyle, indicator: indicator)
        return GeometryReader { geometry in
            ScrollView(.horizontal) {
                Group {
                    if text.isEmpty && indicator == nil {
                        Text(L("No items to display")).foregroundStyle(.secondary)
                    } else {
                        Image(nsImage: rendered.image)
                            .renderingMode(rendered.usesTemplateColor ? .template : .original)
                            .overlay {
                                if let dots = rendered.indicatorOverlayImage {
                                    Image(nsImage: dots).renderingMode(.original)
                                }
                            }
                            .accessibilityLabel([text, indicator?.tooltipText].compactMap { $0 }.joined(separator: " "))
                    }
                }
                .padding(.horizontal, 12)
                .frame(minWidth: geometry.size.width, minHeight: geometry.size.height)
            }
        }
        .frame(height: 40)
        .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(.separator, lineWidth: 0.5)
        }
    }

    private var fontStyleControls: some View {
        GeneralSettingsSection(L("Font Style")) {
            GeneralSettingsRow(title: L("Bold")) {
                Toggle(L("Bold"), isOn: boldBinding).labelsHidden()
            }
            Divider()
            GeneralSettingsRow(title: L("Custom Text Color")) {
                HStack(spacing: 10) {
                    if textStyle.foregroundColorHex != nil {
                        ColorPicker(L("Text Color"), selection: textColorBinding).labelsHidden()
                    }
                    Toggle(L("Custom Text Color"), isOn: customTextColorBinding).labelsHidden()
                }
            }
            Divider()
            GeneralSettingsRow(title: L("Filled Background")) {
                HStack(spacing: 10) {
                    if textStyle.usesFilledBackground {
                        ColorPicker(L("Fill Color"), selection: fillColorBinding).labelsHidden()
                    }
                    Toggle(L("Filled Background"), isOn: filledBackgroundBinding).labelsHidden()
                }
            }
            Divider()
            Button(L("Reset Font Style"), action: store.resetMenuBarTextStyle)
                .buttonStyle(.link)
                .disabled(textStyle == .default)
                .frame(minHeight: 44)
        }
        .toggleStyle(.switch)
    }

    private var boldBinding: Binding<Bool> {
        Binding(
            get: { textStyle.isBold },
            set: { store.setMenuBarTextBold($0) }
        )
    }

    private var customTextColorBinding: Binding<Bool> {
        Binding(
            get: { textStyle.foregroundColorHex != nil },
            set: { enabled in
                store.setMenuBarTextColorHex(
                    enabled
                        ? (textStyle.foregroundColorHex ?? MenuBarTextStyle.defaultCustomForegroundColorHex)
                        : nil
                )
            }
        )
    }

    private var filledBackgroundBinding: Binding<Bool> {
        Binding(
            get: { textStyle.usesFilledBackground },
            set: { store.setMenuBarFilledBackground($0) }
        )
    }

    private var textColorBinding: Binding<Color> {
        Binding(
            get: {
                Color(menuBarHex: textStyle.foregroundColorHex ?? MenuBarTextStyle.defaultCustomForegroundColorHex)
            },
            set: { color in
                store.setMenuBarTextColorHex(color.menuBarHexString() ?? MenuBarTextStyle.defaultCustomForegroundColorHex)
            }
        )
    }

    private var fillColorBinding: Binding<Color> {
        Binding(
            get: { Color(menuBarHex: textStyle.backgroundColorHex) },
            set: { color in
                store.setMenuBarFillColorHex(color.menuBarHexString() ?? MenuBarTextStyle.defaultBackgroundColorHex)
            }
        )
    }

    private func enabledBinding(for token: DisplayTokenKind) -> Binding<Bool> {
        Binding(
            get: {
                store.menuBarPreferences.tokens.first(where: { $0.token == token })?.isEnabled ?? false
            },
            set: { store.setTokenEnabled($0, for: token) }
        )
    }

    private func styleBinding(for token: DisplayTokenKind) -> Binding<DisplayTokenStyle> {
        Binding(
            get: {
                resolvedStyle(for: token)
            },
            set: { store.setTokenStyle($0, for: token) }
        )
    }

    private func resolvedStyle(for token: DisplayTokenKind) -> DisplayTokenStyle {
        let storedStyle = store.menuBarPreferences.tokens.first(where: { $0.token == token })?.style ?? defaultStyle(for: token)
        return styleOptions(for: token).contains(storedStyle) ? storedStyle : defaultStyle(for: token)
    }

    private func styleOptions(for token: DisplayTokenKind) -> [DisplayTokenStyle] {
        let showChinese = LocaleFeatureAvailability.showChineseDateStyles
        switch token {
        case .date:
            let base: [DisplayTokenStyle] = [.numeric, .numericUnpadded, .short, .shortUnpadded, .full]
            return showChinese
                ? base + [.chineseMonthDay, .chineseMonthDayUnpadded, .chineseFull, .chineseFullUnpadded]
                : base
        case .weekday:
            let base: [DisplayTokenStyle] = [.short, .full]
            return showChinese ? base + [.chineseWeekday] : base
        case .time:
            return [.short, .full] as [DisplayTokenStyle]
        case .lunar:
            guard LocaleFeatureAvailability.showLunarFeatures else { return [] as [DisplayTokenStyle] }
            let base: [DisplayTokenStyle] = [.short, .full]
            return showChinese ? [.short, .chineseMonthDay, .full] : base
        case .holiday:
            return [.short] as [DisplayTokenStyle]
        case .weather:
            return [
                .weatherTemperature,
                .weatherConditionTemperature,
                .weatherTemperaturePM25,
                .weatherTemperatureAQI,
                .weatherFeelsLike
            ] as [DisplayTokenStyle]
        }
    }

    private func defaultStyle(for token: DisplayTokenKind) -> DisplayTokenStyle {
        switch token {
        case .date, .time, .weekday, .lunar, .holiday:
            .short
        case .weather:
            .weatherTemperature
        }
    }

    private func stylePicker(for token: DisplayTokenKind) -> some View {
        let now = Date()
        return Picker(L("Style"), selection: styleBinding(for: token)) {
            ForEach(stylePreviews(for: token, at: now, calendar: calendar, timeZone: timeZone), id: \.style) { option in
                Text(option.label).tag(option.style)
            }
        }
        .labelsHidden()
    }

    func stylePreviews(
        for token: DisplayTokenKind,
        at now: Date,
        calendar: Calendar,
        timeZone: TimeZone
    ) -> [(style: DisplayTokenStyle, label: String)] {
        styleOptions(for: token).map { style in
            (style, stylePreviewText(style, for: token, at: now, calendar: calendar, timeZone: timeZone))
        }
    }

    private func stylePreviewText(
        _ style: DisplayTokenStyle,
        for token: DisplayTokenKind,
        at now: Date,
        calendar: Calendar,
        timeZone: TimeZone
    ) -> String {
        switch token {
        case .date, .time, .weekday:
            let sample = clockRenderer.renderPreview(
                token: token,
                style: style,
                now: now,
                locale: AppLocalization.locale,
                calendar: calendar,
                timeZone: timeZone
            )
            switch (token, style) {
            case (.weekday, .short):
                return LF("%@ (Localized)", sample)
            case (.weekday, .chineseWeekday):
                return LF("%@ (Fixed)", sample)
            default:
                return sample
            }
        case .lunar:
            let lunarService = LunarService()
            let lunarDescriptor = lunarService.describe(date: now, timeZone: timeZone)
            let lunarStyle: LunarDisplayStyle
            switch style {
            case .short:
                lunarStyle = .day
            case .chineseMonthDay:
                lunarStyle = .monthDay
            case .full:
                lunarStyle = .yearMonthDay
            default:
                lunarStyle = .day
            }
            return lunarDescriptor.displayText(style: lunarStyle)
        case .holiday:
            let factory = CalendarDayFactory(calendar: calendar, registry: .live)
            let day = try? factory.makeDay(for: now, displayedMonth: now, preferences: store.menuBarPreferences)
            return day?.badges.first?.text ?? L("Holiday")
        case .weather:
            var sample = preferences
            sample.showWeather = true
            sample.tokens = [DisplayTokenPreference(token: .weather, isEnabled: true, order: 0, style: style)]
            return MenuBarViewModel.menuBarWeatherText(for: Self.previewWeatherDescriptor, preferences: sample) ?? L("Weather")
        }
    }

    private func tokenDisplayName(_ token: DisplayTokenKind) -> String {
        switch token {
        case .date:
            L("Date")
        case .time:
            L("Time")
        case .weekday:
            L("Weekday")
        case .lunar:
            L("Lunar")
        case .holiday:
            L("Holiday")
        case .weather:
            L("Weather")
        }
    }

}

private extension Color {
    init(menuBarHex hex: String) {
        self.init(nsColor: NSColor(menuBarHex: hex) ?? .labelColor)
    }

    func menuBarHexString() -> String? {
        NSColor(self).menuBarHexString()
    }
}
