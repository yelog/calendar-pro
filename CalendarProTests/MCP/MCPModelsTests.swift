import AppKit
import XCTest
@testable import CalendarPro

final class MCPModelsTests: XCTestCase {
    func testClientConfigurationsPointToTheInstalledBridge() throws {
        let path = Bundle.main.bundleURL.appending(path: "Contents/Helpers/CalendarProMCPBridge").path
        XCTAssertEqual(MCPClientConfiguration.stdio.bundledSnippet(), path)
        let codex = try XCTUnwrap(MCPClientConfiguration.codex.bundledSnippet())
        XCTAssertEqual(codex, "[mcp_servers.calendar-pro]\ncommand = \"\(path)\"")
    }

    func testClientConfigurationEscapesSpecialCharactersInTheAppPath() throws {
        let path = "/Applications/测试 \"My App\"\\Calendar.app/Contents/Helpers/CalendarProMCPBridge"
        let codex = try MCPClientConfiguration.codex.snippet(bridgePath: path)
        XCTAssertEqual(codex, #"""
        [mcp_servers.calendar-pro]
        command = "/Applications/测试 \"My App\"\\Calendar.app/Contents/Helpers/CalendarProMCPBridge"
        """#)
        for client in [MCPClientConfiguration.claudeDesktop, .cursor] {
            let snippet = try client.snippet(bridgePath: path)
            let config = try JSONDecoder().decode([String: [String: [String: String]]].self, from: Data(snippet.utf8))
            XCTAssertEqual(config, ["mcpServers": ["calendar-pro": ["command": path]]])
        }
        XCTAssertEqual(try MCPClientConfiguration.stdio.snippet(bridgePath: path), path)
    }

    func testMissingBridgeDoesNotOfferConfiguration() {
        let missingBundle = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        for client in MCPClientConfiguration.allCases {
            XCTAssertNil(client.bundledSnippet(bundleURL: missingBundle))
        }
    }

    @MainActor
    func testCopyReplacesPreviousConfigurationWithSelectedSnippet() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        for client in MCPClientConfiguration.allCases {
            let snippet = try XCTUnwrap(client.bundledSnippet())
            XCTAssertTrue(MCPClientConfiguration.copy(snippet, to: pasteboard))
            XCTAssertEqual(pasteboard.string(forType: .string), snippet)
        }
    }

    @MainActor
    func testRunningServiceDoesNotAdvertiseInternalPort() {
        let status = MCPController.Status.listening(port: 54380)
        XCTAssertEqual(status.displayText, L("MCP Service Running"))
        XCTAssertFalse(status.displayText.contains("54380"))
        XCTAssertEqual(MCPSettingsView.guideURL?.absoluteString, "https://github.com/yelog/calendar-pro/blob/main/docs/mcp.md")
    }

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
