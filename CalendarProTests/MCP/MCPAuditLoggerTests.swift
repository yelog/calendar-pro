import Foundation
import XCTest
@testable import CalendarPro

@MainActor
final class MCPAuditLoggerTests: XCTestCase {
    func testRecordPersistsRedactedJSONLineWithRestrictedPermissions() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CalendarProAudit-\(UUID().uuidString)", isDirectory: true)
        let fileURL = directory.appendingPathComponent("audit.jsonl")
        defer { try? FileManager.default.removeItem(at: directory) }
        let timestamp = Date(timeIntervalSinceReferenceDate: 10_000)
        let logger = MCPAuditLogger(fileURL: fileURL, nowProvider: { timestamp })

        logger.record(
            operation: "delete_event",
            outcome: "success",
            kind: .event,
            itemID: "event-1",
            sourceID: "calendar-1"
        )

        let data = try Data(contentsOf: fileURL)
        let line = try XCTUnwrap(String(data: data, encoding: .utf8)?.split(separator: "\n").first)
        let record = try mcpISO8601Decoder().decode(MCPAuditRecord.self, from: Data(line.utf8))
        XCTAssertEqual(record.timestamp, timestamp)
        XCTAssertEqual(record.operation, "delete_event")
        XCTAssertEqual(record.outcome, "success")
        XCTAssertEqual(record.kind, .event)
        XCTAssertEqual(record.itemID, "event-1")
        XCTAssertEqual(record.sourceID, "calendar-1")

        let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let directoryAttributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        XCTAssertEqual((directoryAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        XCTAssertFalse(String(data: data, encoding: .utf8)!.contains("rawArguments"))
    }

    func testLoggerAppendsRecords() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CalendarProAudit-\(UUID().uuidString)", isDirectory: true)
        let fileURL = directory.appendingPathComponent("audit.jsonl")
        defer { try? FileManager.default.removeItem(at: directory) }
        let logger = MCPAuditLogger(fileURL: fileURL)

        logger.record(operation: "get_today_schedule", outcome: "success", kind: nil, itemID: nil, sourceID: nil)
        logger.record(operation: "delete_reminder", outcome: "preview", kind: .reminder, itemID: "reminder-1", sourceID: "list-1")

        let lines = try String(contentsOf: fileURL, encoding: .utf8)
            .split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
    }
}
