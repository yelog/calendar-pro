import XCTest
@testable import CalendarPro

@MainActor
final class MCPAccessPolicyTests: XCTestCase {
    func testDisabledMCPIsRejected() {
        let policy = MCPAccessPolicy { .default }
        XCTAssertThrowsError(try policy.ensureEnabled()) { error in
            XCTAssertEqual((error as? MCPPolicyError)?.code, .mcpDisabled)
        }
    }

    func testEmptySourceAllowlistMeansAllSources() {
        var preferences = MCPPreferences()
        preferences.isEnabled = true
        let policy = MCPAccessPolicy { preferences }

        XCTAssertTrue(policy.sourceAllowed(kind: .event, id: "work"))
        XCTAssertTrue(policy.sourceAllowed(kind: .reminder, id: "tasks"))
    }

    func testSourceAllowlistIsSeparatedByKind() {
        var preferences = MCPPreferences()
        preferences.isEnabled = true
        preferences.allowedEventCalendarIDs = ["work"]
        preferences.allowedReminderCalendarIDs = ["tasks"]
        let policy = MCPAccessPolicy { preferences }

        XCTAssertTrue(policy.sourceAllowed(kind: .event, id: "work"))
        XCTAssertFalse(policy.sourceAllowed(kind: .event, id: "tasks"))
        XCTAssertTrue(policy.sourceAllowed(kind: .reminder, id: "tasks"))
        XCTAssertFalse(policy.sourceAllowed(kind: .reminder, id: "work"))
    }

    func testDeleteRequiresExplicitPermission() {
        var preferences = MCPPreferences(isEnabled: true, writeMode: .readWrite)
        let policy = MCPAccessPolicy { preferences }

        XCTAssertThrowsError(try policy.ensureDeleteEnabled()) { error in
            XCTAssertEqual((error as? MCPPolicyError)?.code, .deleteDisabled)
        }

        preferences.allowsDelete = true
        XCTAssertNoThrow(try policy.ensureDeleteEnabled())
    }

    func testOlderPreferencesDecodeWithM3Defaults() throws {
        let data = Data("{\"isEnabled\":true,\"writeMode\":\"read_write\",\"allowedEventCalendarIDs\":[],\"allowedReminderCalendarIDs\":[],\"includeSensitiveDetails\":false}".utf8)
        let decoded = try JSONDecoder().decode(MCPPreferences.self, from: data)

        XCTAssertTrue(decoded.isEnabled)
        XCTAssertEqual(decoded.writeMode, .readWrite)
        XCTAssertFalse(decoded.allowsDelete)
        XCTAssertTrue(decoded.auditLoggingEnabled)
    }
}
