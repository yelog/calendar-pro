import AppKit
import SwiftUI

struct GeneralSettingsView: View {
    @ObservedObject var store: SettingsStore
    let shortcutController: GlobalShortcutController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                GeneralSettingsSection(L("App")) {
                    launchAtLogin.settingsTarget("startup")
                    Divider()
                    GeneralSettingsRow(title: L("App Language")) {
                        Picker(L("App Language"), selection: Binding(
                            get: { store.appLanguage }, set: store.setAppLanguage
                        )) {
                            Text(L("Follow System")).tag(AppLanguage.followSystem)
                            Text(L("Simplified Chinese")).tag(AppLanguage.simplifiedChinese)
                            Text(L("English")).tag(AppLanguage.english)
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    .settingsTarget("language")
                    Divider()
                    TimeZoneSettings(store: store).settingsTarget("zone")
                }
                GeneralSettingsSection(L("Privacy")) {
                    GeneralSettingsRow(
                        title: L("Hide event and reminder titles"),
                        description: L("Hide titles in the menu bar, calendar panel, search results, and notifications. Event alerts also hide locations. Details and editors still show them.")
                    ) {
                        Toggle(L("Hide event and reminder titles"), isOn: Binding(
                            get: { store.menuBarPreferences.hideMeetingTitles },
                            set: store.setHideMeetingTitles
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityIdentifier("settings-hideMeetingTitles")
                    }
                }
                .settingsTarget("privacy")
                GlobalShortcutSettingsView(controller: shortcutController)
                    .settingsTarget("shortcuts")
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .accessibilityIdentifier("settings-general-scroll")
    }

    private var launchAtLogin: some View {
        GeneralSettingsRow(title: L("Launch at Login")) {
            Toggle(L("Launch at Login"), isOn: Binding(
                get: { store.launchAtLoginEnabled },
                set: store.setLaunchAtLoginEnabled
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .help(L("Launch at Login Description"))
        } detail: {
            if store.launchAtLoginStatus == .requiresApproval || store.launchAtLoginStatus == .unavailable {
                HStack {
                    Text(store.launchAtLoginStatus.detailText ?? "")
                    Spacer()
                    if store.launchAtLoginStatus == .requiresApproval {
                        Button(L("Open System Settings")) {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            if let message = store.launchAtLoginStatusMessage {
                Text(message).font(.callout).foregroundStyle(.red)
            }
        }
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
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let time = context.date.formatted(Date.FormatStyle(
                time: .shortened, locale: locale, calendar: calendar, timeZone: timeZone
            ))
            GeneralSettingsRow(
                title: L("Time Zone"),
                description: "\(timeZone.identifier)  ·  \(time)"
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
            }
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

struct WeatherSettingsView: View {
    @EnvironmentObject private var navigation: SettingsNavigation
    @ObservedObject var store: SettingsStore
    @State private var searchText = ""
    @State private var searchResults: [CitySearchResult] = []
    @State private var searchIssue: CitySearchOutcome.Issue?
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?

    private let citySearchService = CitySearchService()
    private let qWeatherDeveloperConsoleURL = URL(string: "https://console.qweather.com/")!

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                GeneralSettingsSection(L("Weather Display")) {
                    GeneralSettingsRow(title: L("Enable Weather"), description: L("Weather Display Hint")) {
                        Toggle(L("Enable Weather"), isOn: Binding(
                            get: { store.menuBarPreferences.showWeather },
                            set: store.setShowWeather
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityIdentifier("settings-weather-enabled")
                    }
                    Divider()
                    GeneralSettingsRow(title: L("Show weather on calendar")) {
                        Toggle(L("Show weather on calendar"), isOn: Binding(
                            get: { store.showsCalendarWeather },
                            set: store.setShowsCalendarWeather
                        ))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .disabled(!store.menuBarPreferences.showWeather)
                        .accessibilityIdentifier("settings-grid-weather")
                    }
                    Divider()
                    GeneralSettingsRow(title: L("Menu Bar Weather")) {
                        Button {
                            navigation.open(.menuBar, target: "order-weather", from: "weather")
                        } label: {
                            HStack(spacing: 5) {
                                Text(L("Display Items"))
                                Image(systemName: "chevron.right").imageScale(.small)
                            }
                        }
                        .buttonStyle(.link)
                    }
                }
                .settingsTarget("weather")
                locationSection.settingsTarget("location")
                providerSection.settingsTarget("service")
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .onDisappear { cancelSearch() }
        .onChange(of: store.menuBarPreferences.locationMode) { cancelSearch() }
        .onChange(of: searchText) { cancelSearch() }
    }

    private var locationSection: some View {
        GeneralSettingsSection(L("Weather Location")) {
            GeneralSettingsRow(
                title: L("Location Source"),
                description: store.menuBarPreferences.locationMode == .automatic ? L("Automatic Location Hint") : ""
            ) {
                Picker(L("Location Source"), selection: locationModeBinding) {
                    Text(L("Automatic")).tag(LocationMode.automatic)
                    Text(L("Manual")).tag(LocationMode.manual)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 210, alignment: .trailing)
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
                    } else {
                        Text(L("Select a city in Weather settings to see the forecast."))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.bottom, 14)
            }
        }
    }

    private var providerSection: some View {
        GeneralSettingsSection(L("Weather Service")) {
            GeneralSettingsRow(
                title: L("Weather Provider"),
                description: L("Weather Provider Description")
            ) {
                Picker(L("Weather Provider"), selection: weatherProviderBinding) {
                    ForEach(WeatherProvider.allCases, id: \.self) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 210, alignment: .trailing)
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
                .padding(.bottom, 14)
            }


        }
    }

    private func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        isSearching = false
        searchIssue = nil
        searchResults = []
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
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 3)
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.72), in: .rect(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(.separator.opacity(0.45), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct GeneralSettingsRow<Control: View, Detail: View>: View {
    let title: String
    let description: String
    let control: Control
    let detail: Detail

    init(
        title: String,
        description: String = "",
        @ViewBuilder control: () -> Control,
        @ViewBuilder detail: () -> Detail = { EmptyView() }
    ) {
        self.title = title
        self.description = description
        self.control = control()
        self.detail = detail()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body).fixedSize(horizontal: false, vertical: true)
                    if !description.isEmpty {
                        Text(description)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                control
            }
            detail
        }
        .padding(.vertical, 9)
        .frame(minHeight: 44)
    }
}
