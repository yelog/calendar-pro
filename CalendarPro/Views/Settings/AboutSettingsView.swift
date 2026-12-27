import SwiftUI

struct AboutSettingsView: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone
    @ObservedObject private var updates = UpdateChecker.shared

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
                        Button(actionTitle) { updates.checkForUpdates() }
                            .disabled(!updates.canCheckForUpdates)
                            .accessibilityIdentifier("settings-check-updates")
                    }
                    .padding(.vertical, 12)
                    updateStatus
                }
                .settingsTarget("updates")

                GeneralSettingsSection(L("Updates")) {
                    GeneralSettingsRow(
                        title: L("Check Automatically for Updates"),
                        description: L("Automatic Update Check Description")
                    ) {
                        Toggle(L("Check Automatically for Updates"), isOn: $updates.automaticallyChecksForUpdates)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .accessibilityIdentifier("settings-auto-check-updates")
                    }
                    Divider()
                    GeneralSettingsRow(
                        title: L("Automatically Download and Install Updates"),
                        description: updates.automaticallyChecksForUpdates
                            ? L("Automatic Installation Description") : L("Automatic Installation Requires Checks")
                    ) {
                        Toggle(L("Automatically Download and Install Updates"), isOn: $updates.automaticallyDownloadsUpdates)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .disabled(!updates.automaticallyChecksForUpdates)
                            .accessibilityIdentifier("settings-auto-install-updates")
                    }
                    Divider()
                    GeneralSettingsRow(title: L("Update Channel"), description: channelDescription) {
                        Picker(L("Update Channel"), selection: Binding(
                            get: { updates.selectedUpdateChannel },
                            set: { channel in Task { @MainActor in updates.selectedUpdateChannel = channel } }
                        )) {
                            ForEach(UpdateChannel.allCases, id: \.self) { channel in
                                Text(channel.title).tag(channel)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .fixedSize()
                        .disabled(!updates.canChangeChannel)
                        .accessibilityIdentifier("settings-update-channel")
                    }
                }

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

    private var updateStatus: some View {
        HStack(spacing: 8) {
            if case .checking = updates.status {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                if let statusText {
                    Text(statusText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings-update-status")
                }
                if let date = updates.lastSuccessfulCheck {
                    let formatted = date.formatted(Date.FormatStyle(
                        date: .abbreviated, time: .shortened, locale: AppLocalization.locale,
                        calendar: calendar, timeZone: timeZone
                    ))
                    Text(LF("Last successful check %@", formatted))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings-update-last-success")
                }
            }
            Spacer()
            switch updates.status {
            case .failed, .installFailed, .unavailable:
                let label = updates.selectedUpdateChannel == .stable
                    ? L("Download Stable on GitHub") : L("View Beta Releases on GitHub")
                externalLink(label, to: updates.releasePageURL)
                    .accessibilityIdentifier("settings-update-download")
            default:
                EmptyView()
            }
        }
        .padding(.bottom, 12)
    }

    private var statusText: String? {
        switch updates.status {
        case .idle:
            return updates.lastSuccessfulCheck == nil ? L("No update checks yet") : nil
        case .checking:
            return L("Checking for updates…")
        case .upToDate:
            return L("Calendar Pro is up to date")
        case let .available(version, size):
            let title = LF("Version %@ is available", version)
            guard size > 0 else { return title }
            let fileSize = size.formatted(.byteCount(style: .file).locale(AppLocalization.locale))
            return "\(title)  ·  \(fileSize)"
        case let .ready(version):
            return LF("Version %@ will install on quit", version)
        case let .skipped(version):
            return LF("Skipped version %@", version)
        case .unavailable:
            return L("No compatible update on this channel")
        case .failed:
            return L("Update Check Failed")
        case .installFailed:
            return L("Update Installation Failed")
        case .postponed:
            return L("Update Relaunch Deferred Inline")
        }
    }

    private var actionTitle: String {
        switch updates.status {
        case .available, .ready: L("View Update")
        case .failed, .installFailed, .postponed: L("Retry")
        default: L("Check for Updates")
        }
    }

    private var channelDescription: String {
        if updates.status == .checking { return L("Checking for updates…") }
        if !updates.canChangeChannel { return L("Update Channel Busy") }
        return updates.selectedUpdateChannel == .beta
            ? L("Beta Update Channel Description") : L("Update Channel Description")
    }

    @ViewBuilder
    private func link(title: String, label: String, destination: String) -> some View {
        if let url = URL(string: destination) {
            GeneralSettingsRow(title: title) {
                externalLink(label, to: url)
            }
        }
    }

    private func externalLink(_ label: String, to url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 4) {
                Text(label)
                Image(systemName: "arrow.up.forward").imageScale(.small)
            }
        }
    }
}
