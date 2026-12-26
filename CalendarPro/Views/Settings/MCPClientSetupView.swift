import AppKit
import SwiftUI

struct MCPClientSetupView: View {
    let serviceEnabled: Bool
    @State private var store = MCPClientConfigStore()
    @State private var locations = MCPClientLocations()
    @State private var rows: [MCPClientConfiguration: MCPClientSnapshot] = [:]
    @State private var observation: MCPConfigObservation?
    @State private var reloadID = 0
    @State private var saving: MCPClientConfiguration?
    @State private var confirmation: Confirmation?
    @State private var change: MCPClientChange?
    @State private var failure: String?
    @State private var showManual = false
    @State private var showVerification = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("Status reflects the configuration file. Verify the connection in the client."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button {
                    failure = nil
                    reloadID += 1
                } label: {
                    Label(L("MCP Check Again"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(saving != nil)
                .accessibilityIdentifier("settings-mcp-refresh")
            }
            Divider()
            ForEach(MCPClientConfiguration.managed, id: \.self) { client in
                if let url = locations.url(for: client) {
                    clientRow(client, url: url)
                    if let change, change.client == client, failure == nil {
                        HStack {
                            Label(LF("MCP Reload Client %@", client.title), systemImage: "checkmark.circle")
                            Spacer()
                            Button(L("Undo")) { undo(change) }
                                .buttonStyle(.link)
                                .disabled(saving != nil)
                                .accessibilityIdentifier("settings-mcp-undo")
                        }
                        .font(.callout)
                    }
                    Divider()
                }
            }
            HStack {
                Button { showManual = true } label: {
                    Label(L("MCP Manual Clients"), systemImage: "chevron.left.forwardslash.chevron.right")
                }
                .accessibilityIdentifier("settings-mcp-manual")
                Spacer()
                Button(L("MCP How To Verify")) { showVerification = true }
                    .popover(isPresented: $showVerification) {
                        Text(L("MCP Verify Connection"))
                            .textSelection(.enabled).frame(width: 290, alignment: .leading).padding()
                    }
            }
            .buttonStyle(.link)
            .font(.callout)
            feedback
        }
        .padding(.vertical, 12)
        .sheet(isPresented: $showManual) { MCPClientManualConfigView(configurationURL: locations.url(for:)) }
        .alert(confirmation?.title ?? "", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        ), presenting: confirmation) { request in
            if request.action == .migrate {
                Button(L(request.snapshot.status == .customLaunch ? "MCP Confirm Takeover" : "MCP Confirm Migration")) {
                    apply(.migrate, to: request.snapshot, confirmed: true)
                }
                .accessibilityIdentifier("settings-mcp-confirm-migration")
            } else if request.action == .repair {
                Button(L("MCP Update Path")) { apply(.repair, to: request.snapshot) }
            } else {
                Button(L("MCP Remove Configuration"), role: .destructive) {
                    apply(.remove, to: request.snapshot, confirmed: true)
                }
                .accessibilityIdentifier("settings-mcp-confirm-remove")
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: { request in
            Text(verbatim: request.message(newPath: store.bridge.path))
        }
        .task(id: reloadID) { await reload() }
        .task(id: change?.id) {
            guard change != nil else { return }
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            change = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            reloadID += 1
        }
        .onDisappear {
            observation = nil
            change = nil
        }
    }

    @ViewBuilder private var feedback: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("settings-mcp-client-error")
            }
            if rows.values.contains(where: { !$0.bridgeAvailable }) {
                Label(L("MCP Bridge Missing"), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else if !serviceEnabled {
                Text(L("Configurations remain in place while MCP is off."))
            } else if change == nil && failure == nil {
                Text(L("MCP Client Restart Hint"))
            }
        }
        .font(.callout).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func clientRow(_ client: MCPClientConfiguration, url: URL) -> some View {
        let snapshot = rows[client]
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(client.title).fontWeight(.medium)
                Text(verbatim: (url.path as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    .help(url.path).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let snapshot, snapshot.url == url, saving != client {
                HStack(spacing: 5) {
                    Image(systemName: snapshot.status.icon).foregroundStyle(snapshot.status.color).accessibilityHidden(true)
                    Text(L(snapshot.status.label)).font(.callout).foregroundStyle(.secondary)
                }
                .fixedSize()
                if snapshot.entry?.usesCodexProxy == true {
                    migrationButton(snapshot)
                }
                clientMenu(snapshot)
                actionControl(snapshot).frame(minWidth: 54, alignment: .trailing)
            } else {
                ProgressView().controlSize(.small)
                Text(L(saving == client ? "MCP Saving" : "MCP Checking")).font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .disabled(saving != nil)
    }

    @ViewBuilder private func actionControl(_ snapshot: MCPClientSnapshot) -> some View {
        let client = snapshot.client
        switch snapshot.status {
        case .notConfigured, .disabledByClient:
            Button(snapshot.status == .disabledByClient ? L("Enable") : L("Add Configuration")) {
                apply(.enable, to: snapshot)
            }
            .disabled(!snapshot.bridgeAvailable)
            .accessibilityIdentifier("settings-mcp-client-\(client.rawValue)")
        case .configured, .configuredCustom:
            Button(L("Remove…")) { remove(snapshot) }
                .accessibilityIdentifier("settings-mcp-client-\(client.rawValue)")
        case .customLaunch:
            migrationButton(snapshot)
        case .differentInstallation, .invalidPath:
            if snapshot.bridgeAvailable {
                Button(L(snapshot.status == .differentInstallation ? "MCP Switch Path" : "MCP Repair")) {
                    confirmation = Confirmation(snapshot: snapshot, action: .repair)
                }
                .accessibilityIdentifier("settings-mcp-repair-\(client.rawValue)")
            } else {
                Button(L("MCP Remove")) { remove(snapshot) }
            }
        case .permissionDenied, .conflict, .invalidConfiguration, .unavailable:
            Button(L("MCP Reveal")) { reveal(snapshot.url) }
                .accessibilityIdentifier("settings-mcp-reveal-\(client.rawValue)")
        }
    }

    private func migrationButton(_ snapshot: MCPClientSnapshot) -> some View {
        let takeover = snapshot.status == .customLaunch
        return Button(L(takeover ? "MCP Take Over" : "MCP Migrate Proxy")) {
            confirmation = Confirmation(snapshot: snapshot, action: .migrate)
        }
        .disabled(!snapshot.bridgeAvailable)
        .accessibilityIdentifier("settings-mcp-\(takeover ? "takeover" : "migrate")-\(snapshot.client.rawValue)")
    }

    private func clientMenu(_ snapshot: MCPClientSnapshot) -> some View {
        let client = snapshot.client
        return Menu {
            if snapshot.hasReadableFile {
                Button(L("MCP Open File")) { openConfiguration(snapshot.url) }
            }
            Button(L("MCP Reveal in Finder")) { reveal(snapshot.url) }
            if locations.allowsOverrides {
                Button(L("MCP Choose Folder")) { chooseFolder(for: snapshot) }
                if locations.hasOverride(client) {
                    Button(L("MCP Default Folder")) { setFolder(nil, for: client) }
                }
            }
            if snapshot.entry != nil, [.disabledByClient, .invalidPath, .differentInstallation].contains(snapshot.status) {
                Divider()
                Button(L("MCP Remove Configuration"), role: .destructive) { remove(snapshot) }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .fixedSize().menuStyle(.borderlessButton).menuIndicator(.hidden)
        .accessibilityLabel(LF("MCP Options %@", client.title))
        .accessibilityIdentifier("settings-mcp-options-\(client.rawValue)")
    }

    private func openConfiguration(_ url: URL) {
        guard let editor = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else {
            reveal(url)
            return
        }
        Task {
            do {
                _ = try await NSWorkspace.shared.open([url], withApplicationAt: editor, configuration: .init())
            } catch {
                reveal(url)
            }
        }
    }

    private func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([MCPClientConfiguration.nearestExistingLocation(url)])
    }

    private func chooseFolder(for snapshot: MCPClientSnapshot) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = snapshot.url.deletingLastPathComponent()
        panel.message = LF("MCP Choose Folder %@ %@", snapshot.client.title, snapshot.url.lastPathComponent)
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        setFolder(folder, for: snapshot.client)
    }

    private func setFolder(_ folder: URL?, for client: MCPClientConfiguration) {
        locations.setFolder(folder, for: client)
        change = nil
        failure = nil
        reloadID += 1
    }

    private func reload() async {
        var latest: [MCPClientConfiguration: MCPClientSnapshot] = [:]
        for client in MCPClientConfiguration.managed {
            guard let url = locations.url(for: client) else { continue }
            latest[client] = await store.inspect(client, at: url)
            if Task.isCancelled { return }
        }
        rows = latest
        var watched = latest.values.map(\.url)
        if let codex = latest[.codex], let entry = codex.entry, entry.launcher != .direct {
            watched.append(MCPCodexConfigEditor.proxyURL(for: codex.url))
        }
        observation = MCPConfigObservation(urls: watched) { reloadID += 1 }
    }

    private func remove(_ snapshot: MCPClientSnapshot) {
        confirmation = Confirmation(snapshot: snapshot, action: .remove)
    }

    private func apply(_ action: MCPClientAction, to snapshot: MCPClientSnapshot, confirmed: Bool = false) {
        save(client: snapshot.client) {
            try await store.apply(action, to: snapshot, confirmed: confirmed)
        }
    }

    private func undo(_ previous: MCPClientChange) {
        save(client: previous.client) {
            try await store.undo(previous)
            return nil
        }
    }

    private func save(client: MCPClientConfiguration, operation: @escaping @MainActor () async throws -> MCPClientChange?) {
        guard saving == nil else { return }
        saving = client
        failure = nil
        change = nil
        Task {
            do {
                change = try await operation()
            } catch MCPClientConfigError.changed {
                failure = L("MCP File Changed")
            } catch MCPClientConfigError.bridgeMissing {
                failure = L("MCP Bridge Missing")
            } catch MCPClientConfigError.unsupported {
                failure = L("MCP Unsupported Edit")
            } catch {
                failure = LF("MCP Save Failed %@", client.title)
            }
            if let url = locations.url(for: client) { rows[client] = await store.inspect(client, at: url) }
            saving = nil
            reloadID += 1
        }
    }

    private struct Confirmation {
        let snapshot: MCPClientSnapshot
        let action: MCPClientAction

        var title: String {
            if action == .migrate {
                return L(snapshot.status == .customLaunch ? "MCP Takeover Title" : "MCP Migration Title")
            }
            if action == .repair { return LF("MCP Update Path %@", snapshot.client.title) }
            return LF("Remove the configuration for %@?", snapshot.client.title)
        }

        func message(newPath: String) -> String {
            if action == .remove {
                let warning = L("Only the calendar-pro entry will be removed. Existing processes can keep running until you restart the client.")
                guard snapshot.entry?.requiresRemovalConfirmation == true else { return warning }
                return L("MCP Custom Removal Warning") + "\n\n" + warning
            }
            if action == .migrate {
                let source = snapshot.status == .customLaunch
                    ? L("MCP Takeover Warning")
                    : LF("MCP Proxy Source %@", MCPCodexConfigEditor.proxyURL(for: snapshot.url).path)
                let warning = newPath.contains("/DerivedData/") ? "\n\n" + L("MCP Debug Bridge Warning") : ""
                return source + "\n\n" + LF("MCP Migration Detail %@", newPath) + warning
            }
            return LF("MCP Update Path Detail %@ %@", snapshot.entry?.command ?? "", newPath)
        }
    }
}

private extension MCPClientStatus {
    var label: String {
        switch self {
        case .configured: return "MCP Configured"
        case .configuredCustom: return "MCP Configured Custom"
        case .customLaunch: return "MCP Custom Launcher"
        case .notConfigured: return "MCP Not Configured"
        case .disabledByClient: return "MCP Disabled by Client"
        case .invalidPath: return "MCP Invalid Path"
        case .differentInstallation: return "MCP Other Installation"
        case .conflict: return "MCP Client Conflict"
        case .invalidConfiguration: return "MCP Invalid Configuration"
        case .permissionDenied: return "MCP File Access Denied"
        case .unavailable: return "MCP Manual Required"
        }
    }

    var icon: String {
        switch self {
        case .configured, .configuredCustom: return "checkmark.circle.fill"
        case .notConfigured: return "minus.circle"
        case .disabledByClient: return "pause.circle"
        default: return "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .configured, .configuredCustom: return .green
        case .notConfigured, .disabledByClient: return .secondary
        case .invalidConfiguration, .permissionDenied: return .red
        default: return .orange
        }
    }
}

/// Store only an explicit directory override, never the client's enabled state.
private struct MCPClientLocations {
    private let home: URL
    private let codexHome: URL?
    let allowsOverrides: Bool
    private var overrides: [String: String]
    private static let key = "mcpClientConfigurationFolders"

    init() {
        let environment = ProcessInfo.processInfo.environment
        if environment["CALENDAR_PRO_UI_TEST_MODE"] != nil {
            let isolated = environment["CALENDAR_PRO_UI_TEST_MCP_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            home = isolated ?? FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            codexHome = nil
            allowsOverrides = false
            overrides = [:]
        } else {
            home = FileManager.default.homeDirectoryForCurrentUser
            codexHome = environment["CODEX_HOME"].flatMap { path in
                let expanded = (path as NSString).expandingTildeInPath
                return expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded, isDirectory: true) : nil
            }
            allowsOverrides = true
            overrides = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: String] ?? [:]
        }
    }

    func url(for client: MCPClientConfiguration) -> URL? {
        guard let url = client.configurationURL(home: home, codexHome: codexHome) else { return nil }
        guard let folder = overrides[client.rawValue] else { return url }
        return URL(fileURLWithPath: folder, isDirectory: true).appending(path: url.lastPathComponent)
    }

    func hasOverride(_ client: MCPClientConfiguration) -> Bool { overrides[client.rawValue] != nil }

    mutating func setFolder(_ folder: URL?, for client: MCPClientConfiguration) {
        guard allowsOverrides else { return }
        overrides[client.rawValue] = folder?.path
        UserDefaults.standard.set(overrides, forKey: Self.key)
    }
}

/// Monitor the file and its directory: many editors save by replacing the inode.
private final class MCPConfigObservation {
    private var sources: [DispatchSourceFileSystemObject] = []
    private var pending: DispatchWorkItem?

    @MainActor init(urls: [URL], changed: @escaping @MainActor @Sendable () -> Void) {
        let directories = urls.map { MCPClientConfiguration.nearestExistingLocation($0.deletingLastPathComponent()) }
        for url in Set(urls + directories) {
            let fd = open(url.path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.write, .rename, .delete, .attrib], queue: .main
            )
            source.setEventHandler { [weak self] in
                guard let self else { return }
                pending?.cancel()
                let work = DispatchWorkItem { changed() }
                pending = work
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250), execute: work)
            }
            source.setCancelHandler { close(fd) }
            source.resume()
            sources.append(source)
        }
    }

    deinit {
        pending?.cancel()
        sources.forEach { $0.cancel() }
    }
}
