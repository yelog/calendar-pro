import XCTest
@testable import CalendarPro

@MainActor
final class MCPWriteGuardTests: XCTestCase {
    func testReadOnlyModeRejectsWrite() {
        var preferences = MCPPreferences()
        preferences.isEnabled = true
        preferences.writeMode = .readOnly
        let policy = MCPAccessPolicy { preferences }
        let guarder = MCPWriteGuard(policy: policy)

        XCTAssertThrowsError(try guarder.ensureWriteEnabled()) { error in
            XCTAssertEqual((error as? MCPPolicyError)?.code, .writeDisabled)
        }
    }

    func testSourceAllowlistAndWritableFlagAreBothRequired() throws {
        var preferences = MCPPreferences()
        preferences.isEnabled = true
        preferences.writeMode = .readWrite
        preferences.allowedEventCalendarIDs = ["allowed"]
        let policy = MCPAccessPolicy { preferences }
        let guarder = MCPWriteGuard(policy: policy)
        try guarder.ensureWriteEnabled()

        XCTAssertNoThrow(try guarder.ensureSourceWritable(kind: .event, id: "allowed", writable: true))
        XCTAssertThrowsError(try guarder.ensureSourceWritable(kind: .event, id: "other", writable: true)) { error in
            XCTAssertEqual((error as? MCPPolicyError)?.code, .sourceNotAllowed)
        }
        XCTAssertThrowsError(try guarder.ensureSourceWritable(kind: .event, id: "allowed", writable: false)) { error in
            XCTAssertEqual((error as? MCPPolicyError)?.code, .readOnlySource)
        }
    }

    func testExpectedVersionMismatchIsConflict() {
        var preferences = MCPPreferences()
        preferences.isEnabled = true
        preferences.writeMode = .readWrite
        let guarder = MCPWriteGuard(policy: MCPAccessPolicy { preferences })

        XCTAssertThrowsError(try guarder.ensureExpectedVersion(expected: "v1", current: "v2")) { error in
            XCTAssertEqual((error as? MCPPolicyError)?.code, .conflict)
        }
        XCTAssertNoThrow(try guarder.ensureExpectedVersion(expected: "v1", current: "v1"))
    }
}
