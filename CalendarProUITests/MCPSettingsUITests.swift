import AppKit
import XCTest

final class MCPSettingsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        terminateExistingInstances()
    }

    override func tearDownWithError() throws {
        terminateExistingInstances()
    }

    @MainActor
    func testCodexProxyMigrationRequiresConfirmationAndSupportsUndo() throws {
        let suite = "MCPSettingsUITests-\(UUID().uuidString)"
        let home = FileManager.default.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
        let url = home.appending(path: ".codex/config.toml")
        let proxy = home.appending(path: ".codex/bin/calendar-pro-mcp.py")
        try FileManager.default.createDirectory(at: proxy.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: home)
        }
        let script = Data("""
        BRIDGE = "/Applications/CalendarPro.app/Contents/Helpers/CalendarProMCPBridge"
        if isinstance(experimental.get("codex/auth-change"), dict):
            del experimental["codex/auth-change"]
        with subprocess.Popen([BRIDGE], stdin=subprocess.PIPE) as bridge:
            pass
        """.utf8)
        try script.write(to: proxy)
        let other = "[mcp_servers.other]\ncommand = 'other'\nargs = ['keep']\n"
        let original = """
        [mcp_servers.calendar-pro]
        command = "/usr/bin/python3"
        args = ["-I", "-B", "\(proxy.path)"]
        \(other)
        """
        try Data(original.utf8).write(to: url)
        let (app, settings) = try openMCPSettings(suite: suite, home: home)
        let migrate = settings.buttons["settings-mcp-migrate-codex"]
        scrollToClients(settings)
        let action = settings.buttons["settings-mcp-client-codex"]
        XCTAssertTrue(settings.staticTexts["已配置（自定义）"].waitForExistence(timeout: 5))
        XCTAssertEqual(action.label, "移除…")
        migrate.click()
        let cancel = app.buttons["取消"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 3))
        cancel.click()
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), original)

        migrate.click()
        let confirm = app.buttons["确认迁移"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.click()
        let undo = settings.links["settings-mcp-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        let bridge = try applicationURL().appending(path: "Contents/Helpers/CalendarProMCPBridge").path
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "[mcp_servers.calendar-pro]\ncommand = \"\(bridge)\"\n" + other)
        XCTAssertEqual(try Data(contentsOf: proxy), script)
        XCTAssertFalse(migrate.exists)
        undo.click()
        XCTAssertTrue(migrate.waitForExistence(timeout: 5))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), original)

        try Data("# different launcher".utf8).write(to: proxy, options: .atomic)
        XCTAssertTrue(settings.staticTexts["自定义启动"].waitForExistence(timeout: 5))
        XCTAssertFalse(action.exists)
        let takeover = settings.buttons["settings-mcp-takeover-codex"]
        XCTAssertTrue(takeover.waitForExistence(timeout: 3))
        takeover.click()
        XCTAssertTrue(app.buttons["确认接管"].waitForExistence(timeout: 3))
        app.buttons["取消"].click()
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), original)
    }

    @MainActor
    func testFileReplacementRefreshesStatusAndRepairPreservesCustomSettings() throws {
        let suite = "MCPSettingsUITests-\(UUID().uuidString)"
        let home = FileManager.default.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
        let url = home.appending(path: ".cursor/mcp.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: home)
        }
        try Data("{}".utf8).write(to: url)
        let (app, settings) = try openMCPSettings(suite: suite, home: home)
        scrollToClients(settings)
        let action = settings.buttons["settings-mcp-client-cursor"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        XCTAssertEqual(action.label, "添加配置")
        let broken = #"{"mcpServers":{"calendar-pro":{"command":"/Missing.app/Contents/Helpers/CalendarProMCPBridge","args":["keep"]}}}"#
        try Data(broken.utf8).write(to: url, options: .atomic)
        let repair = settings.buttons["settings-mcp-repair-cursor"]
        XCTAssertTrue(repair.waitForExistence(timeout: 5))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), broken)
        repair.click()
        let update = app.buttons["更新路径"]
        XCTAssertTrue(update.waitForExistence(timeout: 3))
        update.click()
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        XCTAssertEqual(action.label, "移除…")
        let expectedPath = try applicationURL().appending(path: "Contents/Helpers/CalendarProMCPBridge").path
        let updated = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(updated.contains(expectedPath))
        XCTAssertTrue(updated.contains(#""args":["keep"]"#))
        action.click()
        let cancel = app.buttons["取消"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 3))
        cancel.click()
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), updated)
        XCTAssertEqual(action.label, "移除…")
    }

    @MainActor
    func testMCPSettingsShowsControlledWriteModeAndStaysDisabledByDefault() throws {
        let suite = "MCPSettingsUITests-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let home = FileManager.default.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let (app, settings) = try openMCPSettings(suite: suite, home: home)
        let toggle = settings.descendants(matching: .any)["settings-mcp-enabled"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        if CGPreflightScreenCaptureAccess() {
            let attachment = XCTAttachment(screenshot: settings.screenshot())
            attachment.name = "mcp-setup"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertEqual(toggle.value as? Int, 0, toggle.debugDescription)
        XCTAssertTrue(settings.descendants(matching: .any)["settings-mcp-status"].exists)
        XCTAssertTrue(settings.descendants(matching: .any)["settings-mcp-header-guide"].exists)
        XCTAssertTrue(settings.staticTexts["选择访问范围"].exists)
        let mode = settings.staticTexts["settings-mcp-current-mode"]
        XCTAssertEqual(mode.value as? String, "只读")
        let writeMode = settings.descendants(matching: .any)["settings-mcp-write-mode"]
        XCTAssertTrue(writeMode.exists)
        let deletion = settings.descendants(matching: .any)["settings-mcp-allows-delete"]
        XCTAssertFalse(deletion.exists)
        writeMode.radioButtons.element(boundBy: 1).click()
        XCTAssertTrue(deletion.waitForExistence(timeout: 3))
        XCTAssertEqual(mode.value as? String, "允许受控写入")
        if !deletion.isHittable {
            settings.scrollViews["settings-mcp-scroll"].scroll(byDeltaX: 0, deltaY: -120)
        }
        deletion.click()
        XCTAssertTrue(app.buttons["取消"].waitForExistence(timeout: 3))
        app.buttons["取消"].click()
        XCTAssertEqual(deletion.value as? Int, 0)
        deletion.click()
        let confirmDeletion = app.buttons["允许删除"]
        XCTAssertTrue(confirmDeletion.waitForExistence(timeout: 3))
        confirmDeletion.click()
        XCTAssertEqual(deletion.value as? Int, 1)
        writeMode.radioButtons.element(boundBy: 0).click()
        XCTAssertFalse(deletion.exists)
        writeMode.radioButtons.element(boundBy: 1).click()
        XCTAssertTrue(deletion.waitForExistence(timeout: 3))
        XCTAssertEqual(deletion.value as? Int, 0)
        XCTAssertEqual(toggle.value as? Int, 0)
        scrollToClients(settings)
        let codex = settings.buttons["settings-mcp-client-codex"]
        let cursor = settings.buttons["settings-mcp-client-cursor"]
        let toml = home.appending(path: ".codex/config.toml")
        XCTAssertTrue(codex.waitForExistence(timeout: 5))
        XCTAssertEqual(codex.label, "添加配置")
        XCTAssertFalse(FileManager.default.fileExists(atPath: toml.path))
        func waitForCodex(_ enabled: Bool) {
            let predicate = NSPredicate(format: "label == %@", enabled ? "移除…" : "添加配置")
            let change = XCTNSPredicateExpectation(predicate: predicate, object: codex)
            XCTAssertEqual(XCTWaiter.wait(for: [change], timeout: 5), .completed)
        }
        codex.click()
        waitForCodex(true)
        XCTAssertTrue(try String(contentsOf: toml, encoding: .utf8).contains("[mcp_servers.calendar-pro]"))
        XCTAssertEqual(cursor.label, "添加配置")
        XCTAssertEqual(toggle.value as? Int, 0)
        codex.click()
        let remove = app.buttons["移除配置"]
        XCTAssertTrue(remove.waitForExistence(timeout: 3))
        XCTAssertTrue(try String(contentsOf: toml, encoding: .utf8).contains("calendar-pro"))
        remove.click()
        waitForCodex(false)
        XCTAssertTrue(settings.links["settings-mcp-undo"].waitForExistence(timeout: 3))
        XCTAssertFalse(try String(contentsOf: toml, encoding: .utf8).contains("calendar-pro"))
        settings.links["settings-mcp-undo"].click()
        waitForCodex(true)
        XCTAssertTrue(try String(contentsOf: toml, encoding: .utf8).contains("calendar-pro"))
        try Data("[mcp_servers.calendar-pro]\ncommand = '/other/tool'".utf8).write(to: toml, options: .atomic)
        settings.buttons["settings-mcp-refresh"].click()
        XCTAssertTrue(settings.staticTexts["配置冲突"].waitForExistence(timeout: 4))
        XCTAssertFalse(codex.exists)
        let manual = settings.links["settings-mcp-manual"]
        if !manual.isHittable {
            settings.scrollViews["settings-mcp-scroll"].scroll(byDeltaX: 0, deltaY: -220)
        }
        manual.click()
        let copy = settings.buttons["settings-mcp-copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 3))
        XCTAssertTrue(copy.isHittable)
        let config = settings.descendants(matching: .any)["settings-mcp-config"]
        XCTAssertTrue(config.exists)
        XCTAssertTrue(settings.descendants(matching: .any)["settings-mcp-verify"].exists)

        let formats = settings.descendants(matching: .any)["settings-mcp-format"]
        formats.radioButtons["Claude Desktop"].click()
        XCTAssertTrue(settings.staticTexts.matching(NSPredicate(format: "value CONTAINS 'mcpServers'")).firstMatch.waitForExistence(timeout: 3))
        formats.radioButtons.element(boundBy: 3).click()
        XCTAssertTrue(settings.buttons["复制路径"].waitForExistence(timeout: 3))
        settings.buttons["settings-mcp-manual-done"].click()
    }
}

private extension MCPSettingsUITests {
    @MainActor
    func scrollToClients(_ settings: XCUIElement) {
        let scroll = settings.scrollViews["settings-mcp-scroll"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        scroll.scroll(byDeltaX: 0, deltaY: -780)
    }

    @MainActor
    func openMCPSettings(suite: String, home: URL) throws -> (XCUIApplication, XCUIElement) {
        let url = try applicationURL()
        let app = XCUIApplication(url: url)
        let bundleIdentifier = try XCTUnwrap(Bundle(url: url)?.bundleIdentifier)
        let testURL = url.resolvingSymlinksInPath().standardizedFileURL
        let conflict = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).contains {
            $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL != testURL
        }
        try XCTSkipIf(conflict, "Another CalendarPro instance is running. Use the isolated UI test command in README.")
        app.launchArguments = ["-appLanguage", "simplifiedChinese"]
        app.launchEnvironment = [
            "CALENDAR_PRO_UI_TEST_MODE": "popover-window",
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite,
            "CALENDAR_PRO_UI_TEST_MCP_HOME": home.path
        ]
        app.launch()
        let settingsButton = app.buttons["calendar-popover-settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        settingsButton.click()
        let settings = app.windows["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        let mcpRow = settings.descendants(matching: .any)["settings-mcp"]
        XCTAssertTrue(mcpRow.waitForExistence(timeout: 5))
        mcpRow.click()
        return (app, settings)
    }

    func applicationURL() throws -> URL {
        let productsDirectory = Bundle.main.bundleURL.deletingLastPathComponent()
        let appURL = productsDirectory.appendingPathComponent("CalendarPro.app")
        guard FileManager.default.fileExists(atPath: appURL.path) else {
            throw NSError(domain: "MCPSettingsUITests", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Missing app at \(appURL.path)"
            ])
        }
        return appURL
    }

    func terminateExistingInstances() {
        guard let url = try? applicationURL(),
              let bundleIdentifier = Bundle(url: url)?.bundleIdentifier else { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).forEach { application in
            _ = application.terminate()
        }
    }
}
