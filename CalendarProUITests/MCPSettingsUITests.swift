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
    func testMCPSettingsShowsControlledWriteModeAndStaysDisabledByDefault() throws {
        let suite = "MCPSettingsUITests-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let app = XCUIApplication(url: try applicationURL())
        try launchApplication(app, environment: [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite
        ])

        let settingsButton = app.buttons["calendar-popover-settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        settingsButton.click()

        let settings = app.windows["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        let mcpRow = settings.descendants(matching: .any)["settings-mcp"]
        XCTAssertTrue(mcpRow.waitForExistence(timeout: 5))
        mcpRow.click()

        let toggle = settings.descendants(matching: .any)["settings-mcp-enabled"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let attachment = XCTAttachment(screenshot: settings.screenshot())
        attachment.name = "mcp-setup"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertEqual(toggle.value as? Int, 0, toggle.debugDescription)
        XCTAssertTrue(settings.descendants(matching: .any)["settings-mcp-status"].exists)
        XCTAssertTrue(settings.descendants(matching: .any)["settings-mcp-header-guide"].exists)
        XCTAssertTrue(settings.staticTexts["选择访问范围"].exists)
        let mode = settings.staticTexts["settings-mcp-current-mode"]
        XCTAssertEqual(mode.value as? String, "只读")
        let writeMode = settings.descendants(matching: .any)["settings-mcp-write-mode"]
        XCTAssertTrue(writeMode.exists)
        XCTAssertFalse(settings.checkBoxes["settings-mcp-allows-delete"].exists)
        let copy = settings.buttons["settings-mcp-copy"]
        XCTAssertTrue(copy.isHittable)
        let config = settings.descendants(matching: .any)["settings-mcp-config"]
        XCTAssertTrue(config.exists)
        XCTAssertTrue(settings.descendants(matching: .any)["settings-mcp-verify"].exists)

        let formats = settings.descendants(matching: .any)["settings-mcp-format"]
        formats.radioButtons["Claude Desktop"].click()
        XCTAssertTrue(settings.staticTexts.matching(NSPredicate(format: "value CONTAINS 'mcpServers'")).firstMatch.waitForExistence(timeout: 3))
        formats.radioButtons.element(boundBy: 3).click()
        XCTAssertTrue(settings.buttons["复制路径"].waitForExistence(timeout: 3))
        if !writeMode.isHittable {
            settings.scrollViews["settings-mcp-scroll"].scroll(byDeltaX: 0, deltaY: -360)
        }
        writeMode.radioButtons.element(boundBy: 1).click()
        XCTAssertTrue(settings.checkBoxes["settings-mcp-allows-delete"].waitForExistence(timeout: 3))
        XCTAssertEqual(mode.value as? String, "允许受控写入")
        XCTAssertEqual(toggle.value as? Int, 0)
    }
}

private extension MCPSettingsUITests {
    @MainActor
    func launchApplication(_ app: XCUIApplication, environment: [String: String]) throws {
        let url = try applicationURL()
        let bundleIdentifier = try XCTUnwrap(Bundle(url: url)?.bundleIdentifier)
        let testURL = url.resolvingSymlinksInPath().standardizedFileURL
        let conflict = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).contains {
            $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL != testURL
        }
        try XCTSkipIf(conflict, "Another CalendarPro instance is running. Use the isolated UI test command in README.")
        app.launchArguments = ["-appLanguage", "simplifiedChinese"]
        app.launchEnvironment = [
            "CALENDAR_PRO_UI_TEST_MODE": "popover-window"
        ].merging(environment) { _, override in override }
        app.launch()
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
