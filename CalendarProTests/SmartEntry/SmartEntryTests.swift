import XCTest
@testable import CalendarPro

enum SmartEntrySamples {
    static let mixed = "【设计组】12 月 22 日 14:00–15:00 在松林厅开新品评审会。请在 12 月 21 日 17:00 前提交原型。"
    static let chat = "下周二 3 点在松林厅评审新版首页，约一小时。\n昨天的方案不用发了。"
    static let header = "2026 年 12 月 19 日 周六 10:48\n"
    static let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return value
    }()
    static let catalog = SmartEntrySourceCatalog(
        eventSources: [.init(id: "work", kind: .event, title: "工作", accountTitle: "iCloud")],
        reminderSources: [.init(id: "inbox", kind: .reminder, title: "收件箱", accountTitle: "iCloud")],
        eventAccess: .ready, reminderAccess: .ready
    )

    static func day(_ day: Int, hour: Int = 0, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    static func build(
        _ text: String, screenshot: Bool = false, messageDate: Date? = nil,
        extraction: SmartEntryExtraction? = nil
    ) -> SmartEntryBuildResult {
        SmartEntryDraftBuilder.build(
            extraction: extraction ?? SmartEntryBasicExtractor.extract(text),
            context: SmartEntryBuildContext(
                now: day(19, hour: 10), selectedDate: day(23), calendar: calendar,
                origin: screenshot ? .screenshot : .typedText, userProvidedMessageDate: messageDate,
                sourceText: text, catalog: catalog
            )
        )
    }

    static func existing(_ start: Date, end: Date? = nil, title: String = "其他会议") -> SmartEntryExistingItem {
        SmartEntryExistingItem(
            id: "existing", kind: end == nil ? .reminder : .event, title: title,
            calendarIdentifier: "other", calendarTitle: "Other", startDate: start, endDate: end, includesTime: true
        )
    }
}

final class SmartEntryTests: XCTestCase {
    private typealias Sample = SmartEntrySamples

    func testTimePhrasesAndRanges() {
        XCTAssertEqual(SmartEntryTimeParser.parse("下午 3 点半")?.startMinutes, 930)
        XCTAssertEqual(SmartEntryTimeParser.parse("下午三点至四点")?.durationMinutes, 60)
        XCTAssertEqual(SmartEntryTimeParser.parse("14:00–15:00")?.durationMinutes, 60)
        XCTAssertEqual(SmartEntryTimeParser.parse("09:30")?.startMinutes, 570)
        XCTAssertEqual(SmartEntryTimeParser.parse("3 点")?.ambiguousHour?.secondMinutes, 900)
        XCTAssertEqual(SmartEntryTimeParser.parse("14:00–13:00")?.endBeforeStart, true)
        XCTAssertEqual(SmartEntryDurationParser.parse("一个半小时"), 90)
        XCTAssertEqual(SmartEntryDurationParser.parse("持续半小时"), 30)
    }

    func testMixedMessagePreservesOrderLocationAndSeparateDeadlines() throws {
        let result = Sample.build(Sample.mixed)
        XCTAssertEqual(result.drafts.map(\.title), ["新品评审会", "提交原型"])
        let event = try XCTUnwrap(result.drafts.first)
        let reminder = try XCTUnwrap(result.drafts.last)
        XCTAssertEqual(event.kind, .event)
        XCTAssertEqual(event.day, Sample.day(22))
        XCTAssertEqual(event.startMinutes, 840)
        XCTAssertEqual(event.durationMinutes, 60)
        XCTAssertFalse(event.usesDefaultDuration)
        XCTAssertEqual(event.notes, "松林厅")
        XCTAssertEqual(event.sourceIdentifier, "work")
        XCTAssertEqual(reminder.kind, .reminder)
        XCTAssertEqual(reminder.day, Sample.day(21))
        XCTAssertEqual(reminder.startMinutes, 1020)
        XCTAssertNil(reminder.durationMinutes)
        XCTAssertEqual(reminder.sourceIdentifier, "inbox")
    }

