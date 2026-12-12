import SwiftUI

struct RegionSettingsView: View {
    @ObservedObject var viewModel: RegionSettingsViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let workRegionID = viewModel.workRegionID {
                    GroupBox(L("My work region")) {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker(L("My work region"), selection: Binding(
                                get: { workRegionID },
                                set: viewModel.setWorkRegion
                            )) {
                                ForEach(viewModel.availableRegions.filter(\.isEnabled)) { region in
                                    Text(region.displayName).tag(region.id)
                                }
                            }
                            .labelsHidden()
                            .accessibilityIdentifier("work-region-picker")
                            Text(L("Only this region sets your days off. Other enabled regions are shown with their names."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                GroupBox(L("Holiday Data")) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(viewModel.refreshStatusMessage)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 12) {
                            Button {
                                Task {
                                    await viewModel.refreshHolidayFeed()
                                }
                            } label: {
                                if viewModel.isRefreshingFeed {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Text(L("Manual Refresh"))
                                }
                            }
                            .disabled(!viewModel.canRefreshRemoteFeed || viewModel.isRefreshingFeed)

                            Text(viewModel.canRefreshRemoteFeed ? L("Cache fallback") : L("No remote configured"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                ForEach(viewModel.availableRegions) { region in
                    GroupBox(region.displayName) {
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle(
                                LF("Enable %@", region.displayName),
                                isOn: Binding(
                                    get: { region.isEnabled },
                                    set: { viewModel.setRegionEnabled($0, regionID: region.id) }
                                )
                            )

                            if region.isEnabled {
                                Divider()

                                ForEach(region.holidaySets) { holidaySet in
                                    Toggle(
                                        holidaySet.displayName,
                                        isOn: Binding(
                                            get: { holidaySet.isEnabled },
                                            set: { viewModel.setHolidaySetEnabled($0, holidaySetID: holidaySet.id) }
                                        )
                                    )
                                    .toggleStyle(.checkbox)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 24)
        }
    }
}
