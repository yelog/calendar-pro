import AppKit
import EventKit
import Foundation
import SwiftUI

/// Board grouping mode: by reminder list or by priority tier.
enum RemindersBoardGroupingMode: String, Codable, CaseIterable, Identifiable {
    case list
    case priority

    var id: String { rawValue }

    var displayTitle: String {
        switch self {
        case .list: return L("按列表")
        case .priority: return L("按优先级")
        }
    }
}

/// Board color mode: overdue/not-overdue duo, or per-time-bucket colors.
enum RemindersBoardColorMode: String, Codable, CaseIterable, Identifiable {
    case overdue
    case timeBucket

    var id: String { rawValue }

    var displayTitle: String {
        switch self {
        case .overdue: return L("逾期着色")
        case .timeBucket: return L("时间分段着色")
        }
    }
}

/// Priority tier mapped from EKReminder.priority (0 none; 1-3 high; 4-6 medium;
/// 7-9 low). rawValue doubles as the group display order: high first, none last.
enum ReminderBoardPriority: Int, Codable, CaseIterable, Identifiable {
    case high = 0
    case medium = 1
    case low = 2
    case none = 3

    var id: Int { rawValue }

    init(ekPriority: Int) {
        switch ekPriority {
        case 1...3: self = .high
        case 4...6: self = .medium
        case 7...9: self = .low
        default: self = .none
        }
    }

    var colorKey: BoardColorKey {
        switch self {
        case .high: .priorityHigh
        case .medium: .priorityMedium
        case .low: .priorityLow
        case .none: .priorityNone
        }
    }

    var displayTitle: String { colorKey.displayTitle }
}

extension EKReminder {
    var boardPriority: ReminderBoardPriority {
        ReminderBoardPriority(ekPriority: priority)
    }

    var boardIdentifier: String {
        calendarItemIdentifier.isEmpty ? "unsaved-\(ObjectIdentifier(self))" : calendarItemIdentifier
    }
}

enum ReminderBoardTimeBucket: Equatable {
    case past
    case today
    case thisWeek
    case later
    case none

    static func resolve(
        dueDate: Date?,
        now: Date,
        calendar: Calendar
    ) -> ReminderBoardTimeBucket {
        guard let dueDate else { return .none }

        let dayStart = calendar.startOfDay(for: now)
        let dueStart = calendar.startOfDay(for: dueDate)

        if dueStart < dayStart {
            return .past
        }
        if dueStart == dayStart {
            return .today
        }

        // Week window: 7 days starting at today's midnight, exclusive of day 8.
        guard let weekEnd = calendar.date(byAdding: .day, value: 7, to: dayStart) else {
            return .later
        }
        return dueStart < weekEnd ? .thisWeek : .later
    }
}

enum RemindersBoardFilter: String, CaseIterable {
    case all, today, overdue, undated

    var title: String {
        switch self {
        case .all: L("All")
        case .today: L("All Today")
        case .overdue: L("逾期")
        case .undated: L("无日期")
        }
    }

    var emptyText: String {
        switch self {
        case .all: L("暂无提醒事项")
        case .today: L("Nothing due today")
        case .overdue: L("No overdue reminders")
        case .undated: L("No undated reminders")
        }
    }

    func includes(_ row: RemindersBoardRow) -> Bool {
        if row.isCompleted && !row.isPendingHide { return self == .all }
        switch self {
        case .all: return true
        case .today: return row.bucket == .today
        case .overdue: return row.bucket == .past
        case .undated: return row.bucket == .none
        }
    }
}

/// Display-ready board row derived from an EKReminder, colors resolved to hex.
struct RemindersBoardRow: Identifiable, Equatable {
    let id: String
    let title: String
    let listIdentifier: String
    let listName: String
    let listColorHex: String
    let isCompleted: Bool
    let isRecurring: Bool
    let dueDate: Date?
    let dueText: String?
    let dueLabel: String?
    let priority: ReminderBoardPriority
    let bucket: ReminderBoardTimeBucket
    let colorHex: String
    /// A recently completed row stays in place with an undo action.
    let isPendingHide: Bool
}

