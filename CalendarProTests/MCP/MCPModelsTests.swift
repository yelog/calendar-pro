import XCTest
@testable import CalendarPro

final class MCPModelsTests: XCTestCase {
    func testJSONValueRoundTripsNestedObjects() throws {
        let value: MCPJSONValue = .object([
            "title": .string("设计评审"),
            "count": .int(2),
            "enabled": .bool(true),
            "items": .array([.string("event"), .string("reminder")])
        ])

        let data = try value.encodedData()
        let decoded = try MCPJSONValue.from(data: data)

        XCTAssertEqual(decoded, value)
    }

    func testScheduleItemKeepsISO8601DateAndVersion() throws {
        let date = Date(timeIntervalSinceReferenceDate: 1234)
        let source = MCPSourceDTO(
            id: "calendar",
            title: "Work",
            accountTitle: "iCloud",
            kind: .event,
            writable: true,
            allowed: true
        )
        let item = MCPScheduleItemDTO(
            reference: MCPScheduleItemReference(kind: .event, id: "item"),
            title: "Review",
            startAt: date,
            endAt: date.addingTimeInterval(1800),
            dueAt: nil,
            allDay: false,
            includesTime: true,
            timeZoneIdentifier: "Asia/Shanghai",
            source: source,
            notes: nil,
            location: "Room 1",
            url: nil,
            completed: nil,
            canceled: false,
            recurrence: nil,
            modifiedAt: date,
            version: "1234.000000"
        )

        let encoded = try mcpISO8601Encoder().encode(item)
        let decoded = try mcpISO8601Decoder().decode(MCPScheduleItemDTO.self, from: encoded)

        XCTAssertEqual(decoded, item)
        XCTAssertEqual(decoded.version, "1234.000000")
    }
}
