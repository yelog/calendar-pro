import EventKit
import SwiftUI

struct ReminderListWindowView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var eventService: EventService
    @ObservedObject var viewModel: CalendarPopoverViewModel
    let pomodoroTimer: PomodoroTimerController
    let onToggleReminder: (EKReminder) -> Void
    let onOpenReminder: (EKReminder) -> Void
    let onCreateReminder: ([String]) -> Void
    let onClose: () -> Void
    let onStartReminderFocus: (String) -> Void

    var body: some View {
        let preferences = settingsStore.menuBarPreferences
        let enabledIDs = preferences.boardEnabledReminderCalendarIDs
        let canCreate = eventService.writableReminderCalendars.contains {
            enabledIDs.isEmpty || enabledIDs.contains($0.calendarIdentifier)
        }
        RemindersBoardSection(
            data: viewModel.reminderListData,
            groupingMode: preferences.boardGroupingMode,
            colorPreferences: preferences.boardColorPreferences,
            showCompleted: preferences.boardShowCompleted,
            selectedEventIdentifier: viewModel.selectedEventIdentifier,
            onToggleReminder: onToggleReminder,
            onOpenReminder: onOpenReminder,
            onCreateReminder: canCreate ? { onCreateReminder(enabledIDs) } : nil,
            onChangeGrouping: settingsStore.setBoardGroupingMode,
            onChangeShowCompleted: settingsStore.setBoardShowCompleted,
            accessService: eventService.remindersAuthorized ? nil : eventService,
            onClose: onClose
        )
        .environment(\.hideCalendarTitles, preferences.hideMeetingTitles)
        .modifier(ReminderFocusProvider(
            timer: pomodoroTimer, enabled: settingsStore.pomodoroPreferences.isEnabled, start: onStartReminderFocus
        ))
        .appTimeContext(settingsStore)
        .calendarTheme(settingsStore)
    }
}

struct RemindersBoardSection: View {
    let data: RemindersBoardData?
    let groupingMode: RemindersBoardGroupingMode
    let colorPreferences: BoardColorPreferences
    let showCompleted: Bool
    let selectedEventIdentifier: String?
    let onToggleReminder: (EKReminder) -> Void
    let onOpenReminder: (EKReminder) -> Void
    let onCreateReminder: (() -> Void)?
    let onChangeGrouping: (RemindersBoardGroupingMode) -> Void
    let onChangeShowCompleted: (Bool) -> Void
    let accessService: EventService?
    let onClose: () -> Void