    func testMessageHeaderIsNotAnEventAndRelativeDateNeedsEvidence() throws {
        let unresolved = try XCTUnwrap(Sample.build(Sample.chat, screenshot: true).drafts.first)
        XCTAssertTrue(unresolved.unresolvedMessageDate)
        XCTAssertNil(unresolved.day)
        let result = Sample.build(Sample.header + Sample.chat, screenshot: true)
        XCTAssertEqual(result.drafts.count, 1)
        XCTAssertEqual(result.messageDate, Sample.day(19))
        var draft = try XCTUnwrap(result.drafts.first)
        XCTAssertEqual(draft.day, Sample.day(22))
        XCTAssertEqual(draft.notes, "松林厅")
        XCTAssertNil(draft.startMinutes)
        XCTAssertNil(SmartEntryValidator.resolve(draft, catalog: Sample.catalog, calendar: Sample.calendar))
        draft.selectAmbiguousHour(.second)
        let item = try XCTUnwrap(SmartEntryValidator.resolve(draft, catalog: Sample.catalog, calendar: Sample.calendar))
        XCTAssertEqual(item.startDate, Sample.day(22, hour: 15))
        XCTAssertEqual(item.endDate, Sample.day(22, hour: 16))
    }

    func testModelCannotSupplyMissingMessageDateOrInventLinks() throws {
        let item = SmartEntryExtractedItem(
            kind: "event", title: "评审", date: "2026-12-20", dateText: "下周二",
            startTime: "15:00", timeText: "3 点", notes: "https://zoom.us/j/123456789",
            sourceText: "https://zoom.us/j/123456789"
        )
        let extraction = SmartEntryExtraction(messageDate: "2026-12-19", items: [item])
        let draft = try XCTUnwrap(Sample.build(Sample.chat, screenshot: true, extraction: extraction).drafts.first)
        XCTAssertTrue(draft.unresolvedMessageDate)
        XCTAssertNotNil(draft.ambiguousHour)
        XCTAssertTrue(draft.notes.isEmpty)
        let corrected = Sample.build(Sample.chat, screenshot: true, messageDate: Sample.day(19), extraction: extraction)
        XCTAssertEqual(corrected.drafts.first?.day, Sample.day(22))
    }

    func testDateOnlyReminderAndSelectedDayForTimeOnlyText() throws {
        let draft = try XCTUnwrap(Sample.build("明天记得取件").drafts.first)
        let item = try XCTUnwrap(SmartEntryValidator.resolve(draft, catalog: Sample.catalog, calendar: Sample.calendar))
        XCTAssertEqual(item.kind, .reminder)
        XCTAssertFalse(item.includesTime)
        XCTAssertEqual(item.startDate, Sample.day(20))
        XCTAssertNil(item.endDate)
        XCTAssertEqual(Sample.build("14:30 开会").drafts.first?.day, Sample.day(23))
        XCTAssertNil(Sample.build("提醒我取件").drafts.first?.day)
        XCTAssertNil(Sample.build("14:30 开会", screenshot: true).drafts.first?.day)
    }

    func testWeekdayMismatchAndYearRolloverRequireConfirmation() {
        func parse(_ text: String) -> SmartEntryDateResolution {
            SmartEntryDateParser.parse(expression: text, isoDate: nil, now: Sample.day(19),
                                       origin: .typedText, messageDate: nil, calendar: Sample.calendar)
        }
        XCTAssertTrue(parse("12月22日周三").requiresConfirmation)
        XCTAssertFalse(parse("12月22日周二").requiresConfirmation)
        let january = parse("1月2日")
        XCTAssertTrue(january.requiresConfirmation)
        XCTAssertEqual(january.day.map { Sample.calendar.component(.year, from: $0) }, 2027)
        XCTAssertNil(parse("2026年2月30日").day)
    }

    func testExplicitTimeZoneConvertsToApplicationDayAndPreservesOriginalTime() throws {
        let converted = try XCTUnwrap(Sample.build("12月22日 UTC-05:00 14:00–15:00 开会").drafts.first)
        XCTAssertEqual(converted.day, Sample.day(23))
        XCTAssertEqual(converted.startMinutes, 180)
        XCTAssertEqual(converted.durationMinutes, 60)
        XCTAssertTrue(converted.originalZonedTime?.contains("14:00 UTC-05:00") == true)
        XCTAssertEqual(converted.title, "开会")
        let sameZone = try XCTUnwrap(Sample.build("北京时间12月22日14:00开会").drafts.first)
        XCTAssertEqual(sameZone.startMinutes, 840)
    }

