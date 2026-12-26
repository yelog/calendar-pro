import SwiftUI

struct GeneralSettingsView: View {
    @ObservedObject var store: SettingsStore
    let shortcutController: GlobalShortcutController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                GeneralSettingsSection(L("App")) {
                    GeneralSettingsRow(
                        title: L("App Language"),
                        description: L("App Language Description")
                    ) {
                        Picker(L("App Language"), selection: appLanguageBinding) {
                            Text(L("Follow System")).tag(AppLanguage.followSystem)
                            Text(L("Simplified Chinese")).tag(AppLanguage.simplifiedChinese)
                            Text(L("English")).tag(AppLanguage.english)
                        }
                        .labelsHidden()
                        .frame(width: 210)
                    }

                    Divider()

                    GeneralSettingsRow(
                        title: L("Launch at Login"),
                        description: L("Launch at Login Description")
                    ) {
                        Toggle(L("Launch at Login"), isOn: launchAtLoginBinding)
                            .labelsHidden()
                    } detail: {
                        VStack(alignment: .leading, spacing: 6) {
                            if let detail = launchAtLoginDetail {
                                Text(detail)
                            }

                            if let statusMessage = store.launchAtLoginStatusMessage {
                                Text(statusMessage)
                                    .foregroundStyle(.red)
                            }
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }

                    Divider()

                    TimeZoneSettings(store: store)

                    Divider()

                    GeneralSettingsRow(
                        title: L("Hide event and reminder titles"),
                        description: L("Hide titles in the menu bar, calendar panel, search results, and notifications. Event alerts also hide locations. Details and editors still show them.")
                    ) {
                        Toggle(L("Hide event and reminder titles"), isOn: Binding(
                            get: { store.menuBarPreferences.hideMeetingTitles },
                            set: store.setHideMeetingTitles
                        ))
                        .labelsHidden()
                        .accessibilityIdentifier("settings-hideMeetingTitles")
                    }
                }

                PanelLayoutSettings(store: store)

                if store.menuBarPreferences.showWeather {
                    GeneralSettingsSection(L("Weather")) {
                        WeatherLocationSettings(store: store)
                    }
                }

                GlobalShortcutSettingsView(controller: shortcutController)

                SmartEntrySettingsView(store: store.smartEntry)
                    .id("smart-entry-settings")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .accessibilityIdentifier("settings-general-scroll")
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { store.launchAtLoginEnabled },
            set: { store.setLaunchAtLoginEnabled($0) }
        )
    }

    private var appLanguageBinding: Binding<AppLanguage> {
        Binding(
            get: { store.appLanguage },
            set: { store.setAppLanguage($0) }
        )
    }

    private var launchAtLoginDetail: String? {
        store.launchAtLoginStatus.detailText
    }
}

struct CalendarDisplaySettingsView: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 16) {
                displayControls
                    .frame(maxWidth: 240, alignment: .leading)
                SettingsCalendarPreview(store: store)
                    .frame(width: PopoverSurfaceMetrics.calendarWidth(compact: false))
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var displayControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Week Starts On"))
                Picker(L("Week Starts On"), selection: Binding(
                    get: { store.menuBarPreferences.weekStart },
                    set: { day in Task { @MainActor in store.setWeekStart(day) } }
                )) {
                    Text(L("Monday")).tag(WeekStart.monday)
                    Text(L("Sunday")).tag(WeekStart.sunday)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Panel Width"))
                Picker(L("Panel Width"), selection: Binding(
                    get: { store.menuBarPreferences.compactPopover },
                    // Resizing the open calendar must wait for the segmented control to finish updating.
                    set: { compact in Task { @MainActor in store.setCompactPopover(compact) } }
                )) {
                    Text(L("Standard")).tag(false)
                    Text(L("Compact")).tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .accessibilityIdentifier("settings-compactPopover")
            }
            Divider()
            Toggle(L("Always show six weeks"), isOn: Binding(
                get: { store.menuBarPreferences.fixedSixWeeks },
                set: store.setFixedSixWeeks
            ))
            .accessibilityIdentifier("settings-fixedSixWeeks")
            Toggle(L("Highlight Weekends"), isOn: Binding(
                get: { store.menuBarPreferences.highlightWeekends },
                set: store.setHighlightWeekends
            ))
            Toggle(L("Show event and reminder markers"), isOn: Binding(
                get: { store.menuBarPreferences.showDayMarkers },
                set: store.setShowDayMarkers
            ))
            .accessibilityIdentifier("settings-showDayMarkers")
            if LocaleFeatureAvailability.showLunarFeatures {
                Toggle(L("Show lunar dates"), isOn: Binding(
                    get: { store.menuBarPreferences.showGridLunar },
                    set: store.setShowGridLunar
                ))
                .accessibilityIdentifier("settings-showGridLunar")
            }
            Divider()
            Button(L("Restore Defaults"), action: store.resetCalendarDisplay)
                .accessibilityIdentifier("settings-resetCalendarDisplay")
        }
        .toggleStyle(.checkbox)
    }
}

