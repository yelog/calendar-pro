import XCTest
@testable import CalendarPro

@MainActor
final class MCPQueryHandlerTests: XCTestCase {
    func testTodayToolReturnsStructuredItems() async throws {
        let item = makeItem(title: "设计评审", kind: .event)
        let store = FakeScheduleStore(todayResult: result(items: [item]))
        var preferences = MCPPreferences()
        preferences.isEnabled = true
        let policy = MCPAccessPolicy { preferences }
        let now = Date(timeIntervalSinceReferenceDate: 10_000)
        let handler = MCPToolHandler(
            store: store,
            policy: policy,
            calendarProvider: { Calendar(identifier: .gregorian) },
            nowProvider: { now }
        )

        let output = await handler.handle(
            toolName: "get_today_schedule",
            arguments: ["limit": .int(10)]
        )

        XCTAssertFalse(output.isError)
        let payload = try XCTUnwrap(output.structuredContent)
        let decoded = try payload.decoded(MCPQueryResultDTO.self)
        XCTAssertEqual(decoded.items.map(\.title), ["设计评审"])
        XCTAssertEqual(store.todayCallCount, 1)
    }

    func testSearchToolUsesDefaultRangeAndRejectsInvalidLimit() async throws {
        let store = FakeScheduleStore(searchResult: result(items: []))
        var preferences = MCPPreferences()
        preferences.isEnabled = true
        let policy = MCPAccessPolicy { preferences }
        let handler = MCPToolHandler(
            store: store,
            policy: policy,
            calendarProvider: { Calendar(identifier: .gregorian) },
            nowProvider: { Date(timeIntervalSinceReferenceDate: 20_000) }
        )

        let valid = await handler.handle(toolName: "search_schedule", arguments: nil)
        XCTAssertFalse(valid.isError)
        XCTAssertEqual(store.searchCallCount, 1)
        XCTAssertNotNil(store.lastSearchFrom)
        XCTAssertNotNil(store.lastSearchTo)

        let invalid = await handler.handle(
            toolName: "search_schedule",
            arguments: ["limit": .int(101)]
        )
        XCTAssertTrue(invalid.isError)
        XCTAssertTrue(invalid.text.hasPrefix("invalid_arguments:"))
    }

    func testDisabledToolReturnsActionableError() async {
        let store = FakeScheduleStore()
        let policy = MCPAccessPolicy { .default }
        let handler = MCPToolHandler(
            store: store,
            policy: policy,
            calendarProvider: { Calendar(identifier: .gregorian) }
        )

        let output = await handler.handle(toolName: "get_today_schedule", arguments: nil)

        XCTAssertTrue(output.isError)
        XCTAssertTrue(output.text.hasPrefix("mcp_disabled:"))
    }

    func testInvalidSourceIDsAreRejectedBeforeQuerying() async {
        let store = FakeScheduleStore()
        var preferences = MCPPreferences()
        preferences.isEnabled = true
        let policy = MCPAccessPolicy { preferences }
        let handler = MCPToolHandler(
            store: store,
            policy: policy,
            calendarProvider: { Calendar(identifier: .gregorian) }
        )

        let output = await handler.handle(
            toolName: "get_today_schedule",
            arguments: ["sourceIds": .array([.int(1)])]
        )

        XCTAssertTrue(output.isError)
        XCTAssertTrue(output.text.hasPrefix("invalid_arguments:"))
        XCTAssertEqual(store.todayCallCount, 0)
    }

    private func makeItem(title: String, kind: MCPScheduleKind) -> MCPScheduleItemDTO {
        let source = MCPSourceDTO(
            id: "source",
            title: "工作",
            accountTitle: nil,
            kind: kind,
            writable: true,
            allowed: true
        )
        return MCPScheduleItemDTO(
            reference: MCPScheduleItemReference(kind: kind, id: "item"),
            title: title,
            startAt: Date(timeIntervalSinceReferenceDate: 10_000),
            endAt: Date(timeIntervalSinceReferenceDate: 10_600),
            dueAt: nil,
            allDay: false,
            includesTime: true,
            timeZoneIdentifier: "UTC",
            source: source,
            notes: nil,
            location: nil,
            url: nil,
            completed: nil,
            canceled: false,
            recurrence: nil,
            modifiedAt: Date(timeIntervalSinceReferenceDate: 10_000),
            version: "10000.000000"
        )
    }

    private func result(items: [MCPScheduleItemDTO]) -> MCPQueryResultDTO {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        return MCPQueryResultDTO(
            items: items,
            searchedFrom: start,
            searchedTo: start.addingTimeInterval(86_400),
            timeZoneIdentifier: "UTC",
            truncated: false,
            nextCursor: nil,
            searchBasis: "test"
        )
    }
}

@MainActor
private final class FakeScheduleStore: MCPScheduleStore {
    let todayResult: MCPQueryResultDTO
    let searchResult: MCPQueryResultDTO
    var todayCallCount = 0
    var searchCallCount = 0
    var lastSearchFrom: Date?
    var lastSearchTo: Date?

    init(
        todayResult: MCPQueryResultDTO? = nil,
        searchResult: MCPQueryResultDTO? = nil
    ) {
        let source = MCPSourceDTO(
            id: "source",
            title: "工作",
            accountTitle: nil,
            kind: .event,
            writable: true,
            allowed: true
        )
        let defaultItem = MCPScheduleItemDTO(
            reference: MCPScheduleItemReference(kind: .event, id: "default"),
            title: "Default",
            startAt: nil,
            endAt: nil,
            dueAt: nil,
            allDay: true,
            includesTime: false,
            timeZoneIdentifier: "UTC",
            source: source,
            notes: nil,
            location: nil,
            url: nil,
            completed: nil,
            canceled: false,
            recurrence: nil,
            modifiedAt: nil,
            version: "0"
        )
        let fallback = MCPQueryResultDTO(
            items: [defaultItem],
            searchedFrom: Date(timeIntervalSinceReferenceDate: 0),
            searchedTo: Date(timeIntervalSinceReferenceDate: 86_400),
            timeZoneIdentifier: "UTC",
            truncated: false,
            nextCursor: nil,
            searchBasis: "test"
        )
        self.todayResult = todayResult ?? fallback
        self.searchResult = searchResult ?? fallback
    }

    func listSources() async throws -> MCPListSourcesResultDTO {
        MCPListSourcesResultDTO(
            eventCalendars: [],
            reminderLists: [],
            eventAccess: "ready",
            reminderAccess: "ready",
            writeMode: "read_only",
            deleteEnabled: false
        )
    }

    func today(
        now: Date,
        includeEvents: Bool,
        includeReminders: Bool,
        includeCompletedReminders: Bool,
        sourceIDs: [String]?,
        limit: Int
    ) async throws -> MCPQueryResultDTO {
        todayCallCount += 1
        return todayResult
    }

    func search(
        query: String?,
        from: Date,
        to: Date,
        kinds: Set<MCPScheduleKind>,
        includeCompletedReminders: Bool,
        sourceIDs: [String]?,
        limit: Int
    ) async throws -> MCPQueryResultDTO {
        searchCallCount += 1
        lastSearchFrom = from
        lastSearchTo = to
        return searchResult
    }

    func item(kind: MCPScheduleKind, id: String) async throws -> MCPScheduleItemDTO {
        guard let item = todayResult.items.first else {
            throw MCPStoreError(code: .itemNotFound, message: "Missing test item")
        }
        return item
    }
}
