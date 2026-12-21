import XCTest
@testable import CalendarPro

@MainActor
final class MCPIdempotencyTests: XCTestCase {
    func testSameKeyAndFingerprintReplaysStoredResult() throws {
        var now = Date(timeIntervalSinceReferenceDate: 100)
        let store = MCPIdempotencyStore(nowProvider: { now })
        let output = try MCPToolOutput.success(text: "created", value: ["id": "item-1"])
        store.remember(operation: "create_event", clientRequestID: "request-1", fingerprint: "same", output: output)

        if case let .replay(replayed) = store.lookup(
            operation: "create_event", clientRequestID: "request-1", fingerprint: "same"
        ) {
            XCTAssertEqual(replayed, output)
        } else {
            XCTFail("Expected an idempotent replay")
        }

        now = now.addingTimeInterval(60)
        if case .replay = store.lookup(
            operation: "create_event", clientRequestID: "request-1", fingerprint: "same"
        ) {
            // Still inside the retention window.
        } else {
            XCTFail("Expected the result to remain available")
        }
    }

    func testSameKeyWithDifferentFingerprintIsConflict() {
        let store = MCPIdempotencyStore()
        let output = MCPToolOutput.failure(code: .internalError, message: "test")
        store.remember(operation: "create_event", clientRequestID: "request-1", fingerprint: "first", output: output)

        if case .conflict = store.lookup(
            operation: "create_event", clientRequestID: "request-1", fingerprint: "second"
        ) {
            // Expected.
        } else {
            XCTFail("Expected an idempotency conflict")
        }
    }

    func testEntriesExpireAfterRetentionWindow() {
        var now = Date(timeIntervalSinceReferenceDate: 100)
        let store = MCPIdempotencyStore(lifetime: 10, nowProvider: { now })
        let output = MCPToolOutput.failure(code: .internalError, message: "test")
        store.remember(operation: "create_event", clientRequestID: "request-1", fingerprint: "first", output: output)
        now = now.addingTimeInterval(11)

        if case .missing = store.lookup(
            operation: "create_event", clientRequestID: "request-1", fingerprint: "first"
        ) {
            // Expected.
        } else {
            XCTFail("Expected the idempotency entry to expire")
        }
    }
}