struct SettingsCalendarPreview: View {
    @ObservedObject var store: SettingsStore
    var previewsTheme = false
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
                if previewsTheme {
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
                } else {
                    Button {
                        preview.showPreviousMonth(using: calendar)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .themeActionButton()
                    .accessibilityLabel(L("Previous Month"))
                    Spacer()
                    Text(verbatim: monthTitle).font(.headline)
                    Spacer()
                    Button {
                        preview.showNextMonth(using: calendar)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .themeActionButton()
                    .accessibilityLabel(L("Next Month"))
                }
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
        .themePanelBackground(material: previewsTheme ? .thinMaterial : .thickMaterial) {
            RoundedRectangle(cornerRadius: PopoverSurfaceMetrics.cornerRadius, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        }
        .background {
            // This preview sits in an opaque settings window, not a translucent NSPopover.
            if previewsTheme && usesLiquidGlass {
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

private struct TimeZoneSettings: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone
    @ObservedObject var store: SettingsStore
    @State private var isShowingPicker = false
    @State private var searchText = ""

    private var locale: Locale { AppLocalization.locale }

    var body: some View {
        GeneralSettingsRow(
            title: L("Time Zone"),
            description: L("Time Zone Description")
        ) {
            Button {
                searchText = ""
                isShowingPicker = true
            } label: {
                HStack(spacing: 8) {
                    Text(selectionTitle)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                }
                .frame(width: 190, alignment: .leading)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("timeZonePicker")
            .popover(isPresented: $isShowingPicker, arrowEdge: .bottom) {
                timeZonePicker
            }
        } detail: {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(AppTimeZoneCatalog.localizedName(for: timeZone.identifier, locale: locale)) · \(timeZone.identifier)")
                    .textSelection(.enabled)

                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack(spacing: 6) {
                        Text(L("Current Time"))
                        Text(Date.FormatStyle(
                            date: .abbreviated,
                            time: .standard,
                            locale: locale,
                            calendar: calendar,
                            timeZone: timeZone
                        ).format(context.date))
                        .monospacedDigit()
                    }
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
    }

    private var selectionTitle: String {
        guard let identifier = store.timeZoneIdentifier else { return L("Follow System") }
        return AppTimeZoneCatalog.localizedName(for: identifier, locale: locale)
    }

    private var timeZonePicker: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            timeZonePickerContent(at: context.date)
        }
    }

    private func timeZonePickerContent(at date: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(L("Search Time Zones"), text: $searchText)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("timeZoneSearch")

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    timeZoneOption(identifier: nil, at: date)

                    Divider()
                        .padding(.vertical, 4)

                    let identifiers = AppTimeZoneCatalog.matchingIdentifiers(query: searchText, locale: locale, at: date)
                    if identifiers.isEmpty {
                        Text(L("No Time Zones Found"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .padding(8)
                    }
                    ForEach(identifiers, id: \.self) { identifier in
                        timeZoneOption(identifier: identifier, at: date)
                    }
                }
            }
            .frame(height: 340)
        }
        .padding(14)
        .frame(width: 390)
    }

    private func timeZoneOption(identifier: String?, at date: Date) -> some View {
        let resolvedIdentifier = identifier ?? TimeZone.current.identifier
        let resolvedTimeZone = TimeZone(identifier: resolvedIdentifier) ?? .autoupdatingCurrent
        let isSelected = store.timeZoneIdentifier == identifier
        return Button {
            store.setTimeZoneIdentifier(identifier)
            isShowingPicker = false
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(identifier == nil ? L("Follow System") : AppTimeZoneCatalog.localizedName(for: resolvedIdentifier, locale: locale))
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(resolvedIdentifier)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
                Text(AppTimeZoneCatalog.utcOffsetText(for: resolvedTimeZone, at: date))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 66, alignment: .trailing)
                    .accessibilityIdentifier("timeZoneOffset-\(identifier ?? "system")")
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 12)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? Color.accentColor.opacity(0.08) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("timeZoneOption-\(identifier ?? "system")")
    }
}

private struct WeatherLocationSettings: View {
    @ObservedObject var store: SettingsStore
    @State private var searchText = ""
    @State private var searchResults: [CitySearchResult] = []
    @State private var searchIssue: CitySearchOutcome.Issue?
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?

    private let citySearchService = CitySearchService()
    private let qWeatherDeveloperConsoleURL = URL(string: "https://console.qweather.com/")!

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GeneralSettingsRow(
                title: L("Weather Provider"),
                description: L("Weather Provider Description")
            ) {
                Picker("", selection: weatherProviderBinding) {
                    ForEach(WeatherProvider.allCases, id: \.self) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 210)
                .accessibilityIdentifier("weatherProviderPicker")
            }

            if store.menuBarPreferences.weatherProvider == .qWeather {
                VStack(alignment: .leading, spacing: 8) {
                    TextField(L("QWeather API Host"), text: qWeatherAPIHostBinding)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))

                    SecureField(L("QWeather API Key"), text: qWeatherAPIKeyBinding)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))

                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("QWeather Setup Description"))

