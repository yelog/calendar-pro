import SwiftUI

struct MenuBarSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone
    @ObservedObject var store: SettingsStore
    @State private var availableWidth: CGFloat = .zero

    private let clockRenderer = ClockRenderService()
    private let textImageRenderer = MenuBarTextImageRenderer()

    var body: some View {
        VStack(spacing: 0) {
            GroupBox(L("Menu Bar Preview")) {
                if store.menuBarPreferences.requiresSecondRefresh {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        previewMenuBarText(at: context.date)
                    }
                } else {
                    TimelineView(.everyMinute) { context in
                        previewMenuBarText(at: context.date)
                    }
                }
            }
            .padding(.horizontal, 30)
            .padding(.top, 16)

            settingsContent
        }
    }

    private var settingsContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox(L("Upcoming Meetings")) {
                    upcomingIndicatorSection
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                GroupBox(L("Font Style")) {
                    fontStyleControls
                }

                GroupBox(L("Basic Settings")) {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(L("Show tomorrow's make-up workday and holidays within 7 days"), isOn: Binding(
                            get: { store.menuBarPreferences.showHolidayCountdown },
                            set: store.setShowHolidayCountdown
                        ))
                        .toggleStyle(.checkbox)
                        if usesCompactLayout {
                            Text(L("Separator"))

                            TextField(L("Space"), text: separatorBinding)
                                .textFieldStyle(.roundedBorder)
                                .frame(maxWidth: 120, alignment: .leading)
                        } else {
                            HStack {
                                Text(L("Separator"))
                                Spacer()
                                TextField(L("Space"), text: separatorBinding)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 80)
                            }
                        }
                    }
                }

                GroupBox(L("Display Items")) {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(sortedTokens) { token in
                            let weatherControlsDisabled = token.token == .weather && !store.menuBarPreferences.showWeather

                            if usesCompactLayout {
                                VStack(alignment: .leading, spacing: 10) {
                                    Toggle(tokenDisplayName(token.token), isOn: enabledBinding(for: token.token))
                                        .toggleStyle(.checkbox)
                                        .disabled(weatherControlsDisabled)

                                    HStack(alignment: .center, spacing: 12) {
                                        if styleOptions(for: token.token).count > 1 {
                                            stylePicker(for: token.token)
                                                .frame(maxWidth: 160, alignment: .leading)
                                                .disabled(weatherControlsDisabled)
                                        }

                                        Spacer(minLength: 0)

                                        movementButtons(for: token)
                                    }

                                    if weatherControlsDisabled {
                                        Text(L("Enable Weather First"))
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            } else {
                                HStack(spacing: 12) {
                                    Toggle(tokenDisplayName(token.token), isOn: enabledBinding(for: token.token))
                                        .toggleStyle(.checkbox)
                                        .frame(width: 120, alignment: .leading)
                                        .disabled(weatherControlsDisabled)

                                    if styleOptions(for: token.token).count > 1 {
                                        stylePicker(for: token.token)
                                            .frame(width: 120)
                                            .disabled(weatherControlsDisabled)
                                    }

                                    if weatherControlsDisabled {
                                        Text(L("Enable Weather First"))
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer(minLength: 0)

                                    movementButtons(for: token)
                                }
                            }
                        }

                        pomodoroDisplayItem
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 30)
            .padding(.vertical, 24)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .preference(key: MenuBarSettingsContentWidthKey.self, value: proxy.size.width)
                }
            }
        }
        .onPreferenceChange(MenuBarSettingsContentWidthKey.self) { availableWidth = $0 }
    }

    private var showUpcomingIndicatorBinding: Binding<Bool> {
        Binding(
            get: { store.menuBarPreferences.showUpcomingIndicator },
            set: { store.setShowUpcomingIndicator($0) }
        )
    }

    private var upcomingReminderMinutesBinding: Binding<Int> {
        Binding(
            get: { store.menuBarPreferences.upcomingReminderMinutes },
            set: { store.setUpcomingReminderMinutes($0) }
        )
    }

    private var upcomingIndicatorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(L("Show Upcoming Indicator"), isOn: showUpcomingIndicatorBinding)
                .toggleStyle(.checkbox)

            Text(L("The indicator and quick join use Single Day sources, or Overview sources when Single Day is off."))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if store.menuBarPreferences.showUpcomingIndicator {
                Toggle(L("Meeting countdown in menu bar"), isOn: Binding(
                    get: { store.menuBarPreferences.showMeetingCountdown },
                    set: store.setShowMeetingCountdown
                ))
                HStack {
                    Text(L("Remind Before"))
                    Spacer()
                    Picker(L("Remind Before"), selection: upcomingReminderMinutesBinding) {
                        Text("5 \(L("minutes"))").tag(5)
                        Text("10 \(L("minutes"))").tag(10)
                        Text("15 \(L("minutes"))").tag(15)
                        Text("30 \(L("minutes"))").tag(30)
                        Text("60 \(L("minutes"))").tag(60)
                    }
                    .frame(width: 120)
                    .labelsHidden()
                }
            }
        }
    }

    private var sortedTokens: [DisplayTokenPreference] {
        store.menuBarPreferences.tokens.sorted { $0.order < $1.order }
    }

    private var separatorBinding: Binding<String> {
        Binding(
            get: { store.menuBarPreferences.separator },
            set: { store.setSeparator($0) }
        )
    }

    private var pomodoroEnabledBinding: Binding<Bool> {
        Binding(
            get: { store.pomodoroPreferences.isEnabled },
            set: { store.setPomodoroEnabled($0) }
        )
    }

    private var pomodoroStyleBinding: Binding<PomodoroMenuBarStyle> {
        Binding(
            get: { store.pomodoroPreferences.menuBarStyle },
            set: { store.setPomodoroMenuBarStyle($0) }
        )
    }

    private var usesCompactLayout: Bool {
        availableWidth > 0 && availableWidth < 500
    }

    func previewText(at now: Date, calendar: Calendar, timeZone: TimeZone) -> String {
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

        let pomodoroState = PomodoroTimerController.State(
            phase: .focus,
            remainingSeconds: 18 * 60 + 42,
            totalSeconds: PomodoroTimerController.focusDuration,
            completedFocusCount: 1,
            isPaused: false
        )

        let hint = MenuBarViewModel.holidayHintText(
            at: now, preferences: store.menuBarPreferences, calendar: calendar, registry: .live
        )
        let suffix = PomodoroMenuBarFormatter.suffix(for: pomodoroState, preferences: store.pomodoroPreferences)
        return [baseText, hint, suffix].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ")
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
        let text = previewText(at: date, calendar: calendar, timeZone: timeZone)
        let renderResult = textImageRenderer.render(text: text, style: textStyle, indicator: nil)

        return ScrollView(.horizontal) {
            previewImage(for: renderResult)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .accessibilityLabel(text)
        }
        .frame(height: 28)
        .background(previewBackgroundColor, in: .rect(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(previewBorderColor, lineWidth: 0.5)
        }
        .shadow(color: previewShadowColor, radius: 2, y: 1)
    }

    @ViewBuilder
    private func previewImage(for renderResult: MenuBarTextImageRenderResult) -> some View {
        let image = Image(nsImage: renderResult.image)

        if renderResult.usesTemplateColor {
            image
                .renderingMode(.template)
                .foregroundStyle(previewTemplateForegroundColor)
        } else {
            image
                .renderingMode(.original)
        }
    }

    private var previewBackgroundColor: Color {
        colorScheme == .dark
            ? Color(red: 0.16, green: 0.17, blue: 0.20)
            : Color.white
    }

    private var previewBorderColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.08)
    }

    private var previewShadowColor: Color {
        colorScheme == .dark
            ? Color.black.opacity(0.18)
            : Color.black.opacity(0.06)
    }

    private var previewTemplateForegroundColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.96)
            : Color.black.opacity(0.88)
    }

    private var fontStyleControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            if usesCompactLayout {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(L("Bold"), isOn: boldBinding)
                        .toggleStyle(.checkbox)

                    textColorControl
                    fillColorControl
                    resetStyleButton
                }
            } else {
                HStack(alignment: .center, spacing: 16) {
                    Toggle(L("Bold"), isOn: boldBinding)
                        .toggleStyle(.checkbox)

                    textColorControl
                    fillColorControl

                    Spacer(minLength: 0)

                    resetStyleButton
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var pomodoroDisplayItem: some View {
        Group {
            if usesCompactLayout {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(L("Pomodoro"), isOn: pomodoroEnabledBinding)
                        .toggleStyle(.checkbox)

                    pomodoroStylePicker

                    Text(L("Pomodoro Menu Bar Display Hint"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 12) {
                    Toggle(L("Pomodoro"), isOn: pomodoroEnabledBinding)
                        .toggleStyle(.checkbox)
                        .frame(width: 120, alignment: .leading)

                    pomodoroStylePicker
                        .frame(width: 120)

                    Text(L("Pomodoro Menu Bar Display Hint"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var pomodoroStylePicker: some View {
        Picker(L("Style"), selection: pomodoroStyleBinding) {
            ForEach(PomodoroMenuBarStyle.allCases) { style in
                Text(pomodoroStylePreview(style)).tag(style)
            }
        }
        .labelsHidden()
        .disabled(!store.pomodoroPreferences.isEnabled)
    }

    private func pomodoroStylePreview(_ style: PomodoroMenuBarStyle) -> String {
        let sampleState = PomodoroTimerController.State(
            phase: .focus,
            remainingSeconds: 18 * 60 + 42,
            totalSeconds: PomodoroTimerController.focusDuration,
            completedFocusCount: 1,
            isPaused: false
        )
        let prefs = PomodoroPreferences(isEnabled: true, menuBarStyle: style, reminders: .default)
        return PomodoroMenuBarFormatter.suffix(for: sampleState, preferences: prefs) ?? L("Countdown")
    }

    private var textColorControl: some View {
        HStack(spacing: 8) {
            Toggle(L("Custom Text Color"), isOn: customTextColorBinding)
                .toggleStyle(.checkbox)

            ColorPicker(L("Text Color"), selection: textColorBinding)
                .labelsHidden()
                .disabled(textStyle.foregroundColorHex == nil)
        }
    }

    private var fillColorControl: some View {
        HStack(spacing: 8) {
            Toggle(L("Filled Background"), isOn: filledBackgroundBinding)
                .toggleStyle(.checkbox)

            ColorPicker(L("Fill Color"), selection: fillColorBinding)
                .labelsHidden()
                .disabled(!textStyle.usesFilledBackground)
        }
    }

    private var resetStyleButton: some View {
        Button {
            store.resetMenuBarTextStyle()
        } label: {
            Image(systemName: "arrow.counterclockwise")
        }
        .buttonStyle(.borderless)
        .help(L("Reset Font Style"))
        .accessibilityLabel(L("Reset Font Style"))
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
            return weatherStylePreviewText(style)
        }
    }

    private func weatherStylePreviewText(_ style: DisplayTokenStyle) -> String {
        switch style {
        case .weatherConditionTemperature:
            return L("Weather Format Condition Temperature")
        case .weatherTemperaturePM25:
            return L("Weather Format Temperature PM25")
        case .weatherTemperatureAQI:
            return L("Weather Format Temperature AQI")
        case .weatherFeelsLike:
            return L("Weather Format Feels Like")
        case .weatherTemperature, .short:
            return L("Weather Format Temperature")
        default:
            return L("Weather Format Temperature")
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

    @ViewBuilder
    private func movementButtons(for token: DisplayTokenPreference) -> some View {
        HStack(spacing: 8) {
            Button {
                store.moveToken(token.token, by: -1)
            } label: {
                Image(systemName: "arrow.up")
            }
            .buttonStyle(.borderless)
            .disabled(token.order == 0)

            Button {
                store.moveToken(token.token, by: 1)
            } label: {
                Image(systemName: "arrow.down")
            }
            .buttonStyle(.borderless)
            .disabled(token.order == sortedTokens.count - 1)
        }
    }
}

private struct MenuBarSettingsContentWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = .zero

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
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
