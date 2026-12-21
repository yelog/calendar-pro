import XCTest
@testable import CalendarPro

@MainActor
final class MCPWriteHandlerTests: XCTestCase {
    func testReadOnlyModeRejectsCreateWithoutTouchingStore() async {
        let store = FakeWritableScheduleStore()
        var preferences = MCPPreferences()
        preferences.isEnabled = true
        let policy = MCPAccessPolicy { preferences }
        let handler = makeHandler(store: store, policy: policy)

        let output = await handler.handle(toolName: "create_event", arguments: createEventArguments())

        XCTAssertTrue(output.isError)
        XCTAssertTrue(output.text.hasPrefix("write_disabled:"))
        XCTAssertEqual(store.createEventCallCount, 0)
    }

    func testCreateEventReplaysSameClientRequestID() async throws {
        let store = FakeWritableScheduleStore()
        let handler = makeHandler(store: store, policyPreferences: writablePreferences())
        let arguments = createEventArguments()

        let first = await handler.handle(toolName: "create_event", arguments: arguments)
        let second = await handler.handle(toolName: "create_event", arguments: arguments)

        XCTAssertFalse(first.isError)
        XCTAssertEqual(second, first)
        XCTAssertEqual(store.createEventCallCount, 1)
    }

    func testReusingClientRequestIDWithDifferentArgumentsReturnsConflict() async {
        let store = FakeWritableScheduleStore()
        let handler = makeHandler(store: store, policyPreferences: writablePreferences())
        var firstArguments = createEventArguments()
        firstArguments["title"] = .string("First")
        var secondArguments = firstArguments
        secondArguments["title"] = .string("Second")

        _ = await handler.handle(toolName: "create_event", arguments: firstArguments)
        let output = await handler.handle(toolName: "create_event", arguments: secondArguments)

        XCTAssertTrue(output.isError)
        XCTAssertTrue(output.text.hasPrefix("idempotency_conflict:"))
        XCTAssertEqual(store.createEventCallCount, 1)
    }

    func testUpdateEventReturnsVersionConflict() async {
        let store = FakeWritableScheduleStore()
        store.updateEventError = MCPStoreError(
            code: .conflict,
            message: "version changed"
        )
        let handler = makeHandler(store: store, policyPreferences: writablePreferences())

        let output = await handler.handle(
            toolName: "update_event",
            arguments: [
                "id": .string("event-1"),
                "patch": .object(["title": .string("New title")]),
                "expectedVersion": .string("old-version")
            ]
        )

        XCTAssertTrue(output.isError)
        XCTAssertTrue(output.text.hasPrefix("conflict:"))
        XCTAssertEqual(store.updateEventCallCount, 1)
    }

    func testReminderWriteToolsDispatchAndKeepCompletionSeparate() async throws {
        let store = FakeWritableScheduleStore()
        let handler = makeHandler(store: store, policyPreferences: writablePreferences())

        let create = await handler.handle(
            toolName: "create_reminder",
            arguments: [
                "title": .string("Call back"),
                "reminderListId": .string("reminders"),
                "dueAt": .string("2026-12-21T09:00:00Z"),
                "includesTime": .bool(true),
                "clientRequestId": .string("reminder-create-1")
            ]
        )
        let update = await handler.handle(
            toolName: "update_reminder",
            arguments: [
                "id": .string("reminder-1"),
                "patch": .object(["notes": .string("updated")]),
                "expectedVersion": .string("0")
            ]
        )
        let complete = await handler.handle(
            toolName: "set_reminder_completed",
            arguments: [
                "id": .string("reminder-1"),
                "completed": .bool(true),
                "expectedVersion": .string("0")
            ]
        )

        XCTAssertFalse(create.isError, create.text)
        XCTAssertFalse(update.isError, update.text)
        XCTAssertFalse(complete.isError, complete.text)
        XCTAssertEqual(store.createReminderCallCount, 1)
        XCTAssertEqual(store.updateReminderCallCount, 1)
        XCTAssertEqual(store.setReminderCompletedCallCount, 1)
        XCTAssertTrue(store.lastCompleted)
    }

