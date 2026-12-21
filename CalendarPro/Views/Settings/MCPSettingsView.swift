import EventKit
import SwiftUI

struct MCPSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var eventService: EventService
    @ObservedObject var controller: MCPController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("AI Agent / MCP") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(
                            "启用本机 MCP",
                            isOn: Binding(
                                get: { store.mcpPreferences.isEnabled },
                                set: {
                                    store.setMCPEnabled($0)
                                    controller.refresh()
                                }
                            )
                        )
                        .toggleStyle(.checkbox)
                        .accessibilityIdentifier("settings-mcp-enabled")

                        Text("Beta 版本支持受控写入。其他 AI Agent 只能通过本机 Bridge 访问已授权且列入白名单的来源。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        Picker(
                            "Agent 写入模式",
                            selection: Binding(
                                get: { store.mcpPreferences.writeMode },
                                set: { store.setMCPWriteMode($0) }
                            )
                        ) {
                            Text("只读").tag(MCPWriteMode.readOnly)
                            Text("允许受控写入").tag(MCPWriteMode.readWrite)
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("settings-mcp-write-mode")

                        if store.mcpPreferences.writeMode == .readWrite {
                            Text("受控写入要求 Agent 提供来源 ID 和版本号。删除操作需要单独开启，并且每次都要二次确认。")
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)

                            Toggle(
                                "允许删除事件和提醒事项",
                                isOn: Binding(
                                    get: { store.mcpPreferences.allowsDelete },
                                    set: { store.setMCPAllowsDelete($0) }
                                )
                            )
                            .toggleStyle(.checkbox)
                            .accessibilityIdentifier("settings-mcp-allows-delete")
                        }

                        Toggle(
                            "保留 MCP 审计日志",
                            isOn: Binding(
                                get: { store.mcpPreferences.auditLoggingEnabled },
                                set: { store.setMCPAuditLoggingEnabled($0) }
                            )
                        )
                        .toggleStyle(.checkbox)
                        .accessibilityIdentifier("settings-mcp-audit-logging")

                        Text("日志仅保存操作类型、对象 ID、来源 ID、结果和时间，不保存备注、完整链接或原始参数。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack {
                            Text("服务状态")
                                .font(.system(size: 12, weight: .medium))
                            Spacer()
                            Text(controller.status.displayText)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("settings-mcp-status")
                        }

                        Divider()

                        HStack {
                            Text("日历权限")
                            Spacer()
                            Text(eventService.isAuthorized ? "已连接" : "未连接")
                                .foregroundStyle(.secondary)
                            if !eventService.isAuthorized {
                                Button("连接日历") {
                                    Task { @MainActor in
                                        _ = await eventService.requestAccess()
                                        controller.refresh()
                                    }
                                }
                                .controlSize(.small)
                            }
                        }

                        HStack {
                            Text("提醒事项权限")
                            Spacer()
                            Text(eventService.remindersAuthorized ? "已连接" : "未连接")
                                .foregroundStyle(.secondary)
                            if !eventService.remindersAuthorized {
                                Button("连接提醒事项") {
                                    Task { @MainActor in
                                        _ = await eventService.requestReminderAccess()
                                        controller.refresh()
                                    }
                                }
                                .controlSize(.small)
                            }
                        }

                        Divider()

                        sourceSelection(
                            title: "允许访问的日历",
                            allSourcesTitle: "允许所有日历",
                            sources: eventService.calendars,
                            isAuthorized: eventService.isAuthorized,
                            selectedIDs: store.mcpPreferences.allowedEventCalendarIDs,
                            setSelectedIDs: store.setMCPAllowedEventCalendarIDs
                        )

                        sourceSelection(
                            title: "允许访问的提醒事项列表",
                            allSourcesTitle: "允许所有提醒事项列表",
                            sources: eventService.reminderCalendars,
                            isAuthorized: eventService.remindersAuthorized,
                            selectedIDs: store.mcpPreferences.allowedReminderCalendarIDs,
                            setSelectedIDs: store.setMCPAllowedReminderCalendarIDs
                        )
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 24)
        }
        .accessibilityIdentifier("settings-mcp-scroll")
    }

    @ViewBuilder
    private func sourceSelection(
        title: String,
        allSourcesTitle: String,
        sources: [EKCalendar],
        isAuthorized: Bool,
        selectedIDs: [String],
        setSelectedIDs: @escaping ([String]) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .medium))

            if !isAuthorized {
                Text("连接权限后可选择具体来源")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                Toggle(
                    allSourcesTitle,
                    isOn: Binding(
                        get: { selectedIDs.isEmpty },
                        set: { allowsAll in
                            setSelectedIDs(allowsAll ? [] : sources.map(\.calendarIdentifier))
                        }
                    )
                )
                .toggleStyle(.checkbox)
                .accessibilityIdentifier("settings-mcp-all-\(title)")

                if !selectedIDs.isEmpty {
                    ForEach(sources, id: \.calendarIdentifier) { source in
                        Toggle(
                            source.title,
                            isOn: Binding(
                                get: { selectedIDs.contains(source.calendarIdentifier) },
                                set: { isSelected in
                                    var ids = selectedIDs
                                    if isSelected {
                                        if !ids.contains(source.calendarIdentifier) {
                                            ids.append(source.calendarIdentifier)
                                        }
                                    } else {
                                        ids.removeAll { $0 == source.calendarIdentifier }
                                    }
                                    setSelectedIDs(ids)
                                }
                            )
                        )
                        .toggleStyle(.checkbox)
                        .padding(.leading, 16)
                        .accessibilityIdentifier("settings-mcp-source-\(source.calendarIdentifier)")
                    }
                }
            }
        }
    }
}
