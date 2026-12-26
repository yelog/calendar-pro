import Foundation
import XCTest
@testable import CalendarPro

@MainActor
final class MCPClientConfigStoreTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private var bridge: URL { root.appending(path: "测试 \"A\".app/Contents/Helpers/CalendarProMCPBridge") }
    private var oldBridge: URL { root.appending(path: "Prior.app/Contents/Helpers/CalendarProMCPBridge") }

    override func setUp() async throws {
        try makeExecutable(bridge)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: root)
    }

    private func makeExecutable(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    private func fixture(_ text: String, as client: MCPClientConfiguration) throws -> URL {
        let url = try XCTUnwrap(client.configurationURL(home: root, codexHome: nil))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    func testDefaultLocationsAndCodexHomeOverride() throws {
        XCTAssertEqual(MCPClientConfiguration.codex.configurationURL(home: root, codexHome: nil), root.appending(path: ".codex/config.toml"))
        XCTAssertEqual(MCPClientConfiguration.codex.configurationURL(home: root, codexHome: root), root.appending(path: "config.toml"))
        XCTAssertEqual(MCPClientConfiguration.cursor.configurationURL(home: root, codexHome: root), root.appending(path: ".cursor/mcp.json"))
        XCTAssertEqual(MCPClientConfiguration.claudeDesktop.configurationURL(home: root, codexHome: nil), root.appending(path: "Library/Application Support/Claude/claude_desktop_config.json"))
        XCTAssertNil(MCPClientConfiguration.stdio.configurationURL(home: root, codexHome: nil))
    }

    func testLifecycleForAllClientsIsIdempotentAndNeverCreatesOnInspect() async throws {
        let store = MCPClientConfigStore(bridge: bridge)
        for client in MCPClientConfiguration.managed {
            let url = try XCTUnwrap(client.configurationURL(home: root, codexHome: nil))
            let initial = await store.inspect(client, at: url)
            XCTAssertEqual(initial.status, .notConfigured)
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
            let addition = try await store.apply(.enable, to: initial)
            let configured = await store.inspect(client, at: url)
            XCTAssertEqual(configured.status, .configured)
            XCTAssertEqual(configured.entry?.command, bridge.path)
            let repeated = try await store.apply(.enable, to: configured)
            XCTAssertNil(repeated)
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
            let removal = try await store.apply(.remove, to: configured)
            let removed = await store.inspect(client, at: url)
            XCTAssertEqual(removed.status, .notConfigured)
            let redundant = try await store.apply(.remove, to: removed)
            XCTAssertNil(redundant)
            try await store.undo(XCTUnwrap(removal))
            let restored = await store.inspect(client, at: url)
            XCTAssertEqual(restored.status, .configured)
            try await store.undo(XCTUnwrap(addition))
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
    }

    func testCodexPreservesCommentsQuotedKeysAndOtherTablesIncludingFakeHeaders() async throws {
        let store = MCPClientConfigStore(bridge: bridge)
        let prefix = """
        note = '''example
        [mcp_servers.calendar-pro]
        command = 'not a server'
        '''
        [mcp_servers.example]
        args = [
            'arg',
        ]
        """ + "\n"
        let suffix = "# retained\n[profiles.work]\nmodel = 'example'\n"
        let url = try fixture(prefix + "[mcp_servers.'calendar-pro'] # managed\ncommand = '\(oldBridge.path)' # keep\nenabled = false # toggle\n" + suffix, as: .codex)
        let old = await store.inspect(.codex, at: url)
        XCTAssertEqual(old.status, .invalidPath)
        _ = try await store.apply(.repair, to: old)
        let disabled = await store.inspect(.codex, at: url)
        XCTAssertEqual(disabled.status, .disabledByClient)
        _ = try await store.apply(.enable, to: disabled)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix(prefix))
        XCTAssertTrue(text.contains("# keep\nenabled = true # toggle"))
        let updated = await store.inspect(.codex, at: url)
        _ = try await store.apply(.remove, to: updated)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), prefix + suffix)
    }

    func testCodexAddsWithoutReformattingAndRequiresConfirmationForNestedCustomFields() async throws {
        let store = MCPClientConfigStore(bridge: bridge)
        let original = "# user configuration\r\n[mcp_servers.other]\r\ncommand = 'tool'\r\n"
        let url = try fixture(original, as: .codex)
        let before = await store.inspect(.codex, at: url)
        _ = try await store.apply(.enable, to: before)
        let added = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(added.hasPrefix(original))
        XCTAssertTrue(added.contains("[mcp_servers.calendar-pro]\r\n"))
        let extra = "[mcp_servers.calendar-pro.env]\r\nEXAMPLE = 'value'\r\n"
        try Data((added + extra).utf8).write(to: url)
        let custom = await store.inspect(.codex, at: url)
        XCTAssertTrue(custom.entry?.custom == true)
        await expectError(.confirmationRequired) { _ = try await store.apply(.remove, to: custom) }
        _ = try await store.apply(.remove, to: custom, confirmed: true)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), original)
    }

    func testJSONPreservesOtherMembersNumbersAndPermissionsAndRestoresExactBytes() async throws {
        let store = MCPClientConfigStore(bridge: bridge)
        for original in ["{}", "  \n", "{\"other\": [true, null, 1234567890123456789012345]}", "{\n  \"mcpServers\": {\"another\": {\"command\":\"other\"}},\n  \"prefs\":false\n}\n"] {
            let url = try fixture(original, as: .cursor)
            try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: url.path)
            let before = await store.inspect(.cursor, at: url)
            let change = try await store.apply(.enable, to: before)
            let saved = try String(contentsOf: url, encoding: .utf8)
            if original.contains("12345") { XCTAssertTrue(saved.contains("1234567890123456789012345")) }
            if original.contains("another") { XCTAssertTrue(saved.contains("\"another\": {\"command\":\"other\"}")) }
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o640)
            try await store.undo(XCTUnwrap(change))
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), original)
        }
    }

    func testJSONRepairsOnlyCommandPreservesDisabledAndCustomArguments() async throws {
        try makeExecutable(oldBridge)
        let store = MCPClientConfigStore(bridge: bridge)
        let config = #"{"mcpServers":{"calendar-pro":{"command":"\#(oldBridge.path)","args":["a,b"],"disabled":true},"another":{"command":"x"}}}"#
        let url = try fixture(config, as: .claudeDesktop)
        let before = await store.inspect(.claudeDesktop, at: url)
        XCTAssertEqual(before.status, .differentInstallation)
        _ = try await store.apply(.repair, to: before)
        let repaired = await store.inspect(.claudeDesktop, at: url)
        XCTAssertEqual(repaired.status, .disabledByClient)
        _ = try await store.apply(.enable, to: repaired)
        let updated = await store.inspect(.claudeDesktop, at: url)
        XCTAssertEqual(updated.status, .configured)
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).contains(#""args":["a,b"],"disabled":false"#))
        await expectError(.confirmationRequired) { _ = try await store.apply(.remove, to: updated) }
        _ = try await store.apply(.remove, to: updated, confirmed: true)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), #"{"mcpServers":{"another":{"command":"x"}}}"#)
    }

    func testRefusesMalformedDuplicateAndForeignEntries() async throws {
        let store = MCPClientConfigStore(bridge: bridge)
        for (client, text, status) in [
            (MCPClientConfiguration.codex, "not valid TOML", MCPClientStatus.invalidConfiguration),
            (.codex, "[mcp_servers.calendar-pro]\ncommand='other'", .conflict),
            (.codex, "[mcp_servers.calendar-pro]\nurl='https://example.invalid'", .conflict),
            (.cursor, "{", .invalidConfiguration),
            (.cursor, "{\"mcpServers\":[]}", .invalidConfiguration),
            (.cursor, #"{"mcpServers":{},"mcp\u0053ervers":{}}"#, .invalidConfiguration),
            (.cursor, #"{"mcpServers":{"calendar-pro":{"command":"another"}}}"#, .conflict),
            (.cursor, #"{"mcpServers":{"calendar-pro":{"url":"test"}}}"#, .conflict)
        ] {
            let url = try fixture(text, as: client)
            let current = await store.inspect(client, at: url)
            XCTAssertEqual(current.status, status)
            for action in [MCPClientAction.enable, .remove, .repair] {
                do {
                    _ = try await store.apply(action, to: current, confirmed: true)
                    XCTFail("Unexpected write for \(status)")
                } catch {}
            }
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), text)
        }
    }

    private func legacyCodexFixture(extra: String = "", script: String? = nil) throws -> (url: URL, script: URL, text: String) {
        let proxy = root.appending(path: ".codex/bin/calendar-pro-mcp.py")
        try FileManager.default.createDirectory(at: proxy.deletingLastPathComponent(), withIntermediateDirectories: true)
        let source = script ?? """
        import subprocess
        BRIDGE = "/Applications/CalendarPro.app/Contents/Helpers/CalendarProMCPBridge"
        raise RuntimeError("The settings page must never execute this script")
        if isinstance(experimental.get("codex/auth-change"), dict):
            del experimental["codex/auth-change"]
        with subprocess.Popen([BRIDGE], stdin=subprocess.PIPE) as bridge:
            pass
        """
        try Data(source.utf8).write(to: proxy)
        let text = """
        # user configuration
        [mcp_servers.'calendar-pro']
        command = '/usr/bin/python3' # keep this
        args = [
          '-I', '-B',
          '\(proxy.path)',
        ]
        \(extra)
        [mcp_servers.another]
        command = 'unchanged'
        args = ['other']
        """
        return (try fixture(text, as: .codex), proxy, text)
    }

    func testLegacyCodexProxyRequiresConfirmationAndCanUndoMigration() async throws {
        let store = MCPClientConfigStore(bridge: bridge)
        let fixture = try legacyCodexFixture()
        let script = try Data(contentsOf: fixture.script)
        let snapshot = await store.inspect(.codex, at: fixture.url)
        XCTAssertEqual(snapshot.status, .configuredCustom)
        await expectError(.confirmationRequired) { _ = try await store.apply(.migrate, to: snapshot) }
        await expectError(.confirmationRequired) { _ = try await store.apply(.remove, to: snapshot) }
        await expectError(.conflict) { _ = try await store.apply(.repair, to: snapshot) }
        XCTAssertEqual(try String(contentsOf: fixture.url, encoding: .utf8), fixture.text)
        let change = try await store.apply(.migrate, to: snapshot, confirmed: true)
        let result = await store.inspect(.codex, at: fixture.url)
        XCTAssertEqual(result.status, .configured)
        XCTAssertEqual(result.entry?.command, bridge.path)
        XCTAssertEqual(result.entry?.custom, false)
        let updated = try String(contentsOf: fixture.url, encoding: .utf8)
        XCTAssertFalse(updated.contains("python3"))
        XCTAssertFalse(updated.contains("calendar-pro-mcp.py"))
        XCTAssertTrue(updated.contains("# keep this"))
        XCTAssertTrue(updated.hasSuffix("[mcp_servers.another]\ncommand = 'unchanged'\nargs = ['other']"))
        XCTAssertEqual(try Data(contentsOf: fixture.script), script)
        try await store.undo(XCTUnwrap(change))
        XCTAssertEqual(try String(contentsOf: fixture.url, encoding: .utf8), fixture.text)
    }

    func testLegacyCodexProxySwitchKeepsLauncherUntilConfirmedRemoval() async throws {
        let store = MCPClientConfigStore(bridge: bridge)
        let fixture = try legacyCodexFixture(extra: "enabled = false")
        let script = try Data(contentsOf: fixture.script)
        let disabled = await store.inspect(.codex, at: fixture.url)
        _ = try await store.apply(.enable, to: disabled)
        let enabled = await store.inspect(.codex, at: fixture.url)
        XCTAssertEqual(enabled.status, .configuredCustom)
        let original = fixture.text.replacingOccurrences(of: "enabled = false", with: "enabled = true")
        XCTAssertEqual(try String(contentsOf: fixture.url, encoding: .utf8), original)
        await expectError(.confirmationRequired) { _ = try await store.apply(.remove, to: enabled) }
        let removal = try await store.apply(.remove, to: enabled, confirmed: true)
        let removed = await store.inspect(.codex, at: fixture.url)
        XCTAssertEqual(removed.status, .notConfigured)
        XCTAssertEqual(try Data(contentsOf: fixture.script), script)
        try await store.undo(XCTUnwrap(removal))
        XCTAssertEqual(try String(contentsOf: fixture.url, encoding: .utf8), original)
    }

    func testMigrationPreservesDisabledStateNestedSettingsAndRejectsStaleFiles() async throws {
        let store = MCPClientConfigStore(bridge: bridge)
        let extra = "enabled = false\nstartup_timeout_sec = 25\n[mcp_servers.calendar-pro.env]\nargs = 'not the launcher'"
        let fixture = try legacyCodexFixture(extra: extra)
        let snapshot = await store.inspect(.codex, at: fixture.url)
        XCTAssertEqual(snapshot.status, .disabledByClient)
        XCTAssertEqual(snapshot.entry?.usesCodexProxy, true)
        try Data((fixture.text + "\n# external change").utf8).write(to: fixture.url)
        await expectError(.changed) { _ = try await store.apply(.migrate, to: snapshot, confirmed: true) }
        let latest = await store.inspect(.codex, at: fixture.url)
        _ = try await store.apply(.migrate, to: latest, confirmed: true)
        let migrated = await store.inspect(.codex, at: fixture.url)
        XCTAssertEqual(migrated.status, .disabledByClient)
        XCTAssertEqual(migrated.entry?.launcher, .direct)
        XCTAssertEqual(migrated.entry?.custom, true)
        XCTAssertTrue(try String(contentsOf: fixture.url, encoding: .utf8).contains(extra))
        _ = try await store.apply(.enable, to: migrated)
        let enabled = await store.inspect(.codex, at: fixture.url)
        XCTAssertEqual(enabled.status, .configured)
    }

    func testUnrecognizedLauncherCannotBeSilentlyManagedOrConfusedWithKnownProxy() async throws {
        let store = MCPClientConfigStore(bridge: bridge)
        let fixture = try legacyCodexFixture(script: "print('unrelated script')")
        let unknown = await store.inspect(.codex, at: fixture.url)
        XCTAssertEqual(unknown.status, .customLaunch)
        for action in [MCPClientAction.enable, .remove, .repair] {
            await expectError(.conflict) { _ = try await store.apply(action, to: unknown, confirmed: true) }
        }
        await expectError(.confirmationRequired) { _ = try await store.apply(.migrate, to: unknown) }
        _ = try await store.apply(.migrate, to: unknown, confirmed: true)
        let migrated = await store.inspect(.codex, at: fixture.url)
        XCTAssertEqual(migrated.status, .configured)
        XCTAssertEqual(try String(contentsOf: fixture.script, encoding: .utf8), "print('unrelated script')")
        await expectError(.conflict) { _ = try await store.apply(.migrate, to: migrated, confirmed: true) }
    }

    func testMatchingProxyAtAnotherPathOrBehindSymlinkIsNotRecognized() async throws {
        let store = MCPClientConfigStore(bridge: bridge)
        let fixture = try legacyCodexFixture()
        let other = root.appending(path: "different.py")
        try FileManager.default.moveItem(at: fixture.script, to: other)
        try FileManager.default.createSymbolicLink(at: fixture.script, withDestinationURL: other)
        let linked = await store.inspect(.codex, at: fixture.url)
        XCTAssertEqual(linked.status, .customLaunch)
        let changed = fixture.text.replacingOccurrences(of: fixture.script.path, with: other.path)
        try Data(changed.utf8).write(to: fixture.url)
        let elsewhere = await store.inspect(.codex, at: fixture.url)
        XCTAssertEqual(elsewhere.status, .customLaunch)
        await expectError(.confirmationRequired) { _ = try await store.apply(.migrate, to: elsewhere) }
        XCTAssertEqual(try String(contentsOf: fixture.url, encoding: .utf8), changed)
    }

    func testProxyCannotBeMigratedAfterReplacementOrWhenBridgeIsMissing() async throws {
        let store = MCPClientConfigStore(bridge: bridge)
        let fixture = try legacyCodexFixture()
        let snapshot = await store.inspect(.codex, at: fixture.url)
        let unavailable = MCPClientConfigStore(bridge: oldBridge)
        await expectError(.bridgeMissing) { _ = try await unavailable.apply(.migrate, to: snapshot, confirmed: true) }
        // Even an edit retaining the legacy markers invalidates a pending confirmation.
        let editedScript = try String(contentsOf: fixture.script, encoding: .utf8) + "\n# changed externally"
        try Data(editedScript.utf8).write(to: fixture.script, options: .atomic)
        await expectError(.changed) { _ = try await store.apply(.migrate, to: snapshot, confirmed: true) }
        let refreshed = await store.inspect(.codex, at: fixture.url)
        XCTAssertEqual(refreshed.status, .configuredCustom)
        try Data("print('new file')".utf8).write(to: fixture.script, options: .atomic)
        await expectError(.changed) { _ = try await store.apply(.migrate, to: refreshed, confirmed: true) }
        XCTAssertEqual(try String(contentsOf: fixture.url, encoding: .utf8), fixture.text)
    }

    func testCodexInlineTableRemainsUntouchedWhenAnEditCannotBeProvenSafe() async throws {
        let store = MCPClientConfigStore(bridge: bridge)
        let original = "[mcp_servers]\ncalendar-pro = { command = '\(oldBridge.path)', enabled = false }\n"
        let url = try fixture(original, as: .codex)
        let snapshot = await store.inspect(.codex, at: url)
        XCTAssertEqual(snapshot.status, .invalidPath)
        await expectError(.unsupported) { _ = try await store.apply(.repair, to: snapshot) }
        await expectError(.unsupported) { _ = try await store.apply(.remove, to: snapshot) }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), original)
    }

    func testJSONReenableAndRemoveLastOrMiddleEntryKeepsEscapedNeighbors() async throws {
        let store = MCPClientConfigStore(bridge: bridge)
        let path = try MCPClientConfiguration.quotedPath(bridge.path)
        for suffix in ["", #", "last":{"command":"third"}"#] {
            let prefix = #"{"mcpServers":{"first":{"args":["quote: \"",",}"]}"#
            let entry = #", "calendar-pro":{"command":\#(path),"enabled":false}"#
            let url = try fixture(prefix + entry + suffix + "}}", as: .cursor)
            let disabled = await store.inspect(.cursor, at: url)
            XCTAssertEqual(disabled.status, .disabledByClient)
            _ = try await store.apply(.enable, to: disabled)
            let enabled = await store.inspect(.cursor, at: url)
            XCTAssertEqual(enabled.status, .configured)
            _ = try await store.apply(.remove, to: enabled)
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), prefix + suffix + "}}")
        }
    }

    func testExternalChangesBlockStaleWriteAndUndo() async throws {
        let store = MCPClientConfigStore(bridge: bridge)
        let url = try fixture("{}", as: .cursor)
        let initial = await store.inspect(.cursor, at: url)
        let change = try await store.apply(.enable, to: initial)
        let current = await store.inspect(.cursor, at: url)
        let edited = try String(contentsOf: url, encoding: .utf8) + "\n"
        try Data(edited.utf8).write(to: url)
        await expectError(.changed) { _ = try await store.apply(.remove, to: current) }
        await expectError(.changed) { try await store.undo(XCTUnwrap(change)) }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), edited)
    }

    func testMissingBundledBridgeAllowsRemovalButNotAddition() async throws {
        let store = MCPClientConfigStore(bridge: oldBridge)
        let url = try fixture(try MCPClientConfiguration.codex.snippet(bridgePath: oldBridge.path), as: .codex)
        let current = await store.inspect(.codex, at: url)
        XCTAssertFalse(current.bridgeAvailable)
        _ = try await store.apply(.remove, to: current)
        let removed = await store.inspect(.codex, at: url)
        await expectError(.bridgeMissing) { _ = try await store.apply(.enable, to: removed) }
    }

    func testRejectsSymlinkAndReadOnlyFile() async throws {
        let store = MCPClientConfigStore(bridge: bridge)
        let url = try fixture("{}", as: .cursor)
        let link = root.appending(path: "link.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        let symbolic = await store.inspect(.cursor, at: link)
        XCTAssertEqual(symbolic.status, .permissionDenied)
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: url.path)
        let readOnly = await store.inspect(.cursor, at: url)
        XCTAssertEqual(readOnly.status, .permissionDenied)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "{}")
    }

    private func expectError(_ expected: MCPClientConfigError, _ operation: () async throws -> Void) async {
        do {
            try await operation()
            XCTFail("Unexpected success")
        } catch {
            XCTAssertEqual(error as? MCPClientConfigError, expected)
        }
    }
}