/// Board group; title and header color follow the grouping mode
/// (list name with list color, or priority tier with priority color).
struct BoardSnapshotGroup: Identifiable, Equatable {
    static let previewLimit = 4

    let id: String
    let title: String
    let colorHex: String
    let rows: [RemindersBoardRow]

    var incompleteCount: Int { rows.count { !$0.isCompleted } }

    // A disclosure takes as much space as the last reminder of a five-item list.
    var hiddenCount: Int {
        let remaining = rows.count - Self.previewLimit
        return remaining > 1 ? remaining : 0
    }

    func visibleRows(showAll: Bool) -> ArraySlice<RemindersBoardRow> {
        rows.dropLast(showAll ? 0 : hiddenCount)
    }
}

/// Publish the display snapshot and the EventKit objects for its actions together.
/// The panel's clock ticks independently of reminder loads.
struct RemindersBoardData {
    let snapshot: BoardSnapshot
    let remindersByID: [String: EKReminder]

    init(reminders: [EKReminder], snapshot: BoardSnapshot) {
        self.snapshot = snapshot
        remindersByID = Dictionary(reminders.map { ($0.boardIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

/// Board layout snapshot: grouped rows plus the incomplete count.
struct BoardSnapshot: Equatable {
    let groups: [BoardSnapshotGroup]
    let incompleteCount: Int

    func incompleteCount(for filter: RemindersBoardFilter) -> Int {
        guard filter != .all else { return incompleteCount }
        return groups.reduce(0) { count, group in
            count + group.rows.count { !$0.isCompleted && filter.includes($0) }
        }
    }

    func groups(matching filter: RemindersBoardFilter) -> [BoardSnapshotGroup] {
        guard filter != .all else { return groups }
        return groups.compactMap { group in
            let rows = group.rows.filter(filter.includes)
            guard !rows.isEmpty else { return nil }
            return BoardSnapshotGroup(id: group.id, title: group.title, colorHex: group.colorHex, rows: rows)
        }
    }

    /// Builds the grouped, sorted and colored snapshot for the given reminders.
    static func make(
        reminders: [EKReminder],
        now: Date,
        calendar: Calendar = .autoupdatingCurrent,
        groupingMode: RemindersBoardGroupingMode,
        colorMode: RemindersBoardColorMode,
        colorPreferences: BoardColorPreferences,
        showCompleted: Bool,
        retentionSeconds: Int = 0
    ) -> BoardSnapshot {
        let visibleReminders = reminders.filter { reminder in
            if showCompleted || !reminder.isCompleted {
                return true
            }
            return isWithinRetentionWindow(
                reminder,
                now: now,
                retentionSeconds: retentionSeconds
            )
        }

        let rows = visibleReminders
            .map {
                makeRow(
                    for: $0,
                    now: now,
                    calendar: calendar,
                    colorMode: colorMode,
                    colorPreferences: colorPreferences,
                    showCompleted: showCompleted,
                    retentionSeconds: retentionSeconds
                )
            }
            .sorted(by: comesBefore)

        let groups: [BoardSnapshotGroup]
        switch groupingMode {
        case .list:
            groups = listGroups(from: rows)
        case .priority:
            groups = priorityGroups(from: rows, colorPreferences: colorPreferences)
        }

        let incompleteCount = rows.count { !$0.isCompleted }
        return BoardSnapshot(groups: groups, incompleteCount: incompleteCount)
    }

    // MARK: - Row building

    private static func isWithinRetentionWindow(
        _ reminder: EKReminder,
        now: Date,
        retentionSeconds: Int
    ) -> Bool {
        guard retentionSeconds > 0, let completionDate = reminder.completionDate else {
            return false
        }
        return completionDate > now.addingTimeInterval(-Double(retentionSeconds))
    }

    private static func makeRow(
        for reminder: EKReminder,
        now: Date,
        calendar: Calendar,
        colorMode: RemindersBoardColorMode,
        colorPreferences: BoardColorPreferences,
        showCompleted: Bool,
        retentionSeconds: Int
    ) -> RemindersBoardRow {
        let dueDate = reminder.dueDateComponents.flatMap {
            CalendarItemDateResolver.reminderDate(from: $0, calendar: calendar)
        }
        let hasExplicitTime = reminder.dueDateComponents.map { components in
            components.hour != nil || components.minute != nil || components.second != nil
        } ?? false
        let bucket = ReminderBoardTimeBucket.resolve(dueDate: dueDate, now: now, calendar: calendar)
        let absoluteDate = dueDate.map { date in
            let dateTemplate = calendar.isDate(date, equalTo: now, toGranularity: .year) ? "Md" : "yMd"
            return dueText(for: date, template: dateTemplate + (hasExplicitTime ? "Hm" : ""), calendar: calendar)
        }
        let relativeDate = dueDate.flatMap { date -> String? in
            let day: String
            let start = calendar.startOfDay(for: now)
            let dueStart = calendar.startOfDay(for: date)
            switch calendar.dateComponents([.day], from: start, to: dueStart).day {
            case -1: day = L("All Yesterday")
            case 0: day = L("All Today")
            case 1: day = L("All Tomorrow")
            default: return nil
            }
            guard hasExplicitTime else { return day }
            return day + " " + dueText(for: date, template: "Hm", calendar: calendar)
        }
        let isPendingHide = !showCompleted
            && reminder.isCompleted
            && isWithinRetentionWindow(reminder, now: now, retentionSeconds: retentionSeconds)

        return RemindersBoardRow(
            id: reminder.boardIdentifier,
            title: reminder.title?.isEmpty == false ? reminder.title! : L("无标题"),
            listIdentifier: reminder.calendar?.calendarIdentifier ?? "unknown-list",
            listName: reminder.calendar?.title.isEmpty == false ? reminder.calendar!.title : L("未知列表"),
            listColorHex: hexString(from: reminder.calendar?.color),
            isCompleted: reminder.isCompleted,
            isRecurring: reminder.hasRecurrenceRules,
            dueDate: dueDate,
            dueText: absoluteDate,
            dueLabel: relativeDate ?? absoluteDate,
            priority: reminder.boardPriority,
            bucket: bucket,
            colorHex: resolveColorHex(
                isCompleted: reminder.isCompleted,
                bucket: bucket,
                colorMode: colorMode,
                colorPreferences: colorPreferences
            ),
            isPendingHide: isPendingHide
        )
    }

    private static func resolveColorHex(
        isCompleted: Bool,
        bucket: ReminderBoardTimeBucket,
        colorMode: RemindersBoardColorMode,
        colorPreferences: BoardColorPreferences
    ) -> String {
        if isCompleted {
            return colorPreferences.completed
        }
        guard bucket != .none else {
            return colorPreferences.noDate
        }

        switch colorMode {
        case .overdue:
            return bucket == .past ? colorPreferences.overdue : colorPreferences.notOverdue
        case .timeBucket:
            switch bucket {
            case .past: return colorPreferences.past
            case .today: return colorPreferences.today
            case .thisWeek: return colorPreferences.thisWeek
            case .later: return colorPreferences.later
            case .none: return colorPreferences.noDate
            }
        }
    }

    // MARK: - Sorting and grouping

    private static func comesBefore(_ lhs: RemindersBoardRow, _ rhs: RemindersBoardRow) -> Bool {
        let lhsArchived = lhs.isCompleted && !lhs.isPendingHide
        let rhsArchived = rhs.isCompleted && !rhs.isPendingHide
        if lhsArchived != rhsArchived { return !lhsArchived }
        switch (lhs.dueDate, rhs.dueDate) {
        case let (left?, right?) where left != right: return left < right
        case (.some, .none): return true
        case (.none, .some): return false
        default: break
        }
        let order = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
    }

    private static func listGroups(from rows: [RemindersBoardRow]) -> [BoardSnapshotGroup] {
        let grouped = Dictionary(grouping: rows, by: \.listIdentifier)
        let titlesByName = Dictionary(grouping: grouped.keys) {
            grouped[$0]?.first?.listName ?? L("未知列表")
        }
        let displayTitles = titlesByName.reduce(into: [String: String]()) { titles, entry in
            let sortedIDs = entry.value.sorted()
            for (offset, id) in sortedIDs.enumerated() {
                titles[id] = sortedIDs.count == 1
                    ? entry.key
                    : "\(entry.key) (\(offset + 1))"
            }
        }
        return grouped
            .sorted {
                let comparison = ($0.value.first?.listName ?? "").localizedCaseInsensitiveCompare(
                    $1.value.first?.listName ?? ""
                )
                return comparison == .orderedSame ? $0.key < $1.key : comparison == .orderedAscending
            }
            .map { listIdentifier, groupRows in
                BoardSnapshotGroup(
                    id: "list-\(listIdentifier)",
                    title: displayTitles[listIdentifier] ?? L("未知列表"),
                    colorHex: groupRows.first?.listColorHex ?? "#8E8E93",
                    rows: groupRows
                )
            }
    }

    private static func priorityGroups(
        from rows: [RemindersBoardRow],
        colorPreferences: BoardColorPreferences
    ) -> [BoardSnapshotGroup] {
        ReminderBoardPriority.allCases.compactMap { priority in
            let groupRows = rows.filter { $0.priority == priority }
            guard !groupRows.isEmpty else { return nil }

            return BoardSnapshotGroup(
                id: "priority-\(priority.rawValue)",
                title: priority.displayTitle,
                colorHex: colorPreferences.colorHex(for: priority.colorKey),
                rows: groupRows
            )
        }
    }

    // MARK: - Display helpers

    // DateFormatter creation is expensive; cache by precision, locale, calendar
    // and time zone. The lock also guards tests running off the main thread.
    private nonisolated(unsafe) static var dueTextFormatters: [String: DateFormatter] = [:]
    private static let dueTextFormattersLock = NSLock()

    private static func dueText(for date: Date, template: String, calendar: Calendar) -> String {
        let locale = AppLocalization.locale
        let key = "\(template)-\(locale.identifier)-\(calendar.identifier)-\(calendar.timeZone.identifier)"

        dueTextFormattersLock.lock()
        defer { dueTextFormattersLock.unlock() }

        if let cached = dueTextFormatters[key] {
            return cached.string(from: date)
        }

        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        dueTextFormatters[key] = formatter
        return formatter.string(from: date)
    }

    /// Converts to "#RRGGBB" in sRGB; falls back to neutral gray otherwise.
    static func hexString(from color: NSColor?) -> String {
        guard let srgb = color?.usingColorSpace(.sRGB) else {
            return "#8E8E93"
        }

        let red = Int(round(srgb.redComponent * 255))
        let green = Int(round(srgb.greenComponent * 255))
        let blue = Int(round(srgb.blueComponent * 255))
        return String(format: "#%02X%02X%02X", red, green, blue)
    }
}

extension Color {
    /// Creates a color from a "#RRGGBB" string; falls back to the secondary
    /// label color when parsing fails.
    init(boardColorHex hex: String) {
        let value = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard value.count == 6, let integer = UInt64(value, radix: 16) else {
            self.init(nsColor: .secondaryLabelColor)
            return
        }

        self.init(
            red: Double((integer >> 16) & 0xFF) / 255,
            green: Double((integer >> 8) & 0xFF) / 255,
            blue: Double(integer & 0xFF) / 255
        )
    }
}