    @Environment(\.usesLiquidGlass) private var usesLiquidGlass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var filter: RemindersBoardFilter = .all
    @State private var collapsedGroups: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let accessService {
                CalendarAccessRow(
                    service: accessService, kind: .reminder,
                    standaloneMessage: L("连接系统提醒事项，按日期、列表或优先级管理待办。")
                )
            } else {
                filters
                if let data {
                    boardContent(data)
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .calendarToolPanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-popover-reminders-list")
        .onChange(of: filter) { collapsedGroups.removeAll() }
        .onChange(of: groupingMode) { collapsedGroups.removeAll() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("提醒清单"))
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                if accessService == nil {
                    Text(data.map { LF("%d incomplete", $0.snapshot.incompleteCount(for: filter)) } ?? L("Loading"))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize()
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("calendar-popover-reminders-board-header")

            Spacer(minLength: 0)
            if accessService == nil {
                actions
                    .padding(.horizontal, usesLiquidGlass ? 3 : 0)
                    .themePopoverControl()
            }
            PanelCloseButton(action: onClose)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("reminders-board-close")
        }
        .themeGlassGroup()
    }

    private var actions: some View {
        HStack(spacing: 4) {
            if let onCreateReminder {
                Button(action: onCreateReminder) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(BoardButtonStyle())
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .help(L("New Reminder"))
                .accessibilityLabel(L("New Reminder"))
                .accessibilityIdentifier("reminders-board-add")
            }
            options
        }
    }

    private var options: some View {
        Menu {
            Picker(L("分组模式"), selection: Binding(get: { groupingMode }, set: { onChangeGrouping($0) })) {
                ForEach(RemindersBoardGroupingMode.allCases) { mode in
                    Text(mode.displayTitle).tag(mode)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Toggle(L("显示已完成"), isOn: Binding(get: { showCompleted }, set: { enabled in
                if enabled { filter = .all }
                onChangeShowCompleted(enabled)
            }))
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 14))
                .frame(width: 26, height: 26)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L("Display options"))
        .help(L("Display options"))
        .accessibilityIdentifier("reminders-board-options")
    }

    private var filters: some View {
        HStack(spacing: 2) {
            ForEach(RemindersBoardFilter.allCases, id: \.self) { scope in
                let count = data.map { LF("%d incomplete", $0.snapshot.incompleteCount(for: scope)) } ?? L("Loading")
                let selected = scope == filter
                Button {
                    filter = scope
                } label: {
                    Text(scope.title)
                        .font(.system(size: 12, weight: selected ? .semibold : .medium))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .background(selected ? Color(nsColor: .controlColor) : .clear, in: .rect(cornerRadius: 5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(BoardButtonStyle())
                .help(count)
                .accessibilityLabel(scope.title)
                .accessibilityValue(count)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("reminders-board-filter-\(scope.rawValue)")
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.08), in: .rect(cornerRadius: 7))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: filter)
    }

    private func boardContent(_ data: RemindersBoardData) -> some View {
        let groups = data.snapshot.groups(matching: filter)
        // A date filter already names its single group.
        let showsHeaders = groupingMode != .date || filter == .all
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                if groups.isEmpty {
                    Label(filter.emptyText, systemImage: "checkmark.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .accessibilityIdentifier("reminders-board-empty")
                }
                ForEach(groups) { group in
                    if showsHeaders {
                        if group.id != groups.first?.id {
                            Divider().padding(.vertical, 5)
                        }
                        groupHeader(group)
                    }
                    if !showsHeaders || !collapsedGroups.contains(group.id) {
                        ForEach(group.rows) { row in
                            if let reminder = data.remindersByID[row.id] {
                                BoardRowView(
                                    row: row,
                                    canToggle: reminder.calendar?.allowsContentModifications == true,
                                    isSelected: selectedEventIdentifier == CalendarItem.reminder(reminder).selectionIdentifier,
                                    groupingMode: groupingMode,
                                    colorPreferences: colorPreferences,
                                    onToggle: { onToggleReminder(reminder) },
                                    onOpen: { onOpenReminder(reminder) }
                                )
                                .modifier(ReminderFocusMenu(item: .reminder(reminder)))
                            }
                        }
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityIdentifier("reminders-board-scroll")
        .id(filter)
        .id(groupingMode)
    }

    private func groupHeader(_ group: BoardSnapshotGroup) -> some View {
        let isCollapsed = collapsedGroups.contains(group.id)
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
                if isCollapsed {
                    collapsedGroups.remove(group.id)
                } else {
                    collapsedGroups.insert(group.id)
                }
            }
        } label: {
            HStack(spacing: 5) {
                if let colorHex = group.colorHex {
                    let color = Color(boardColorHex: colorHex)
                    Image(systemName: groupingMode == .list ? "list.bullet" : "flag.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(color)
                        .frame(width: 19, height: 19)
                        .background(color.opacity(0.13), in: .rect(cornerRadius: 5))
                        .frame(width: 26)
                        .accessibilityHidden(true)
                }
                Text(group.title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .help(group.title)
                if groupingMode != .date {
                    Text("\(group.incompleteCount)")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .fixedSize()
                }
                Spacer(minLength: 4)
                BoardChevron(isExpanded: !isCollapsed)
            }
            .foregroundStyle(.secondary)
            .padding(.leading, groupingMode == .date ? 4 : 0)
            .padding(.trailing, 6)
            .frame(minHeight: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(BoardButtonStyle())
        .accessibilityLabel(group.title)
        .accessibilityValue(LF("%d incomplete", group.incompleteCount))
        .accessibilityHint(isCollapsed ? L("Expand") : L("Collapse"))
        .accessibilityIdentifier("reminders-board-group")
    }
}

private struct BoardRowView: View {
    let row: RemindersBoardRow
    let canToggle: Bool
    let isSelected: Bool
    let groupingMode: RemindersBoardGroupingMode
    let colorPreferences: BoardColorPreferences
    let onToggle: () -> Void
    let onOpen: () -> Void

    @Environment(\.hideCalendarTitles) private var hideCalendarTitles
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @State private var hovered = false
    @State private var hoveringCheckbox = false

    private var title: String { hideCalendarTitles ? L("Reminder") : row.title }
    private var showsUndo: Bool { row.isPendingHide && canToggle }
    private var showsPriority: Bool { groupingMode != .priority && row.priority != .none && !row.isCompleted }
    private var toggleLabel: String {
        if !canToggle { return L("Read-only reminder") }
        return row.isCompleted ? L("Mark as incomplete") : L("Mark as complete")
    }

    private var detailLabel: String {
        var details = [title, row.listName]
        if row.priority != .none { details.append(row.priority.displayTitle) }
        if row.isRecurring { details.append(L("Repeat")) }
        if row.isCompleted {
            details.append(L("已完成"))
        } else if row.bucket == .past {
            details.append(L("逾期"))
        }
        details.append(row.dueText ?? L("No Due Date"))
        return details.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onToggle) {
                Image(systemName: row.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(checkboxColor)
                    .frame(width: 26, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hoveringCheckbox = $0 }
            .disabled(!canToggle)
            .help(showsPriority ? "\(toggleLabel) · \(row.priority.displayTitle)" : toggleLabel)
            .accessibilityLabel("\(toggleLabel) · \(title)")
            .accessibilityIdentifier("reminders-board-toggle")

            Button(action: onOpen) {
                HStack(spacing: 5) {
                    Text(title)
                        .font(.system(size: 13))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .strikethrough(row.isCompleted)
                        .foregroundStyle(row.isCompleted ? Color(boardColorHex: row.colorHex) : .primary)
                    if showsPriority && differentiateWithoutColor {
                        Text(String(repeating: "!", count: 3 - row.priority.rawValue))
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .fixedSize()
                    }
                    Spacer(minLength: 0)
                    if row.isRecurring {
                        Image(systemName: "repeat")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    if !showsUndo, let due = row.dueLabel {
                        if differentiateWithoutColor && row.bucket == .past && !row.isCompleted {
                            Image(systemName: "clock.badge.exclamationmark")
                                .font(.system(size: 10))
                        }
                        Text(due)
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(dateColor)
                            .fixedSize()
                    }
                }
                .padding(.leading, 5)
                .padding(.trailing, 6)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(detailLabel)
            .accessibilityLabel(detailLabel)
            .accessibilityHint(L("Reminder Details"))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("reminders-board-detail")

            if showsUndo {
                Button(action: onToggle) {
                    Text(L("Undo"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                        .frame(minHeight: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(BoardButtonStyle())
                .accessibilityIdentifier("reminders-board-undo")
            }
        }
        .background(
            isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(hovered ? 0.06 : 0),
            in: .rect(cornerRadius: 7)
        )
        .onHover { hovered = $0 }
    }

    private var checkboxColor: Color {
        if row.isCompleted { return Color(boardColorHex: row.colorHex) }
        if hoveringCheckbox && canToggle { return .accentColor }
        if showsPriority { return Color(boardColorHex: colorPreferences.colorHex(for: row.priority.colorKey)) }
        return .secondary
    }

    private var dateColor: Color {
        let base = NSColor(Color(boardColorHex: row.colorHex))
        let neutral = NSColor(white: colorScheme == .dark ? 0.8 : 0.26, alpha: 1)
        let amount: CGFloat = row.bucket == .today || row.bucket == .past ? 0.48 : 0.78
        return Color(nsColor: base.blended(withFraction: amount, of: neutral) ?? base)
    }
}

private struct BoardChevron: View {
    let isExpanded: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: 12, height: 12)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
            .accessibilityHidden(true)
    }
}

private struct BoardButtonStyle: ButtonStyle {
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Color.primary.opacity(configuration.isPressed ? 0.1 : (hovered ? 0.05 : 0)),
                in: .rect(cornerRadius: 6)
            )
            .onHover { hovered = $0 }
    }
}
