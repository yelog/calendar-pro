import SwiftUI

struct AboutSettingsView: View {
    @State private var autoCheckUpdates = UpdateChecker.defaultAutoCheckUpdatesEnabled(userDefaults: .standard)
    @State private var updateChannel = UpdateChecker.shared.selectedUpdateChannel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                GeneralSettingsSection(L("Application Information")) {
                    HStack(spacing: 12) {
                        if let icon = NSApp.applicationIconImage {
                            Image(nsImage: icon)
                                .resizable()
                                .frame(width: 52, height: 52)
                                .accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Calendar Pro")
                                .font(.title3.weight(.semibold))
                            Text(verbatim: "v\(version)  ·  Yelog")
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        Spacer()
                        Button(L("Check for Updates")) {
                            // Sparkle presents progress, results, and failures in its own window.
                            UpdateChecker.shared.checkForUpdates()
                        }
                        .accessibilityIdentifier("settings-check-updates")
                    }
                    .padding(.vertical, 12)
                }

                GeneralSettingsSection(L("Updates")) {
                    GeneralSettingsRow(title: L("Check Automatically for Updates")) {
                        Toggle(L("Check Automatically for Updates"), isOn: $autoCheckUpdates)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .onChange(of: autoCheckUpdates) {
                                UpdateChecker.shared.automaticallyChecksForUpdates = autoCheckUpdates
                            }
                    }
                    Divider()
                    GeneralSettingsRow(title: L("Update Channel"), description: L("Update Channel Description")) {
                        Picker(L("Update Channel"), selection: $updateChannel) {
                            ForEach(UpdateChannel.allCases, id: \.self) { channel in
                                Text(channel.title).tag(channel)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .fixedSize()
                        .onChange(of: updateChannel) {
                            UpdateChecker.shared.selectedUpdateChannel = updateChannel
                        }
                    }
                }
                .settingsTarget("updates")

                GeneralSettingsSection(L("Contact and Support")) {
                    link(title: L("Project and Support"), label: L("Star on GitHub"),
                         destination: "https://github.com/yelog/calendar-pro")
                    Divider()
                    link(title: L("Send Feedback"), label: L("Email"),
                         destination: "mailto:yelogeek@gmail.com")
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    @ViewBuilder
    private func link(title: String, label: String, destination: String) -> some View {
        if let url = URL(string: destination) {
            GeneralSettingsRow(title: title) {
                Link(destination: url) {
                    HStack(spacing: 4) {
                        Text(label)
                        Image(systemName: "arrow.up.forward").imageScale(.small)
                    }
                }
            }
        }
    }
}
