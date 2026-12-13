import XCTest
import EventKit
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
            XCTAssertEqual(snapshot.groups(matching: .today).map(\.incompleteCount), [1, 1])
            XCTAssertEqual(snapshot.groups(matching: .today).flatMap(\.rows).map(\.title), ["evening", "morning"])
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

    func testGroupPreviewKeepsTasksAheadOfHistoryAndExpandsWithoutChangingOrder() throws {
        let tasks = (1...5).map { makeReminder(title: "task \($0)") }
        let small = try XCTUnwrap(makeSnapshot(tasks).groups.first)
        XCTAssertEqual(small.hiddenCount, 0)
        XCTAssertEqual(small.visibleRows(showAll: false).count, 5)

        let done = makeReminder(title: "old", due: makeDate(9, 1), isCompleted: true)
        let group = try XCTUnwrap(makeSnapshot([done] + tasks, showCompleted: true).groups.first)
        XCTAssertEqual(group.hiddenCount, 2)
        XCTAssertEqual(group.incompleteCount, 5)
        XCTAssertEqual(group.visibleRows(showAll: false).map(\.title), ["task 1", "task 2", "task 3", "task 4"])
        XCTAssertEqual(Array(group.visibleRows(showAll: true)), group.rows)
        XCTAssertEqual(group.rows.last?.title, "old")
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
