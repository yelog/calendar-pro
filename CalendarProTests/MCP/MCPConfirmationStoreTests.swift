import XCTest
@testable import CalendarPro

@MainActor
final class MCPConfirmationStoreTests: XCTestCase {
    func testTokenIsBoundAndSingleUse() throws {
        let now = Date(timeIntervalSinceReferenceDate: 10_000)
        let store = MCPConfirmationStore(nowProvider: { now })
        let challenge = store.issue(
            operation: "delete_event",
            kind: .event,
            id: "event-1",
            expectedVersion: "v1"
        )

        XCTAssertNoThrow(try store.consume(
            token: challenge.token,
            operation: "delete_event",
            kind: .event,
            id: "event-1",
            expectedVersion: "v1"
        ))
        XCTAssertThrowsError(try store.consume(
            token: challenge.token,
            operation: "delete_event",
            kind: .event,
            id: "event-1",
            expectedVersion: "v1"
        )) { error in
            XCTAssertEqual((error as? MCPStoreError)?.code, .confirmationExpired)
        }
    }

    func testWrongBindingLeavesTokenUnavailableForThatOperation() throws {
        let store = MCPConfirmationStore(nowProvider: { Date(timeIntervalSinceReferenceDate: 10_000) })
        let challenge = store.issue(
            operation: "delete_event",
            kind: .event,
            id: "event-1",
            expectedVersion: "v1"
        )

        XCTAssertThrowsError(try store.consume(
            token: challenge.token,
            operation: "delete_reminder",
            kind: .reminder,
            id: "reminder-1",
            expectedVersion: "v1"
        )) { error in
            XCTAssertEqual((error as? MCPStoreError)?.code, .confirmationRequired)
        }
        XCTAssertNoThrow(try store.consume(
            token: challenge.token,
            operation: "delete_event",
            kind: .event,
            id: "event-1",
            expectedVersion: "v1"
        ))
    }

    func testExpiredTokenCannotBeConsumed() throws {
        var now = Date(timeIntervalSinceReferenceDate: 10_000)
        let store = MCPConfirmationStore(lifetime: 5, nowProvider: { now })
        let challenge = store.issue(
            operation: "delete_event",
            kind: .event,
            id: "event-1",
            expectedVersion: "v1"
        )
        now = now.addingTimeInterval(5)

        XCTAssertThrowsError(try store.consume(
            token: challenge.token,
            operation: "delete_event",
            kind: .event,
            id: "event-1",
            expectedVersion: "v1"
        )) { error in
            XCTAssertEqual((error as? MCPStoreError)?.code, .confirmationExpired)
        }
    }
}