    func testDeleteEventPreviewsThenDeletesOnceAfterConfirmation() async throws {
        let store = FakeWritableScheduleStore()
        let handler = makeHandler(store: store, policyPreferences: writablePreferences())
        let arguments: [String: MCPJSONValue] = [
            "id": .string("event-1"),
            "expectedVersion": .string("0")
        ]

        let previewOutput = await handler.handle(toolName: "delete_event", arguments: arguments)
        let preview = try XCTUnwrap(previewOutput.structuredContent?.decoded(MCPDeletePreviewDTO.self))

        XCTAssertFalse(previewOutput.isError, previewOutput.text)
        XCTAssertEqual(preview.operation, "delete_event")
        XCTAssertEqual(preview.reference.id, "event-1")
        XCTAssertEqual(store.deletePreviewCallCount, 1)
        XCTAssertEqual(store.deleteCallCount, 0)

        var confirmedArguments = arguments
        confirmedArguments["confirmationToken"] = .string(preview.confirmationToken)
        let deletedOutput = await handler.handle(toolName: "delete_event", arguments: confirmedArguments)
        XCTAssertFalse(deletedOutput.isError, deletedOutput.text)
        XCTAssertEqual(store.deleteCallCount, 1)

        let replayOutput = await handler.handle(toolName: "delete_event", arguments: confirmedArguments)
        XCTAssertTrue(replayOutput.isError)
        XCTAssertTrue(replayOutput.text.hasPrefix("confirmation_expired:"))
        XCTAssertEqual(store.deleteCallCount, 1)
    }

    func testDeleteReminderUsesConfirmationAndDeletePermission() async throws {
        let store = FakeWritableScheduleStore()
        var preferences = writablePreferences()
        preferences.allowsDelete = false
        let handler = makeHandler(store: store, policyPreferences: preferences)

        let disabled = await handler.handle(
            toolName: "delete_reminder",
            arguments: ["id": .string("reminder-1"), "expectedVersion": .string("0")]
        )
        XCTAssertTrue(disabled.isError)
        XCTAssertTrue(disabled.text.hasPrefix("delete_disabled:"))
        XCTAssertEqual(store.deletePreviewCallCount, 0)

        preferences.allowsDelete = true
        let enabledHandler = makeHandler(store: store, policyPreferences: preferences)
        let previewOutput = await enabledHandler.handle(
            toolName: "delete_reminder",
            arguments: ["id": .string("reminder-1"), "expectedVersion": .string("0")]
        )
        let preview = try XCTUnwrap(previewOutput.structuredContent?.decoded(MCPDeletePreviewDTO.self))
        let confirmedArguments: [String: MCPJSONValue] = [
            "id": .string("reminder-1"),
            "expectedVersion": .string("0"),
            "confirmationToken": .string(preview.confirmationToken)
        ]
        var wrongItemArguments = confirmedArguments
        wrongItemArguments["id"] = .string("other-reminder")
        let wrongItem = await enabledHandler.handle(toolName: "delete_reminder", arguments: wrongItemArguments)
        XCTAssertTrue(wrongItem.isError)
        XCTAssertTrue(wrongItem.text.hasPrefix("confirmation_required:"))
        XCTAssertEqual(store.deleteCallCount, 0)

        let deletedOutput = await enabledHandler.handle(toolName: "delete_reminder", arguments: confirmedArguments)

        XCTAssertFalse(deletedOutput.isError, deletedOutput.text)
        XCTAssertEqual(store.deleteCallCount, 1)
    }

    func testExpiredDeleteConfirmationDoesNotDelete() async throws {
        let store = FakeWritableScheduleStore()
        var now = Date(timeIntervalSinceReferenceDate: 10_000)
        let confirmationStore = MCPConfirmationStore(nowProvider: { now })
        let handler = makeHandler(
            store: store,
            policyPreferences: writablePreferences(),
            nowProvider: { now },
            confirmationStore: confirmationStore
        )

        let previewOutput = await handler.handle(
            toolName: "delete_event",
            arguments: ["id": .string("event-1"), "expectedVersion": .string("0")]
        )
        let preview = try XCTUnwrap(previewOutput.structuredContent?.decoded(MCPDeletePreviewDTO.self))
        now = now.addingTimeInterval(301)

        let output = await handler.handle(
            toolName: "delete_event",
            arguments: [
                "id": .string("event-1"),
                "expectedVersion": .string("0"),
                "confirmationToken": .string(preview.confirmationToken)
            ]
        )
        XCTAssertTrue(output.isError)
        XCTAssertTrue(output.text.hasPrefix("confirmation_expired:"))
        XCTAssertEqual(store.deleteCallCount, 0)
    }