                        Link(L("Open QWeather Developer Console"), destination: qWeatherDeveloperConsoleURL)

                        Text(L("QWeather Host Help"))
                        Text(L("QWeather Key Help"))
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                }
                .padding(.leading, 16)
            }

            Divider()

            GeneralSettingsRow(
                title: L("Location Source"),
                description: L("Location Source Description")
            ) {
                Picker("", selection: locationModeBinding) {
                    Text(L("Automatic")).tag(LocationMode.automatic)
                    Text(L("Manual")).tag(LocationMode.manual)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 210)
            }

            if store.menuBarPreferences.locationMode == .manual {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField(L("Search city…"), text: $searchText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .onSubmit { performSearch() }

                        Button {
                            performSearch()
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.bordered)
                        .disabled(searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching)
                    }

                    if isSearching {
                        ProgressView()
                            .controlSize(.small)
                    }

                    if let searchIssue, !isSearching {
                        HStack(spacing: 5) {
                            Image(systemName: searchIssue == .failed ? "wifi.exclamationmark" : "magnifyingglass")
                                .font(.system(size: 10))
                            Text(searchIssueText(searchIssue))
                                .font(.system(size: 11))
                        }
                        .foregroundStyle(searchIssue == .failed ? .red : .secondary)
                    }

                    if !searchResults.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(searchResults) { result in
                                Button {
                                    store.setManualLocation(result.toWeatherLocation)
                                    searchResults = []
                                    searchIssue = nil
                                    searchText = ""
                                } label: {
                                    HStack {
                                        Text(result.displayName)
                                            .font(.system(size: 12))
                                            .foregroundStyle(.primary)
                                        Spacer()
                                        if isSelected(result) {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(.blue)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .padding(.vertical, 4)
                                .padding(.horizontal, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(isSelected(result) ? Color.accentColor.opacity(0.08) : Color.clear)
                                )
                            }
                        }
                        .padding(.vertical, 4)
                        .padding(.horizontal, 2)
                    }

                    if let location = store.menuBarPreferences.manualLocation {
                        HStack(spacing: 4) {
                            Image(systemName: "mappin.and.ellipse")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                            Text(locationLabel(location))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.leading, 16)
            }
        }
    }

    private func locationLabel(_ location: WeatherLocation) -> String {
        L("Current: %@").replacingOccurrences(of: "%@", with: location.name)
    }

    private func performSearch() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }

        searchTask?.cancel()
        searchTask = Task {
            isSearching = true
            searchIssue = nil
            let outcome = await citySearchService.searchDetailed(query: query)
            guard !Task.isCancelled else { return }
            isSearching = false
            searchResults = outcome.results
            searchIssue = outcome.issue
        }
    }

    private func searchIssueText(_ issue: CitySearchOutcome.Issue) -> String {
        switch issue {
        case .noResults:
            return L("No cities found")
        case .failed:
            return L("Unable to search cities")
        }
    }

    private func isSelected(_ result: CitySearchResult) -> Bool {
        guard let location = store.menuBarPreferences.manualLocation else { return false }
        return abs(result.latitude - location.latitude) < 0.001
            && abs(result.longitude - location.longitude) < 0.001
    }

    private var locationModeBinding: Binding<LocationMode> {
        Binding(
            get: { store.menuBarPreferences.locationMode },
            set: { store.setLocationMode($0) }
        )
    }

    private var weatherProviderBinding: Binding<WeatherProvider> {
        Binding(
            get: { store.menuBarPreferences.weatherProvider },
            set: { store.setWeatherProvider($0) }
        )
    }

    private var qWeatherAPIHostBinding: Binding<String> {
        Binding(
            get: { store.menuBarPreferences.qWeatherAPIHost },
            set: { store.setQWeatherAPIHost($0) }
        )
    }

    private var qWeatherAPIKeyBinding: Binding<String> {
        Binding(
            get: { store.menuBarPreferences.qWeatherAPIKey },
            set: { store.setQWeatherAPIKey($0) }
        )
    }
}

struct GeneralSettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.52))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.22), lineWidth: 1)
            )
        }
    }
}

struct GeneralSettingsRow<Control: View, Detail: View>: View {
    let title: String
    let description: String
    @ViewBuilder let control: Control
    @ViewBuilder let detail: Detail

    init(
        title: String,
        description: String,
        @ViewBuilder control: () -> Control,
        @ViewBuilder detail: () -> Detail = { EmptyView() }
    ) {
        self.title = title
        self.description = description
        self.control = control()
        self.detail = detail()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))

                    Text(description)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 16)

                control
            }

            detail
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}
