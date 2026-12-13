import EventKit
import SwiftUI

struct RemindersBoardSection: View {
    let defaultExpanded: Bool
    let presentationGeneration: Int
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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded: Bool?
    @State private var filter: RemindersBoardFilter = .all

    private var isExpanded: Bool { expanded ?? defaultExpanded }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            if isExpanded {
                if let data {
                    boardContent(data)
                } else {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L("Loading"))
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 32)
                }
            }
        }
        .onChange(of: presentationGeneration) {
            expanded = nil
            filter = .all
        }
        .onChange(of: defaultExpanded) { expanded = nil }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                    expanded = !isExpanded
                }
            } label: {
                HStack(spacing: 6) {
                    Text(L("Reminders"))
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                    if !isExpanded, let data {
                        Text("\(data.snapshot.incompleteCount)")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    BoardChevron(isExpanded: isExpanded)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(BoardButtonStyle())
            .accessibilityValue(isExpanded ? L("Expanded") : L("Collapsed"))
            .help(isExpanded ? L("Collapse") : L("Expand"))
            .accessibilityIdentifier("calendar-popover-reminders-board-header")

            if let onCreateReminder {
                Button(action: onCreateReminder) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(BoardButtonStyle())
                .help(L("New Reminder"))
                .accessibilityLabel(L("New Reminder"))
                .accessibilityIdentifier("reminders-board-add")
            }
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
    }

    @ViewBuilder
    private func boardContent(_ data: RemindersBoardData) -> some View {
        let snapshot = data.snapshot
        let groups = snapshot.groups(matching: filter)
        if !snapshot.groups.isEmpty || filter != .all {
            filters(snapshot)
        }
        if groups.isEmpty {
            Label(filter.emptyText, systemImage: "checkmark.circle")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 40)
                .accessibilityIdentifier("reminders-board-empty")
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(groups) { group in
                    BoardGroupView(group: group, groupingMode: groupingMode) { row in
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
                        }
                    }
                }
            }
            .id(filter)
            .id(presentationGeneration)
        }
    }

    private func filters(_ snapshot: BoardSnapshot) -> some View {
        HStack(spacing: 2) {
            ForEach(RemindersBoardFilter.allCases, id: \.self) { scope in
                let count = snapshot.incompleteCount(for: scope)
                let selected = scope == filter
                Button {
                    filter = scope
                } label: {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 4) {
                            Text(scope.title)
                            Text("\(count)")
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .monospacedDigit()
                        }
                        .fixedSize()
                        Text(scope.title)
                    }
                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 25)
                    .foregroundStyle(Color.primary.opacity(selected ? 1 : 0.72))
                    .background(selected ? Color.accentColor.opacity(0.2) : .clear, in: .rect(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(BoardButtonStyle())
                .help(LF("%d incomplete", count))
                .accessibilityLabel(scope.title)
                .accessibilityValue(LF("%d incomplete", count))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("reminders-board-filter-\(scope.rawValue)")
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.045), in: .rect(cornerRadius: 8))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: filter)
    }
}

private struct BoardGroupView<Row: View>: View {
    let group: BoardSnapshotGroup
    let groupingMode: RemindersBoardGroupingMode
    @ViewBuilder let content: (RemindersBoardRow) -> Row

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isCollapsed = false
    @State private var showAll = false

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 1) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
                    isCollapsed.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    let color = Color(boardColorHex: group.colorHex)
                    Image(systemName: groupingMode == .list ? "list.bullet" : "flag.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(color)
                        .frame(width: 19, height: 19)
                        .background(color.opacity(0.13), in: .rect(cornerRadius: 5))
                        .frame(width: 26)
                        .accessibilityHidden(true)
                    Text(group.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .help(group.title)
                    Text("\(group.incompleteCount)")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    Spacer(minLength: 4)
                    BoardChevron(isExpanded: !isCollapsed)
                }
                .padding(.trailing, 6)
                .frame(minHeight: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(BoardButtonStyle())
            .accessibilityLabel(group.title)
            .accessibilityValue(LF("%d incomplete", group.incompleteCount))
            .accessibilityHint(isCollapsed ? L("Expand") : L("Collapse"))
            .accessibilityIdentifier("reminders-board-group")

            if !isCollapsed {
                ForEach(group.visibleRows(showAll: showAll), content: content)
                if group.hiddenCount > 0 {
                    Button {
                        showAll.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Text(showAll
                                ? LF("Show first %d", BoardSnapshotGroup.previewLimit)
                                : LF("Show %d more", group.hiddenCount))
                            Image(systemName: showAll ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.leading, 31)
                        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(BoardButtonStyle())
                    .accessibilityIdentifier("reminders-board-more")
                }
            }
        }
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
    private var showsPriority: Bool { groupingMode == .list && row.priority != .none && !row.isCompleted }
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
                    .frame(width: 26, height: 28)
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
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(dateColor)
                            .fixedSize()
                    }
                }
                .padding(.leading, 5)
                .padding(.trailing, 6)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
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
                        .frame(minHeight: 28)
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