    func testDeleteRechecksVersionWhenExecutingConfirmation() async throws {
        let store = FakeWritableScheduleStore()
        store.deleteError = MCPStoreError(code: .conflict, message: "version changed")
        let handler = makeHandler(store: store, policyPreferences: writablePreferences())
        let previewOutput = await handler.handle(
            toolName: "delete_event",
            arguments: ["id": .string("event-1"), "expectedVersion": .string("0")]
        )
        let preview = try XCTUnwrap(previewOutput.structuredContent?.decoded(MCPDeletePreviewDTO.self))

        let output = await handler.handle(
            toolName: "delete_event",
            arguments: [
                "id": .string("event-1"),
                "expectedVersion": .string("0"),
                "confirmationToken": .string(preview.confirmationToken)
            ]
        )

        XCTAssertTrue(output.isError)
        XCTAssertTrue(output.text.hasPrefix("conflict:"))
        XCTAssertEqual(store.deleteCallCount, 1)
    }

    private func writablePreferences() -> MCPPreferences {
        var preferences = MCPPreferences()
        preferences.isEnabled = true
        preferences.writeMode = .readWrite
        preferences.allowsDelete = true
        return preferences
    }

    private func makeHandler(
        store: FakeWritableScheduleStore,
        policyPreferences: MCPPreferences? = nil,
        policy: MCPAccessPolicy? = nil,
        nowProvider: @escaping () -> Date = { Date(timeIntervalSinceReferenceDate: 10_000) },
        confirmationStore: MCPConfirmationStore? = nil,
        auditLogger: MCPAuditLogger? = nil
    ) -> MCPToolHandler {
        let preferences = policyPreferences ?? writablePreferences()
        let resolvedPolicy = policy ?? MCPAccessPolicy { preferences }
        return MCPToolHandler(
            store: store,
            policy: resolvedPolicy,
            calendarProvider: { Calendar(identifier: .gregorian) },
            nowProvider: nowProvider,
            confirmationStore: confirmationStore,
            auditLogger: auditLogger
        )
    }

    private func makeHandler(store: FakeWritableScheduleStore, policy: MCPAccessPolicy) -> MCPToolHandler {
        MCPToolHandler(
            store: store,
            policy: policy,
            calendarProvider: { Calendar(identifier: .gregorian) },
            nowProvider: { Date(timeIntervalSinceReferenceDate: 10_000) }
        )
    }

    private func createEventArguments() -> [String: MCPJSONValue] {
        [
            "title": .string("Planning"),
            "calendarId": .string("calendar"),
            "startAt": .string("2026-12-21T09:00:00Z"),
            "endAt": .string("2026-12-21T10:00:00Z"),
            "clientRequestId": .string("event-create-1")
        ]
    }
}

@MainActor
private final class FakeWritableScheduleStore: MCPWritableScheduleStore {
    var createEventCallCount = 0
    var updateEventCallCount = 0
    var createReminderCallCount = 0
    var updateReminderCallCount = 0
    var setReminderCompletedCallCount = 0
    var deletePreviewCallCount = 0
    var deleteCallCount = 0
    var lastCompleted = false
    var updateEventError: MCPStoreError?
    var deleteError: MCPStoreError?

    private let eventItem: MCPScheduleItemDTO
    private let reminderItem: MCPScheduleItemDTO

