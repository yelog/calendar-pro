import SwiftUI

struct RegionSettingsView: View {
    @ObservedObject var viewModel: RegionSettingsViewModel
    @State private var expandedRegion: String?
    @State private var pendingRemoval: RegionSettingsViewModel.RegionOption?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                GeneralSettingsSection(L("My work region")) {
                    workRegion
                }
                .settingsTarget("workRegion")
                GeneralSettingsSection(L("Regions")) {
                    ForEach(viewModel.availableRegions) { region in
                        if region.id != viewModel.availableRegions.first?.id { Divider() }
                        regionRow(region)
                    }
                }
                .settingsTarget("regions")
                GeneralSettingsSection(L("Holiday Data")) {
                    refresh
                }
                .settingsTarget("holidayData")
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .alert(
            pendingRemoval.map { LF("Disable %@?", $0.displayName) } ?? "",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ),
            presenting: pendingRemoval
        ) { region in
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Disable")) {
                viewModel.setRegionEnabled(false, regionID: region.id)
                if expandedRegion == region.id { expandedRegion = nil }
            }
        } message: { _ in
            if let id = viewModel.nextWorkRegionID {
                let name = viewModel.availableRegions.first { $0.id == id }?.displayName ?? id
                Text(LF("%@ will become your work region for days off and holiday countdowns.", name))
            } else {
                Text(L("No work region will remain. Regional days off and holiday countdowns will stop appearing."))
            }
        }
    }

    @ViewBuilder private var workRegion: some View {
        if let workRegionID = viewModel.workRegionID {
            GeneralSettingsRow(
                title: L("Work region"),
                description: L("Only this region determines days off and holiday countdowns. Other regions are labeled for reference.")
            ) {
                Picker(L("Work region"), selection: Binding(
                    get: { workRegionID },
                    set: viewModel.setWorkRegion
                )) {
                    ForEach(viewModel.availableRegions.filter(\.isEnabled)) { region in
                        Text(region.displayName).tag(region.id)
                    }
                }
                .labelsHidden()
                .frame(width: 180, alignment: .trailing)
                .accessibilityIdentifier("work-region-picker")
            }
        } else {
            GeneralSettingsRow(title: L("Work region"), description: L("Enable a region below to set your work region.")) {
                Text(L("Not set")).foregroundStyle(.secondary)
            }
        }
    }

    private func regionRow(_ region: RegionSettingsViewModel.RegionOption) -> some View {
        let expanded = region.id == expandedRegion
        let title = region.id == viewModel.workRegionID ? LF("%@ · Work region", region.displayName) : region.displayName
        return GeneralSettingsRow(title: title) {
            HStack(spacing: 14) {
                if region.isEnabled {
                    Button {
                        expandedRegion = expanded ? nil : region.id
                    } label: {
                        HStack(spacing: 4) {
                            Text(expanded ? L("Collapse") : L("Holiday categories"))
                            Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption)
                        }
                    }
                    .buttonStyle(.link)
                    .accessibilityLabel(LF("Holiday categories for %@", region.displayName))
                    .accessibilityValue(expanded ? L("Expanded") : L("Collapsed"))
                }
                Toggle(LF("Enable %@", region.displayName), isOn: Binding(
                    get: { region.isEnabled },
                    set: { enabled in
                        if !enabled && region.id == viewModel.workRegionID {
                            pendingRemoval = region
                        } else {
                            viewModel.setRegionEnabled(enabled, regionID: region.id)
                            if enabled { expandedRegion = region.id }
                            else if expanded { expandedRegion = nil }
                        }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityIdentifier("region-\(region.id)")
            }
        } detail: {
            if region.isEnabled && expanded {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 18) { categories(region) }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 10) { categories(region) }
                }
            }
        }
    }

    private func categories(_ region: RegionSettingsViewModel.RegionOption) -> some View {
        ForEach(region.holidaySets) { category in
            Toggle(category.displayName, isOn: Binding(
                get: { category.isEnabled },
                set: { viewModel.setHolidaySetEnabled($0, holidaySetID: category.id) }
            ))
            .toggleStyle(.checkbox)
        }
    }

    private var refresh: some View {
        GeneralSettingsRow(
            title: viewModel.isRefreshingFeed ? L("Refreshing holiday data…") : viewModel.refreshStatusMessage,
            description: viewModel.canRefreshRemoteFeed
                ? L("If an update fails, Calendar Pro uses cached data or the built-in holidays.")
                : L("No remote configured")
        ) {
            HStack {
                if viewModel.isRefreshingFeed { ProgressView().controlSize(.small) }
                Button(L("Manual Refresh")) {
                    Task { await viewModel.refreshHolidayFeed() }
                }
                .disabled(!viewModel.canRefreshRemoteFeed || viewModel.isRefreshingFeed)
            }
        }
    }
}
