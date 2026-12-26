import AppKit
import XCTest
@testable import CalendarPro

final class MCPModelsTests: XCTestCase {
    func testBundledBridgeAcceptsCodexAndStandardInitialization() throws {
        for capabilities in [#"{}"#, #"{"experimental":{"codex/auth-change":{}}}"#,
                             #"{"experimental":{"codex/auth-change":{"version":1},"other":"supported"},"roots":{"listChanged":true}}"#] {
            let bridge = Process()
            bridge.executableURL = Bundle.main.bundleURL.appending(path: MCPClientConfiguration.bridgeLocation)
            let input = Pipe()
            let output = Pipe()
            bridge.standardInput = input
            bridge.standardOutput = output
            try bridge.run()
            defer {
                try? input.fileHandleForWriting.close()
                if bridge.isRunning { bridge.terminate() }
            }
            func send(_ line: String) throws {
                try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
            }
            func response() throws -> [String: Any] {
                let handle = output.fileHandleForReading
                var data = Data()
                while data.last != 10 {
                    var fd = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
                    guard poll(&fd, 1, 5_000) > 0, fd.revents & Int16(POLLIN) != 0 else {
                        throw CocoaError(.fileReadUnknown)
                    }
                    let chunk = handle.availableData
                    guard !chunk.isEmpty else { throw CocoaError(.fileReadUnknown) }
                    data.append(chunk)
                }
                return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            }
            try send(#"{"jsonrpc":"2.0","id":"init-1","method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":\#(capabilities),"clientInfo":{"name":"codex","version":"1"}}}"#)
            let initialized = try response()
            XCTAssertEqual(initialized["id"] as? String, "init-1")
            XCTAssertNil(initialized["error"], "\(initialized)")
            let result = try XCTUnwrap(initialized["result"] as? [String: Any])
            XCTAssertEqual((result["serverInfo"] as? [String: Any])?["name"] as? String, "calendar-pro")
            try send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
            try send(#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#)
            let listed = try response()
            XCTAssertEqual(listed["id"] as? Int, 2)
            let tools = try XCTUnwrap((listed["result"] as? [String: Any])?["tools"] as? [[String: Any]])
            XCTAssertEqual(Set(tools.compactMap { $0["name"] as? String }), Set(MCPToolCatalog.definitions.map(\.name)))
        }
    }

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
