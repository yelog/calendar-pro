import XCTest
@testable import CalendarPro

final class MCPToolCatalogTests: XCTestCase {
    func testCatalogExposesReadAndControlledWriteToolsInStableOrder() {
        XCTAssertEqual(
            MCPToolCatalog.definitions.map(\.name),
            [
                "list_schedule_sources",
                "get_today_schedule",
                "search_schedule",
                "get_schedule_item",
                "create_event",
                "update_event",
                "create_reminder",
                "update_reminder",
                "set_reminder_completed",
                "delete_event",
                "delete_reminder"
            ]
        )
        XCTAssertTrue(MCPToolCatalog.definitions.prefix(4).allSatisfy(\.readOnly))
        XCTAssertTrue(MCPToolCatalog.definitions.suffix(7).allSatisfy { !$0.readOnly })
        XCTAssertEqual(MCPToolCatalog.definitions.filter(\.destructive).map(\.name), ["delete_event", "delete_reminder"])
    }

    func testGetScheduleItemRequiresKindAndID() throws {
        let definition = try XCTUnwrap(MCPToolCatalog.definition(named: "get_schedule_item"))
        let schema = try XCTUnwrap(definition.inputSchema.objectValue)
        let required = try XCTUnwrap(schema["required"]?.arrayValue)

        XCTAssertEqual(required, [.string("kind"), .string("id")])
    }

    func testWriteSchemasRequireVersionForUpdates() throws {
        for name in ["update_event", "update_reminder", "set_reminder_completed"] {
            let definition = try XCTUnwrap(MCPToolCatalog.definition(named: name))
            let schema = try XCTUnwrap(definition.inputSchema.objectValue)
            let required = try XCTUnwrap(schema["required"]?.arrayValue)
            XCTAssertTrue(required.contains(.string("expectedVersion")), name)
        }
    }

    func testDeleteSchemasRequireVersionAndMarkDestructive() throws {
        for name in ["delete_event", "delete_reminder"] {
            let definition = try XCTUnwrap(MCPToolCatalog.definition(named: name))
            XCTAssertTrue(definition.destructive)
            let schema = try XCTUnwrap(definition.inputSchema.objectValue)
            let required = try XCTUnwrap(schema["required"]?.arrayValue)
            XCTAssertEqual(required, [.string("id"), .string("expectedVersion")])
        }
    }
}