    init() {
        let eventSource = MCPSourceDTO(
            id: "calendar", title: "Work", accountTitle: nil,
            kind: .event, writable: true, allowed: true
        )
        eventItem = MCPScheduleItemDTO(
            reference: MCPScheduleItemReference(kind: .event, id: "event-1"),
            title: "Planning", startAt: Date(timeIntervalSinceReferenceDate: 10_000),
            endAt: Date(timeIntervalSinceReferenceDate: 13_600), dueAt: nil,
            allDay: false, includesTime: true, timeZoneIdentifier: "UTC",
            source: eventSource, notes: nil, location: nil, url: nil,
            completed: nil, canceled: false, recurrence: nil,
            modifiedAt: Date(timeIntervalSinceReferenceDate: 10_000), version: "0"
        )
        let reminderSource = MCPSourceDTO(
            id: "reminders", title: "Tasks", accountTitle: nil,
            kind: .reminder, writable: true, allowed: true
        )
        reminderItem = MCPScheduleItemDTO(
            reference: MCPScheduleItemReference(kind: .reminder, id: "reminder-1"),
            title: "Call back", startAt: Date(timeIntervalSinceReferenceDate: 10_000),
            endAt: nil, dueAt: Date(timeIntervalSinceReferenceDate: 10_000),
            allDay: false, includesTime: true, timeZoneIdentifier: "UTC",
            source: reminderSource, notes: nil, location: nil, url: nil,
            completed: false, canceled: nil, recurrence: nil,
            modifiedAt: Date(timeIntervalSinceReferenceDate: 10_000), version: "0"
        )
    }

    func listSources() async throws -> MCPListSourcesResultDTO {
        MCPListSourcesResultDTO(
            eventCalendars: [], reminderLists: [], eventAccess: "ready",
            reminderAccess: "ready", writeMode: "read_write", deleteEnabled: true
        )
    }

    func today(
        now: Date, includeEvents: Bool, includeReminders: Bool,
        includeCompletedReminders: Bool, sourceIDs: [String]?, limit: Int
    ) async throws -> MCPQueryResultDTO {
        MCPQueryResultDTO(
            items: [eventItem], searchedFrom: now,
            searchedTo: now.addingTimeInterval(3_600), timeZoneIdentifier: "UTC",
            truncated: false, nextCursor: nil, searchBasis: "test"
        )
    }

    func search(
        query: String?, from: Date, to: Date, kinds: Set<MCPScheduleKind>,
        includeCompletedReminders: Bool, sourceIDs: [String]?, limit: Int
    ) async throws -> MCPQueryResultDTO {
        MCPQueryResultDTO(
            items: [eventItem], searchedFrom: from, searchedTo: to,
            timeZoneIdentifier: "UTC", truncated: false, nextCursor: nil,
            searchBasis: "test"
        )
    }

    func item(kind: MCPScheduleKind, id: String) async throws -> MCPScheduleItemDTO {
        kind == .event ? eventItem : reminderItem
    }

    func createEvent(_ input: MCPCreateEventInput) async throws -> MCPScheduleItemDTO {
        createEventCallCount += 1
        return eventItem
    }

    func updateEvent(_ input: MCPUpdateEventInput) async throws -> MCPScheduleItemDTO {
        updateEventCallCount += 1
        if let updateEventError { throw updateEventError }
        return eventItem
    }

    func createReminder(_ input: MCPCreateReminderInput) async throws -> MCPScheduleItemDTO {
        createReminderCallCount += 1
        return reminderItem
    }

    func updateReminder(_ input: MCPUpdateReminderInput) async throws -> MCPScheduleItemDTO {
        updateReminderCallCount += 1
        return reminderItem
    }

    func setReminderCompleted(
        id: String, completed: Bool, expectedVersion: String
    ) async throws -> MCPScheduleItemDTO {
        setReminderCompletedCallCount += 1
        lastCompleted = completed
        return reminderItem
    }

    func deletePreview(
        kind: MCPScheduleKind,
        id: String,
        expectedVersion: String
    ) async throws -> MCPScheduleItemDTO {
        deletePreviewCallCount += 1
        return kind == .event ? eventItem : reminderItem
    }

    func delete(
        kind: MCPScheduleKind,
        id: String,
        expectedVersion: String
    ) async throws -> MCPDeleteResultDTO {
        deleteCallCount += 1
        if let deleteError { throw deleteError }
        let item = kind == .event ? eventItem : reminderItem
        return MCPDeleteResultDTO(
            reference: item.reference,
            title: item.title,
            source: item.source,
            deletedAt: Date(timeIntervalSinceReferenceDate: 10_000),
            recurrenceScope: nil
        )
    }
}
