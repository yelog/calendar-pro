import AppKit
import EventKit
import SwiftUI

struct MCPSettingsView: View {
    static let guideURL = URL(string: "https://github.com/yelog/calendar-pro/blob/main/docs/mcp.md")

    @ObservedObject var store: SettingsStore
    @ObservedObject var eventService: EventService
    @ObservedObject var controller: MCPController

    @State private var confirmDeletionAccess = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                GeneralSettingsSection(L("Local Service")) {
                    service
                }
                GeneralSettingsSection(L("MCP Step Access Title")) {
                    access
                }
                .settingsTarget("mcpAccess")
                GeneralSettingsSection(L("MCP Write and Audit")) {
                    writeAndAudit
                }
                .settingsTarget("mcpWrite")
                GeneralSettingsSection(L("MCP Step Agent Title")) {
                    MCPClientSetupView(serviceEnabled: store.mcpPreferences.isEnabled)
                }
                .settingsTarget("mcpClients")
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .accessibilityIdentifier("settings-mcp-scroll")
    }

    private var service: some View {
        GeneralSettingsRow(
            title: L("Enable MCP Service"),
            description: L("Turning off MCP stops client access and keeps their configurations.")
        ) {
            Toggle(L("Enable MCP Service"), isOn: Binding(
                get: { store.mcpPreferences.isEnabled },
                set: {
                    store.setMCPEnabled($0)
                    controller.refresh()
                }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .accessibilityIdentifier("settings-mcp-enabled")
        } detail: {
            HStack(spacing: 6) {
                if case .listening = controller.status {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityHidden(true)
                }
                Text(controller.status.displayText)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings-mcp-status")
                Text("·").foregroundStyle(.secondary)
                Text(accessMode)
                    .foregroundStyle(store.mcpPreferences.writeMode == .readOnly ? Color.secondary : .orange)
                    .fixedSize()
                    .accessibilityIdentifier("settings-mcp-current-mode")
            }
            .font(.callout)
        }
    }

    private var accessMode: String {
        let preferences = store.mcpPreferences
        guard preferences.writeMode == .readWrite else { return L("Read Only") }
        return preferences.allowsDelete ? L("MCP Writes and Deletion") : L("Controlled Writes")
    }

    @ViewBuilder
    private var access: some View {
        Text(L("MCP access is independent of your schedule views. All includes future sources."))
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 10)
        Divider()
        if eventService.isAuthorized {
            sourceSelection(
                title: L("Calendars"),
                sources: eventService.calendars,
                selectedIDs: store.mcpPreferences.allowedEventCalendarIDs,
                setSelectedIDs: store.setMCPAllowedEventCalendarIDs,
                identifier: "calendars"
            )
        } else {
            CalendarAccessRow(service: eventService, kind: .event)
                .padding(.vertical, 10)
        }
        Divider()
        if eventService.remindersAuthorized {
            sourceSelection(
                title: L("Reminder Lists"),
                sources: eventService.reminderCalendars,
                selectedIDs: store.mcpPreferences.allowedReminderCalendarIDs,
                setSelectedIDs: store.setMCPAllowedReminderCalendarIDs,
                identifier: "reminders"
            )
        } else {
            CalendarAccessRow(service: eventService, kind: .reminder)
                .padding(.vertical, 10)
        }
    }

    private func sourceSelection(
        title: String,
        sources: [EKCalendar],
        selectedIDs: [String],
        setSelectedIDs: @escaping ([String]) -> Void,
        identifier: String
    ) -> some View {
        let sourceIDs = sources.map(\.calendarIdentifier)
        let visibleSelection = Set(selectedIDs).intersection(sourceIDs)
        return GeneralSettingsRow(title: title) {
            Picker(title, selection: Binding(
                get: { selectedIDs.isEmpty },
                set: { allowsAll in
                    guard !sourceIDs.isEmpty else { return }
                    setSelectedIDs(allowsAll ? [] : sourceIDs)
                }
            )) {
                Text(L("All")).tag(true)
                Text(L("Selected Sources")).tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(sources.isEmpty)
            .accessibilityIdentifier("settings-mcp-all-\(identifier)")
        } detail: {
            if sources.isEmpty {
                Text(L("MCP No Sources"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if !selectedIDs.isEmpty {
                Text(L("MCP Source Selection Hint"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                ForEach(sources, id: \.calendarIdentifier) { source in
                    let sourceID: String = source.calendarIdentifier
                    Toggle(isOn: Binding(
                        get: { selectedIDs.contains(sourceID) },
                        set: { isSelected in
                            guard isSelected || visibleSelection.count > 1 else { return }
                            let remaining = selectedIDs.filter { $0 != sourceID }
                            setSelectedIDs(isSelected ? remaining + [sourceID] : remaining)
                        }
                    )) {
                        HStack {
                            Text(source.title)
                            if let account = source.source?.title {
                                Text(account).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .toggleStyle(.checkbox)
                    .disabled(visibleSelection == [sourceID])
                    .accessibilityIdentifier("settings-mcp-source-\(sourceID)")
                }
            }
        }
    }

    @ViewBuilder
    private var writeAndAudit: some View {
        GeneralSettingsRow(
            title: L("Agent Write Mode"),
            description: L("Controlled writes apply only to writable sources. Changes require version checks.")
        ) {
            Picker(L("Agent Write Mode"), selection: Binding(
                get: { store.mcpPreferences.writeMode },
                set: store.setMCPWriteMode
            )) {
                Text(L("Read Only")).tag(MCPWriteMode.readOnly)
                Text(L("Controlled Writes")).tag(MCPWriteMode.readWrite)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            .accessibilityIdentifier("settings-mcp-write-mode")
        }
        if store.mcpPreferences.writeMode == .readWrite {
            Divider()
            GeneralSettingsRow(
                title: L("Allow Deleting Events and Reminders"),
                description: L("Every deletion requires a preview and confirmation.")
            ) {
                Toggle(L("Allow Deleting Events and Reminders"), isOn: Binding(
                    get: { store.mcpPreferences.allowsDelete },
                    set: { enabled in
                        if enabled { confirmDeletionAccess = true }
                        else { store.setMCPAllowsDelete(false) }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityIdentifier("settings-mcp-allows-delete")
                .alert(L("Allow clients to request deletions?"), isPresented: $confirmDeletionAccess) {
                    Button(L("Allow Deletion"), role: .destructive) {
                        store.setMCPAllowsDelete(true)
                    }
                    .accessibilityIdentifier("settings-mcp-confirm-delete-access")
                    Button(L("Cancel"), role: .cancel) {}
                } message: {
                    Text(L("MCP Delete Warning"))
                }
            }
        }
        Divider()
        GeneralSettingsRow(title: L("Keep MCP Audit Log"), description: L("MCP Audit Log Privacy Note")) {
            Toggle(L("Keep MCP Audit Log"), isOn: Binding(
                get: { store.mcpPreferences.auditLoggingEnabled },
                set: store.setMCPAuditLoggingEnabled
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .accessibilityIdentifier("settings-mcp-audit-logging")
        }
    }
}

struct MCPClientManualConfigView: View {
    let configurationURL: (MCPClientConfiguration) -> URL?
    @Environment(\.dismiss) private var dismiss
    @State private var client = MCPClientConfiguration.codex
    @State private var copySucceeded: Bool?

    var body: some View {
        let snippet = client.bundledSnippet()
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("MCP Manual Configuration"))
                    .font(.headline)
                Spacer()
                if let snippet {
                    Button {
                        copySucceeded = MCPClientConfiguration.copy(snippet, to: .general)
                    } label: {
                        Label(
                            copySucceeded == true ? L("Copied") : client.copyTitle,
                            systemImage: copySucceeded == true ? "checkmark" : "doc.on.doc"
                        )
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("settings-mcp-copy")
                }
            }
            Picker(L("MCP Step Agent Title"), selection: $client) {
                ForEach(MCPClientConfiguration.allCases, id: \.self) { option in
                    Text(option.title).tag(option)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .accessibilityIdentifier("settings-mcp-format")
            .onChange(of: client) { copySucceeded = nil }

            if let snippet {
                Text(client.instructions(file: configurationURL(client)))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Text(verbatim: snippet)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityIdentifier("settings-mcp-config")
                if copySucceeded == false {
                    Text(L("MCP Copy Failed"))
                        .foregroundStyle(.red)
                }
                Label(L("MCP Verify Connection"), systemImage: "bubble.left")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("settings-mcp-verify")
            } else {
                Label(L("MCP Bridge Missing"), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(L("Done")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("settings-mcp-manual-done")
            }
        }
        .padding(20)
        .frame(width: 560)
        .task(id: copySucceeded) {
            guard copySucceeded == true else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copySucceeded = nil }
        }
    }
}
