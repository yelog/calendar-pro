import XCTest
import EventKit
import SwiftUI
@testable import CalendarPro

final class BoardSnapshotTests: XCTestCase {
    private let calendar = BoardSnapshotTests.makeCalendar()

    private static func makeCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }

    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 16, hour: 12))!
    }

    private func makeDate(_ month: Int, _ day: Int, hour: Int = 12, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func makeReminder(
        title: String,
        listName: String = "Inbox",
        priority: Int = 0,
        due: Date? = nil,
        includesTime: Bool = true,
        isCompleted: Bool = false,
        completedAt: Date? = nil,
        listIdentifier: String? = nil
    ) -> EKReminder {
        let store = EKEventStore()
        let reminder = EKReminder(eventStore: store)
        let list = EKCalendar(for: .reminder, eventStore: store)
        list.setValue(listIdentifier ?? listName, forKey: "calendarIdentifier")
        list.title = listName
        reminder.calendar = list
        reminder.title = title
        reminder.priority = priority
        reminder.isCompleted = isCompleted
        // Only assign completionDate when explicitly given: in EventKit it is
        // coupled with isCompleted (assigning nil flips isCompleted back to false).
        if let completedAt {
            reminder.completionDate = completedAt
        }

        if let due {
            var components = calendar.dateComponents([.year, .month, .day], from: due)
            if includesTime {
                components.hour = calendar.component(.hour, from: due)
                components.minute = calendar.component(.minute, from: due)
            }
            reminder.dueDateComponents = components
        }

        return reminder
    }

    private func makeSnapshot(
        _ reminders: [EKReminder],
        groupingMode: RemindersBoardGroupingMode = .list,
        colorMode: RemindersBoardColorMode = .overdue,
        colorPreferences: BoardColorPreferences = .classic,
        showCompleted: Bool = false,
        retentionSeconds: Int = 0
    ) -> BoardSnapshot {
        BoardSnapshot.make(
            reminders: reminders,
            now: now,
            calendar: calendar,
            groupingMode: groupingMode,
            colorMode: colorMode,
            colorPreferences: colorPreferences,
            showCompleted: showCompleted,
            retentionSeconds: retentionSeconds
        )
    }

    // MARK: - Priority mapping

    func testPriorityMappingCoversEKPriorityRanges() {
        XCTAssertEqual(ReminderBoardPriority(ekPriority: 0), .none)
        XCTAssertEqual(ReminderBoardPriority(ekPriority: 1), .high)
        XCTAssertEqual(ReminderBoardPriority(ekPriority: 3), .high)
        XCTAssertEqual(ReminderBoardPriority(ekPriority: 4), .medium)
        XCTAssertEqual(ReminderBoardPriority(ekPriority: 6), .medium)
        XCTAssertEqual(ReminderBoardPriority(ekPriority: 7), .low)
        XCTAssertEqual(ReminderBoardPriority(ekPriority: 9), .low)
        XCTAssertEqual(ReminderBoardPriority(ekPriority: 10), .none)
        XCTAssertEqual(ReminderBoardPriority(ekPriority: -1), .none)
    }

    // MARK: - Grouping

    func testReminderLabelsUseAppLanguageEvenWhenTranslationMatchesKey() {
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defer { defaults.setVolatileDomain(original, forName: domain) }
        var arguments = original
        arguments[AppLocalization.appLanguageDefaultsKey] = AppLanguage.simplifiedChinese.rawValue
        defaults.setVolatileDomain(arguments, forName: domain)
        XCTAssertEqual(L("提醒清单"), "提醒清单")
        XCTAssertEqual(RemindersBoardGroupingMode.date.displayTitle, "按日期")
        XCTAssertEqual(RemindersBoardFilter.allCases.map(\.title), ["全部", "今天", "逾期", "无日期"])
        arguments[AppLocalization.appLanguageDefaultsKey] = AppLanguage.english.rawValue
        defaults.setVolatileDomain(arguments, forName: domain)
        XCTAssertEqual(L("提醒清单"), "Reminder List")
        XCTAssertEqual(RemindersBoardFilter.allCases.map(\.title), ["All", "Today", "Overdue", "No Date"])
    }

    func testGroupingByDateCombinesFutureBucketsAndKeepsHistoryLast() {
        let snapshot = makeSnapshot(
            [
                makeReminder(title: "someday"),
                makeReminder(title: "later", due: makeDate(12, 1)),
                makeReminder(title: "yesterday", due: makeDate(10, 15)),
                makeReminder(title: "today", due: now, includesTime: false),
                makeReminder(title: "tomorrow", due: makeDate(10, 17)),
                makeReminder(title: "done", due: makeDate(10, 15), isCompleted: true)
            ],
            groupingMode: .date,
            showCompleted: true
        )

        XCTAssertEqual(snapshot.groups.map(\.title), [L("逾期"), L("All Today"), L("接下来"), L("无日期"), L("已完成")])
        XCTAssertEqual(snapshot.groups.map { $0.rows.map(\.title) }, [
            ["yesterday"], ["today"], ["tomorrow", "later"], ["someday"], ["done"]
        ])
        XCTAssertEqual(snapshot.groups.map(\.incompleteCount), [1, 1, 2, 1, 0])
        XCTAssertEqual(snapshot.incompleteCount, 5)
        XCTAssertEqual(snapshot.groups(matching: .today).first?.rows.first?.dueLabel, L("All Day"))
    }

    func testDateGroupingPreservesPositionUntilUndoExpiresAndSkipsEmptyGroups() throws {
        let first = makeReminder(title: "first", due: makeDate(10, 16, hour: 8))
        let second = makeReminder(title: "second", due: makeDate(10, 16, hour: 9))
        first.completionDate = now.addingTimeInterval(-1)
        let pending = makeSnapshot([second, first], groupingMode: .date, retentionSeconds: 3)
        XCTAssertEqual(pending.groups.map(\.title), [L("All Today")])
        XCTAssertEqual(pending.groups.first?.rows.map(\.title), ["first", "second"])
        XCTAssertTrue(try XCTUnwrap(pending.groups(matching: .today).first?.rows.first).isPendingHide)
        XCTAssertEqual(pending.incompleteCount(for: .today), 1)

        let expired = makeSnapshot([second, first], groupingMode: .date, retentionSeconds: 1)
        XCTAssertEqual(expired.groups.flatMap(\.rows).map(\.title), ["second"])
        let restored = makeSnapshot([second, first], groupingMode: .date, showCompleted: true)
        XCTAssertEqual(restored.groups.map(\.title), [L("All Today"), L("已完成")])
        XCTAssertTrue(try XCTUnwrap(restored.groups.last?.rows.first?.dueLabel).hasPrefix(L("All Today")))
    }

    func testGroupingByListUsesListNameAndSortsGroupsByName() {
        let snapshot = makeSnapshot([
            makeReminder(title: "beta", listName: "Work"),
            makeReminder(title: "alpha", listName: "Home")
        ])

        XCTAssertEqual(snapshot.groups.map(\.title), ["Home", "Work"])
        XCTAssertEqual(snapshot.groups[0].rows.map(\.title), ["alpha"])
        XCTAssertEqual(snapshot.groups[1].rows.map(\.title), ["beta"])
    }

    func testGroupingByPriorityOrdersHighMediumLowNoneAndSkipsEmptyGroups() {
        let snapshot = makeSnapshot(
            [
                makeReminder(title: "none-task", priority: 0),
                makeReminder(title: "low-task", priority: 7),
                makeReminder(title: "high-task", priority: 2),
                makeReminder(title: "medium-task", priority: 5)
            ],
            groupingMode: .priority
        )

        XCTAssertEqual(snapshot.groups.flatMap(\.rows).map(\.title), ["high-task", "medium-task", "low-task", "none-task"])
        XCTAssertEqual(snapshot.groups[0].rows.map(\.title), ["high-task"])
        XCTAssertEqual(snapshot.groups[3].rows.map(\.title), ["none-task"])

        let single = makeSnapshot(
            [makeReminder(title: "high-task", priority: 1)],
            groupingMode: .priority
        )
        XCTAssertEqual(single.groups.count, 1)
    }

    // MARK: - Row sorting

    func testRowsSortByDueDateWithNoDateLastThenTitle() {
        let snapshot = makeSnapshot([
            makeReminder(title: "zebra", due: makeDate(10, 16, hour: 9)),
            makeReminder(title: "no-date-b", due: nil),
            makeReminder(title: "early", due: makeDate(10, 15, hour: 8)),
            makeReminder(title: "no-date-a", due: nil),
            makeReminder(title: "same-time-b", due: makeDate(10, 16, hour: 9)),
            makeReminder(title: "same-time-a", due: makeDate(10, 16, hour: 9))
        ])

        XCTAssertEqual(
            snapshot.groups[0].rows.map(\.title),
            ["early", "same-time-a", "same-time-b", "zebra", "no-date-a", "no-date-b"]
        )
    }

    func testFiltersCountAcrossGroupsAndSkipEmptyGroups() {
        let reminders = [
            makeReminder(title: "late", listName: "A", priority: 1, due: makeDate(10, 15)),
            makeReminder(title: "morning", listName: "B", due: makeDate(10, 16, hour: 8)),
            makeReminder(title: "evening", listName: "A", priority: 1, due: makeDate(10, 16, hour: 18)),
            makeReminder(title: "tomorrow", listName: "A", due: makeDate(10, 17)),
            makeReminder(title: "someday", listName: "B"),
            makeReminder(title: "done", listName: "C", due: makeDate(10, 15), isCompleted: true)
        ]
        for mode in RemindersBoardGroupingMode.allCases {
            let snapshot = makeSnapshot(reminders, groupingMode: mode, showCompleted: true)
            XCTAssertEqual(snapshot.incompleteCount(for: .all), 5)
            XCTAssertEqual(snapshot.incompleteCount(for: .today), 2)
            XCTAssertEqual(snapshot.incompleteCount(for: .overdue), 1)
            XCTAssertEqual(snapshot.incompleteCount(for: .undated), 1)
            XCTAssertEqual(snapshot.groups(matching: .all).flatMap(\.rows).count, 6)
            let today = snapshot.groups(matching: .today)
            XCTAssertEqual(today.map(\.incompleteCount), mode == .date ? [2] : [1, 1])
            XCTAssertEqual(today.flatMap(\.rows).map(\.title), mode == .date ? ["morning", "evening"] : ["evening", "morning"])
            XCTAssertEqual(snapshot.groups(matching: .overdue).flatMap(\.rows).map(\.title), ["late"])
            XCTAssertEqual(snapshot.groups(matching: .undated).flatMap(\.rows).map(\.title), ["someday"])
        }
    }

    func testFilteredLastItemCanBeUndoneUntilRetentionExpires() throws {
        let reminder = makeReminder(title: "Call", due: makeDate(10, 15))
        reminder.completionDate = now.addingTimeInterval(-1)
        let snapshot = makeSnapshot([reminder], retentionSeconds: 3)
        let group = try XCTUnwrap(snapshot.groups(matching: .overdue).first)
        XCTAssertEqual(snapshot.incompleteCount(for: .overdue), 0)
        XCTAssertEqual(group.incompleteCount, 0)
        XCTAssertTrue(try XCTUnwrap(group.rows.first).isPendingHide)
        XCTAssertTrue(makeSnapshot([reminder], retentionSeconds: 1).groups(matching: .overdue).isEmpty)

        reminder.isCompleted = false
        let restored = makeSnapshot([reminder], retentionSeconds: 3)
        XCTAssertEqual(restored.incompleteCount(for: .overdue), 1)
        XCTAssertFalse(try XCTUnwrap(restored.groups.first?.rows.first).isPendingHide)
    }

    func testLongListKeepsAllTasksAheadOfHistory() throws {
        let tasks = (1...57).map { makeReminder(title: String(format: "task %02d", $0)) }
        let done = makeReminder(title: "old", due: makeDate(9, 1), isCompleted: true)
        let group = try XCTUnwrap(makeSnapshot([done] + tasks, showCompleted: true).groups.first)
        XCTAssertEqual(group.incompleteCount, 57)
        XCTAssertEqual(group.rows.dropLast().map(\.id), tasks.map(\.boardIdentifier))
        XCTAssertEqual(group.rows.last?.title, "old")
    }

    @MainActor
    func testReminderFocusOnlyOffersIncompleteRemindersWhenAvailable() throws {
        let reminder = makeReminder(title: "Review draft")
        let item = CalendarItem.reminder(reminder)
        var titles: [String] = []
        let start: (String) -> Void = { titles.append($0) }
        let event = CalendarItem.event(EKEvent(eventStore: EKEventStore()))
        XCTAssertNil(ReminderFocusMenu.action(for: event, hidingTitles: false, start: start))
        XCTAssertNil(ReminderFocusMenu.action(for: item, hidingTitles: false, start: nil))

        let action = try XCTUnwrap(ReminderFocusMenu.action(for: item, hidingTitles: false, start: start))
        action()
        XCTAssertEqual(titles, ["Review draft"])
        XCTAssertFalse(reminder.isCompleted)
        reminder.isCompleted = true
        XCTAssertNil(ReminderFocusMenu.action(for: item, hidingTitles: false, start: start))
        action()
        XCTAssertEqual(titles.count, 1)
    }

    @MainActor
    func testReminderFocusHonorsHiddenAndBlankTitles() {
        let reminder = makeReminder(title: "Private draft")
        var titles: [String] = []
        let start: (String) -> Void = { titles.append($0) }
        ReminderFocusMenu.action(for: .reminder(reminder), hidingTitles: true, start: start)?()
        XCTAssertEqual(reminder.title, "Private draft")
        reminder.title = "   "
        ReminderFocusMenu.action(for: .reminder(reminder), hidingTitles: false, start: start)?()
        XCTAssertEqual(titles, [L("Reminder"), L("Untitled")])
    }

    @MainActor
    func testReminderListScrollsBelowFixedHeaderInsideToolWindow() async throws {
        let reminders = [
            makeReminder(title: "归还图书", due: makeDate(10, 15, hour: 17)),
            makeReminder(title: "英语口语练习", due: makeDate(10, 16, hour: 21)),
            makeReminder(title: "力量训练三组、跳绳 100 次、慢跑 1 公里，最后做拉伸放松", due: makeDate(10, 16, hour: 21, minute: 30))
        ] + (1...54).map { day in
            makeReminder(title: "整理阅读笔记 · 第 \(day) 天", due: calendar.date(byAdding: .day, value: day, to: now))
        }
        let data = RemindersBoardData(reminders: reminders, snapshot: makeSnapshot(reminders, groupingMode: .date))
        let list = RemindersBoardSection(
            data: data, groupingMode: .date, colorPreferences: .classic,
            showCompleted: false, selectedEventIdentifier: nil, onToggleReminder: { _ in },
            onOpenReminder: { _ in }, onCreateReminder: {}, onChangeGrouping: { _ in },
            onChangeShowCompleted: { _ in }, accessService: nil, onClose: {}
        )
        .environment(\.colorScheme, .dark)
        let size = CGSize(width: 460, height: 560)
        let panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentViewController = NSHostingController(rootView: list)
        panel.setContentSize(size)
        let content = try XCTUnwrap(panel.contentView)
        content.layoutSubtreeIfNeeded()
        await Task.yield()
        content.layoutSubtreeIfNeeded()
        func scrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            for child in view.subviews {
                if let scroll = scrollView(in: child) { return scroll }
            }
            return nil
        }
        let scroll = try XCTUnwrap(scrollView(in: content))
        let document = try XCTUnwrap(scroll.documentView)
        XCTAssertGreaterThan(document.bounds.height, scroll.contentSize.height)
        XCTAssertLessThanOrEqual(document.bounds.width, scroll.contentSize.width + 1)
        XCTAssertLessThan(scroll.bounds.height, size.height - 60)
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let image = NSImage(size: content.bounds.size)
        image.addRepresentation(bitmap)
        let attachment = XCTAttachment(image: image)
        attachment.name = "reminder-list-57"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testSameTitleAndDateInDifferentListsRouteToTheCorrectReminder() throws {
        let first = makeReminder(title: "Pay", listName: "Personal", due: now)
        let second = makeReminder(title: "Pay", listName: "Work", due: now)
        let reminders = [second, first]
        let board = RemindersBoardData(reminders: reminders, snapshot: makeSnapshot(reminders))
        let groups = board.snapshot.groups(matching: .today)
        let personal = try XCTUnwrap(groups.first { $0.title == "Personal" }?.rows.first)
        let work = try XCTUnwrap(groups.first { $0.title == "Work" }?.rows.first)
        XCTAssertTrue(board.remindersByID[personal.id] === first)
        XCTAssertTrue(board.remindersByID[work.id] === second)
    }

    func testSameNamedListsStaySeparate() throws {
        let first = makeReminder(title: "Personal task", listName: "Inbox", listIdentifier: "personal-inbox")
        let second = makeReminder(title: "Work task", listName: "Inbox", listIdentifier: "work-inbox")
        let snapshot = makeSnapshot([first, second])

        XCTAssertEqual(snapshot.groups.count, 2)
        XCTAssertEqual(snapshot.groups.map(\.title), ["Inbox (1)", "Inbox (2)"])
        XCTAssertNotEqual(snapshot.groups[0].id, snapshot.groups[1].id)
    }

    func testRelativeDateLabelsKeepExplicitTimesAndDateOnlyPrecision() throws {
        let recurring = makeReminder(title: "today", due: makeDate(10, 16, hour: 9, minute: 30))
        recurring.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil))
        let rows = try XCTUnwrap(makeSnapshot([
            makeReminder(title: "yesterday", due: makeDate(10, 15), includesTime: false),
            recurring,
            makeReminder(title: "tomorrow", due: makeDate(10, 17), includesTime: false),
            makeReminder(title: "later", due: makeDate(10, 18)),
            makeReminder(title: "undated")
        ]).groups.first?.rows)
        XCTAssertEqual(rows[0].dueLabel, L("All Yesterday"))
        XCTAssertTrue(rows[1].isRecurring)
        let time = DateFormatter()
        time.locale = AppLocalization.locale
        time.calendar = calendar
        time.timeZone = calendar.timeZone
        time.setLocalizedDateFormatFromTemplate("Hm")
        let expectedTime = time.string(from: makeDate(10, 16, hour: 9, minute: 30))
        let dated = makeSnapshot([recurring], groupingMode: .date)
        XCTAssertEqual(dated.groups.first?.rows.first?.dueLabel, expectedTime)
        XCTAssertEqual(rows[1].dueLabel, L("All Today") + " " + expectedTime)
        XCTAssertNotEqual(rows[1].dueLabel, rows[1].dueText)
        XCTAssertEqual(rows[2].dueLabel, L("All Tomorrow"))
        XCTAssertEqual(rows[3].dueLabel, rows[3].dueText)
        XCTAssertNil(rows[4].dueLabel)
    }

    // MARK: - Time buckets

    func testTimeBucketBoundaries() {
        let cases: [(due: Date?, expected: ReminderBoardTimeBucket)] = [
            (makeDate(10, 15, hour: 23, minute: 59), .past),
            (makeDate(10, 16, hour: 0, minute: 0), .today),
            (makeDate(10, 17, hour: 0, minute: 0), .thisWeek),
            (makeDate(10, 22, hour: 23, minute: 59), .thisWeek),
            (makeDate(10, 23, hour: 0, minute: 0), .later),
            (nil, .none)
        ]

        for (due, expected) in cases {
            XCTAssertEqual(
                ReminderBoardTimeBucket.resolve(dueDate: due, now: now, calendar: calendar),
                expected,
                "due \(String(describing: due)) should resolve to \(expected)"
            )
        }
    }

    // MARK: - Color resolution

    func testOverdueColorModeResolvesTwoColors() {
        let rows = makeSnapshot(
            [
                makeReminder(title: "overdue", due: makeDate(10, 10)),
                makeReminder(title: "today", due: makeDate(10, 16)),
                makeReminder(title: "later", due: makeDate(10, 30))
            ]
        ).groups[0].rows

        let colorByTitle = Dictionary(uniqueKeysWithValues: rows.map { ($0.title, $0.colorHex) })
        XCTAssertEqual(colorByTitle["overdue"], BoardColorPreferences.classic.overdue)
        XCTAssertEqual(colorByTitle["today"], BoardColorPreferences.classic.notOverdue)
        XCTAssertEqual(colorByTitle["later"], BoardColorPreferences.classic.notOverdue)
    }

    func testTimeBucketColorModeMapsBuckets() {
        let rows = makeSnapshot(
            [
                makeReminder(title: "past", due: makeDate(10, 10)),
                makeReminder(title: "today", due: makeDate(10, 16)),
                makeReminder(title: "this-week", due: makeDate(10, 20)),
                makeReminder(title: "later", due: makeDate(11, 1))
            ],
            colorMode: .timeBucket
        ).groups[0].rows

        let colorByTitle = Dictionary(uniqueKeysWithValues: rows.map { ($0.title, $0.colorHex) })
        XCTAssertEqual(colorByTitle["past"], BoardColorPreferences.classic.past)
        XCTAssertEqual(colorByTitle["today"], BoardColorPreferences.classic.today)
        XCTAssertEqual(colorByTitle["this-week"], BoardColorPreferences.classic.thisWeek)
        XCTAssertEqual(colorByTitle["later"], BoardColorPreferences.classic.later)
    }

    func testNoDateRowAlwaysUsesNoDateColor() {
        for colorMode in RemindersBoardColorMode.allCases {
            let rows = makeSnapshot(
                [makeReminder(title: "someday", due: nil)],
                colorMode: colorMode
            ).groups[0].rows

            XCTAssertEqual(rows.first?.colorHex, BoardColorPreferences.classic.noDate)
            XCTAssertNil(rows.first?.dueText)
        }
    }

    func testCompletedRowsUseCompletedColorAndFilterByShowCompleted() {
        let reminders = [
            makeReminder(title: "done", due: makeDate(10, 10), isCompleted: true),
            makeReminder(title: "done-no-date", due: nil, isCompleted: true),
            makeReminder(title: "todo", due: makeDate(10, 17))
        ]

        for colorMode in RemindersBoardColorMode.allCases {
            let visible = makeSnapshot(reminders, colorMode: colorMode, showCompleted: true)
                .groups[0].rows
            XCTAssertEqual(visible.count, 3)

            let done = visible.first { $0.title == "done" }
            XCTAssertEqual(done?.colorHex, BoardColorPreferences.classic.completed)
            XCTAssertTrue(done?.isCompleted ?? false)

            let doneNoDate = visible.first { $0.title == "done-no-date" }
            XCTAssertEqual(doneNoDate?.colorHex, BoardColorPreferences.classic.completed)
        }

        // Distinct noDate palette proves a completed no-date row gets the
        // completed color rather than the no-date one.
        var distinctPalette = BoardColorPreferences.classic
        distinctPalette.noDate = "#00FF00"

        let withDistinctNoDate = makeSnapshot(
            [makeReminder(title: "done-no-date", due: nil, isCompleted: true)],
            colorPreferences: distinctPalette,
            showCompleted: true
        ).groups[0].rows

        XCTAssertEqual(withDistinctNoDate.first?.colorHex, distinctPalette.completed)

        let hidden = makeSnapshot(reminders, showCompleted: false)
        XCTAssertEqual(hidden.groups[0].rows.map(\.title), ["todo"])
        XCTAssertEqual(hidden.incompleteCount, 1)
    }

    func testIncompleteCountCountsOnlyIncompleteRows() {
        let snapshot = makeSnapshot(
            [
                makeReminder(title: "a", isCompleted: true),
                makeReminder(title: "b"),
                makeReminder(title: "c")
            ],
            showCompleted: true
        )

        XCTAssertEqual(snapshot.groups[0].rows.count, 3)
        XCTAssertEqual(snapshot.incompleteCount, 2)
    }

    // MARK: - Completed retention window

    func testCompletedRowsFilterByRetentionWindowAndFlagPendingHide() {
        let snapshot = makeSnapshot(
            [
                makeReminder(
                    title: "fresh",
                    isCompleted: true,
                    completedAt: now.addingTimeInterval(-1)
                ),
                makeReminder(
                    title: "boundary",
                    isCompleted: true,
                    completedAt: now.addingTimeInterval(-3)
                ),
                makeReminder(
                    title: "stale",
                    isCompleted: true,
                    completedAt: now.addingTimeInterval(-10)
                )
            ],
            retentionSeconds: 3
        )

        // Strict boundary: a row completed exactly at now - retentionSeconds
        // is dropped. The completed-without-completionDate branch cannot be
        // built in memory (EventKit couples the two), so it has no test here.
        XCTAssertEqual(snapshot.groups[0].rows.map(\.title), ["fresh"])
        XCTAssertTrue(snapshot.groups[0].rows[0].isPendingHide)
        XCTAssertEqual(snapshot.incompleteCount, 0)
    }

    func testZeroRetentionHidesCompletedRowsImmediately() {
        let snapshot = makeSnapshot(
            [
                makeReminder(
                    title: "done",
                    isCompleted: true,
                    completedAt: now.addingTimeInterval(-0.5)
                ),
            ],
            retentionSeconds: 0
        )

        XCTAssertTrue(snapshot.groups.isEmpty)
    }

    func testShowCompletedModeKeepsAllRowsPersistentWithoutPendingHideFlag() {
        let snapshot = makeSnapshot(
            [
                makeReminder(
                    title: "fresh",
                    isCompleted: true,
                    completedAt: now.addingTimeInterval(-1)
                ),
                makeReminder(
                    title: "old",
                    isCompleted: true,
                    completedAt: now.addingTimeInterval(-3600)
                )
            ],
            showCompleted: true,
            retentionSeconds: 3
        )

        XCTAssertEqual(snapshot.groups[0].rows.map(\.title), ["fresh", "old"])
        XCTAssertFalse(snapshot.groups[0].rows.contains { $0.isPendingHide })
    }

    func testIncompleteRowsUnaffectedByRetentionWindow() {
        let snapshot = makeSnapshot(
            [
                makeReminder(title: "todo", due: makeDate(10, 17)),
                makeReminder(
                    title: "done",
                    isCompleted: true,
                    completedAt: now.addingTimeInterval(-1)
                )
            ],
            retentionSeconds: 3
        )

        XCTAssertEqual(snapshot.groups[0].rows.map(\.title), ["todo", "done"])
        XCTAssertFalse(snapshot.groups[0].rows[0].isPendingHide)
        XCTAssertTrue(snapshot.groups[0].rows[1].isPendingHide)
    }

    func testDateOnlyAndFloatingReminderStayOnTheirCivilDayAcrossZones() {
        var shanghai = Calendar(identifier: .gregorian)
        shanghai.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        var losAngeles = Calendar(identifier: .gregorian)
        losAngeles.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let fixed = makeReminder(title: "Fixed")
        let floating = makeReminder(title: "Floating")
        let dateOnly = makeReminder(title: "Date only")
        fixed.dueDateComponents = DateComponents(
            calendar: shanghai,
            timeZone: shanghai.timeZone,
            year: 2027,
            month: 1,
            day: 1,
            hour: 0,
            minute: 30
        )
        floating.dueDateComponents = DateComponents(
            calendar: shanghai,
            year: 2027,
            month: 1,
            day: 1,
            hour: 0,
            minute: 30
        )
        dateOnly.dueDateComponents = DateComponents(
            calendar: shanghai,
            timeZone: shanghai.timeZone,
            year: 2027,
            month: 1,
            day: 1
        )
        let appNow = losAngeles.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 12))!
        let snapshot = BoardSnapshot.make(
            reminders: [fixed, floating, dateOnly],
            now: appNow,
            calendar: losAngeles,
            groupingMode: .list,
            colorMode: .timeBucket,
            colorPreferences: .classic,
            showCompleted: false
        )
        let rows = Dictionary(uniqueKeysWithValues: snapshot.groups.flatMap(\.rows).map { ($0.title, $0) })

        XCTAssertEqual(rows["Fixed"]?.bucket, .past)
        XCTAssertTrue(rows["Fixed"]?.dueLabel?.hasPrefix(L("All Yesterday")) == true)
        XCTAssertEqual(rows["Floating"]?.bucket, .today)
        XCTAssertEqual(rows["Date only"]?.bucket, .today)
        XCTAssertEqual(rows["Date only"]?.dueLabel, L("All Today"))
        XCTAssertEqual(rows["Date only"]?.dueDate, losAngeles.startOfDay(for: appNow))
        XCTAssertEqual(rows["Floating"]?.dueDate, losAngeles.date(from: DateComponents(
            year: 2027, month: 1, day: 1, hour: 0, minute: 30
        )))
    }

    func testDueTextFormatterCacheChangesWithAppTimeZone() {
        var shanghai = Calendar(identifier: .gregorian)
        shanghai.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        var losAngeles = Calendar(identifier: .gregorian)
        losAngeles.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let instant = shanghai.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 0, minute: 30))!
        let reminder = makeReminder(title: "Fixed")
        reminder.dueDateComponents = shanghai.dateComponents(
            [.calendar, .timeZone, .year, .month, .day, .hour, .minute],
            from: instant
        )

        func row(in calendar: Calendar) -> RemindersBoardRow? {
            BoardSnapshot.make(
                reminders: [reminder],
                now: instant,
                calendar: calendar,
                groupingMode: .list,
                colorMode: .overdue,
                colorPreferences: .classic,
                showCompleted: false
            ).groups.first?.rows.first
        }

        func expectedText(in calendar: Calendar) -> String {
            let formatter = DateFormatter()
            formatter.locale = AppLocalization.locale
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.setLocalizedDateFormatFromTemplate("MdHm")
            return formatter.string(from: instant)
        }

        let shanghaiText = row(in: shanghai)?.dueText
        let losAngelesText = row(in: losAngeles)?.dueText

        XCTAssertEqual(shanghaiText, expectedText(in: shanghai))
        XCTAssertEqual(losAngelesText, expectedText(in: losAngeles))
        XCTAssertNotEqual(shanghaiText, losAngelesText)
        XCTAssertEqual(row(in: shanghai)?.dueText, shanghaiText)
    }

    // MARK: - Preset palettes

    func testPresetPalettesAreCompleteAndCustomHasNoPalette() {
        for preset in [BoardColorPreset.classic, .warm, .cool, .highContrast] {
            guard let palette = preset.colorPreferences else {
                XCTFail("\(preset) should provide a full palette")
                continue
            }

            for key in BoardColorKey.allCases {
                XCTAssertTrue(
                    palette.colorHex(for: key).hasPrefix("#"),
                    "\(preset).\(key) should be hex"
                )
            }
        }

        XCTAssertNil(BoardColorPreset.custom.colorPreferences)
    }

    func testPresetPalettesAreDistinct() {
        let palettes = [BoardColorPreset.classic, .warm, .cool, .highContrast]
            .compactMap(\.colorPreferences)
        XCTAssertEqual(Set(palettes).count, 4, "preset palettes should be distinct")
    }
}
