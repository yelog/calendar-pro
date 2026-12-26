import AppKit
import EventKit
import SwiftUI

struct MCPSettingsView: View {
    static let guideURL = URL(string: "https://github.com/yelog/calendar-pro/blob/main/docs/mcp.md")

    @ObservedObject var store: SettingsStore
    @ObservedObject var eventService: EventService
    @ObservedObject var controller: MCPController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        step(1) { service }
                        Divider()
                        step(2) { access }
                        Divider()
                        step(3) { MCPClientSetupView(serviceEnabled: store.mcpPreferences.isEnabled) }
                    }
                    .padding(10)
                }
                GeneralSettingsSection(L("MCP Write and Audit")) {
                    writeAndAudit
                        .padding(16)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .accessibilityIdentifier("settings-mcp-scroll")
    }

    private func step<Content: View>(_ number: Int, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "\(number).circle.fill")
                .font(.system(size: 17))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var service: some View {
        HStack {
            Text(L("Enable MCP Service"))
                .font(.headline)
            Text(accessMode)
                .font(.callout)
                .foregroundStyle(store.mcpPreferences.writeMode == .readOnly ? Color.secondary : .orange)
                .accessibilityIdentifier("settings-mcp-current-mode")
            Spacer()
            if case .listening = controller.status {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
            }
            Text(controller.status.displayText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("settings-mcp-status")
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
        }
    }

    private var accessMode: String {
        let preferences = store.mcpPreferences
        guard preferences.writeMode == .readWrite else { return L("Read Only") }
        return preferences.allowsDelete ? L("MCP Writes and Deletion") : L("Controlled Writes")
    }

    private var access: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("MCP Step Access Title"))
                .font(.headline)
            Text(L("MCP Access Description"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if eventService.isAuthorized {
                sourceSelection(
                    title: L("Allow All Calendars"),
                    sources: eventService.calendars,
                    selectedIDs: store.mcpPreferences.allowedEventCalendarIDs,
                    setSelectedIDs: store.setMCPAllowedEventCalendarIDs,
                    identifier: "calendars"
                )
            } else {
                CalendarAccessRow(service: eventService, kind: .event)
            }
            if eventService.remindersAuthorized {
                sourceSelection(
                    title: L("Allow All Reminder Lists"),
                    sources: eventService.reminderCalendars,
                    selectedIDs: store.mcpPreferences.allowedReminderCalendarIDs,
                    setSelectedIDs: store.setMCPAllowedReminderCalendarIDs,
                    identifier: "reminders"
                )
            } else {
                CalendarAccessRow(service: eventService, kind: .reminder)
            }
        }
    }

    private func sourceSelection(
        title: String,
        sources: [EKCalendar],
        selectedIDs: [String],
        setSelectedIDs: @escaping ([String]) -> Void,
        identifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(title, isOn: Binding(
                get: { selectedIDs.isEmpty },
                set: { allowsAll in
                    setSelectedIDs(allowsAll ? [] : sources.map(\.calendarIdentifier))
                }
            ))
            .disabled(sources.isEmpty)
            .accessibilityIdentifier("settings-mcp-all-\(identifier)")

            if sources.isEmpty {
                Text(L("MCP No Sources"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if !selectedIDs.isEmpty {
                Text(L("MCP Source Selection Hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(sources, id: \.calendarIdentifier) { source in
                    let sourceID: String = source.calendarIdentifier
                    Toggle(source.title, isOn: Binding(
                        get: { selectedIDs.contains(sourceID) },
                        set: { isSelected in
                            let remaining = selectedIDs.filter { $0 != sourceID }
                            setSelectedIDs(isSelected ? remaining + [sourceID] : remaining)
                        }
                    ))
                    .disabled(selectedIDs == [sourceID])
                    .padding(.leading, 16)
                    .accessibilityIdentifier("settings-mcp-source-\(sourceID)")
                }
            }
        }
        .toggleStyle(.checkbox)
    }

    private var writeAndAudit: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Agent Write Mode"))
                Spacer()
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
                Toggle(L("Allow Deleting Events and Reminders"), isOn: Binding(
                    get: { store.mcpPreferences.allowsDelete },
                    set: store.setMCPAllowsDelete
                ))
                .accessibilityIdentifier("settings-mcp-allows-delete")
                Text(L("MCP Delete Warning"))
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Toggle(L("Keep MCP Audit Log"), isOn: Binding(
                get: { store.mcpPreferences.auditLoggingEnabled },
                set: store.setMCPAuditLoggingEnabled
            ))
            .accessibilityIdentifier("settings-mcp-audit-logging")
            Text(L("MCP Audit Log Privacy Note"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(.checkbox)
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
