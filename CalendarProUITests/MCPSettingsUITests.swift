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

        let toggle = settings.checkBoxes["settings-mcp-enabled"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertFalse(toggle.isSelected)
        XCTAssertTrue(settings.staticTexts["Beta 版本支持受控写入。其他 AI Agent 只能通过本机 Bridge 访问已授权且列入白名单的来源。"].exists)
        XCTAssertTrue(settings.descendants(matching: .any)["settings-mcp-status"].exists)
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