    func testCancellationNoiseAndOverflow() {
        for text in ["验证码 345678，15:00 失效", "订单号 12345，明天配送", "优惠券明天到期", "明天的会议取消了", "周一不用交了", "10:48"] {
            XCTAssertTrue(Sample.build(text).drafts.isEmpty, text)
        }
        let result = Sample.build("周一开会。周二面试。周三上课。周四开会。周五聚餐。")
        XCTAssertEqual(result.drafts.count, 3)
        XCTAssertEqual(result.overflowCount, 2)
    }

    func testRequiredFieldsAndSourceTypeAreChecked() throws {
        var draft = SmartEntryDraft(sourceIndex: 0, kind: .event, title: " ", sourceIdentifier: "inbox")
        XCTAssertEqual(SmartEntryValidator.issues(for: draft, catalog: Sample.catalog, calendar: Sample.calendar),
                       [.missingTitle, .missingDate, .missingStartTime, .missingSource(.event)])
        draft = try XCTUnwrap(Sample.build("明天 15:00–14:00 开会").drafts.first)
        XCTAssertEqual(SmartEntryValidator.issues(for: draft, catalog: Sample.catalog, calendar: Sample.calendar), [.invalidDuration])
    }

    func testOverlappingAdjacentAndDuplicateSchedules() throws {
        let drafts = Sample.build(Sample.mixed).drafts
        let event = try XCTUnwrap(drafts.first)
        let reminder = try XCTUnwrap(drafts.last)
        let existing = [
            Sample.existing(Sample.day(22, hour: 13), end: Sample.day(22, hour: 14)),
            Sample.existing(Sample.day(22, hour: 15), end: Sample.day(22, hour: 16)),
            Sample.existing(Sample.day(22, hour: 14, minute: 30), end: Sample.day(22, hour: 15)),
            Sample.existing(Sample.day(22, hour: 14), end: Sample.day(22, hour: 15), title: "新品 评审会"),
            Sample.existing(Sample.day(21, hour: 17), title: reminder.title)
        ]
        func conflicts(_ draft: SmartEntryDraft) throws -> [SmartEntryConflictKind] {
            let item = try XCTUnwrap(SmartEntryValidator.resolve(draft, catalog: Sample.catalog, calendar: Sample.calendar))
            return SmartEntryValidator.conflicts(for: draft, resolved: item, existing: existing, calendar: Sample.calendar).map(\.kind)
        }
        XCTAssertEqual(try conflicts(event), [.duplicate, .overlap])
        XCTAssertEqual(try conflicts(reminder), [.duplicate])
    }

    func testDaylightSavingGapAndBothOccurrences() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let spring = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8)))
        let autumn = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 1)))
        XCTAssertEqual(SmartEntryValidator.resolveTime(day: spring, minutes: 150, calendar: calendar), .nonexistent)
        guard case let .repeated(first, second) = SmartEntryValidator.resolveTime(day: autumn, minutes: 90, calendar: calendar) else {
            return XCTFail("Expected both occurrences of 01:30")
        }
        XCTAssertEqual(second.timeIntervalSince(first), 3600)
        XCTAssertEqual(SmartEntryValidator.resolveTime(day: autumn, minutes: 90, calendar: calendar, repeatedChoice: .second), .valid(second))
    }

    func testEditTargetsPreserveDurationAndUnrelatedFields() throws {
        let drafts = Sample.build(Sample.mixed).drafts
        var event = try XCTUnwrap(drafts.first)
        func edit(_ text: String) -> SmartEntryRevisionOutcome {
            SmartEntryRevisionParser.parse(instruction: text, drafts: drafts, selectedIDs: Set(drafts.map(\.id)),
                                           now: Sample.day(19), calendar: Sample.calendar)
        }
        guard case .needsTarget = edit("改到下午三点") else { return XCTFail("Expected a target choice") }
        guard case let .patch(id, patch) = edit("评审改到下午 3 点") else { return XCTFail("Missing patch") }
        XCTAssertEqual(id, event.id)
        SmartEntryValidator.apply(patch, to: &event, calendar: Sample.calendar)
        XCTAssertEqual(event.startMinutes, 900)
        XCTAssertEqual(event.durationMinutes, 60)
        XCTAssertEqual(event.notes, "松林厅")
        guard case let .patch(_, delay) = edit("评审推迟30分钟") else { return XCTFail("Missing relative shift") }
        XCTAssertEqual(delay.startMinutes, 870)
        XCTAssertNil(delay.durationMinutes)
    }
}
