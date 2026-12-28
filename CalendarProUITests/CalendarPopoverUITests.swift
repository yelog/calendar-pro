import AppKit
import XCTest

final class CalendarPopoverUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        terminateExistingInstances()
    }

    override func tearDownWithError() throws {
        terminateExistingInstances()
    }

    @MainActor
    func testSmartEntryReviewsPastedMessageWithoutSaving() throws {
        let suite = "SmartEntryUITests-\(UUID())"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let app = XCUIApplication(url: try applicationURL())
        try launchApplication(app, environment: [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite,
            "CALENDAR_PRO_UI_TEST_NOW": "2026-12-19T04:00:00Z",
            "CALENDAR_PRO_UI_TEST_PASTE": "12月22日 3 点在松林厅开新品评审会。请在12月21日17:00前提交原型。"
        ])
        XCTAssertTrue(app.buttons["calendar-search"].waitForExistence(timeout: 5))
        app.typeKey("v", modifierFlags: .command)
        let analyze = app.buttons["smart-entry-analyze"]
        XCTAssertTrue(analyze.waitForExistence(timeout: 8))
        XCTAssertTrue(analyze.isEnabled)
        attachScreenshot(app, name: "smart-entry-input")
        analyze.click()
        let afternoon = app.buttons["smart-entry-pm"]
        XCTAssertTrue(afternoon.waitForExistence(timeout: 5))
        let create = app.buttons["smart-entry-create"]
        XCTAssertFalse(create.isEnabled)
        attachScreenshot(app, name: "smart-entry-review")
        afternoon.click()
        XCTAssertTrue(afternoon.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.textFields["smart-entry-instruction"].waitForExistence(timeout: 3))
        app.buttons["smart-entry-close"].click()
        let resume = app.buttons["calendar-resume-draft"]
        XCTAssertTrue(resume.waitForExistence(timeout: 3))
        XCTAssertFalse(create.exists)
        XCTAssertFalse(resume.label.contains("松林厅"))
        attachScreenshot(of: app.windows["Calendar Pro"], name: "calendar-draft")
        // A second paste must not replace the reviewed draft.
        app.typeKey("v", modifierFlags: .command)
        let replace = app.buttons["calendar-replace-draft"]
        XCTAssertTrue(replace.waitForExistence(timeout: 3))
        resume.click()
        XCTAssertTrue(app.textFields["smart-entry-instruction"].waitForExistence(timeout: 3))
        XCTAssertFalse(afternoon.exists)
        app.buttons["smart-entry-request-discard"].click()
        let discard = app.buttons["smart-entry-discard"]
        XCTAssertTrue(discard.waitForExistence(timeout: 3))
        discard.click()
        XCTAssertTrue(create.waitForNonExistence(timeout: 3))
        XCTAssertFalse(resume.exists)
    }

    @MainActor
    func testComposerTimePickerAcceptsSlotEdgesAndCustomMinutes() throws {
        let suite = "ComposerTimePickerUITests-\(UUID())"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let app = XCUIApplication(url: try applicationURL())
        // Smart Entry uses the same picker without requiring a writable calendar.
        try launchApplication(app, environment: [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite,
            "CALENDAR_PRO_UI_TEST_NOW": "2026-12-19T04:00:00Z",
            "CALENDAR_PRO_UI_TEST_PASTE": "12 月 22 日 14:00–15:00 开会"
        ])
        XCTAssertTrue(app.buttons["calendar-search"].waitForExistence(timeout: 5))
        app.typeKey("v", modifierFlags: .command)
        let analyze = app.buttons["smart-entry-analyze"]
        XCTAssertTrue(analyze.waitForExistence(timeout: 5))
        analyze.click()

        let start = app.buttons["开始 14:00"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.click()
        let slot = app.buttons["14:15"]
        XCTAssertTrue(slot.wait(for: \.isHittable, toEqual: true, timeout: 3))
        slot.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).click()
        let updated = app.buttons["开始 14:15"]
        XCTAssertTrue(updated.waitForExistence(timeout: 3))

        updated.click()
        let field = app.textFields.matching(NSPredicate(format: "value == %@", "14:15")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText("14:07")
        let confirm = app.buttons["好"]
        XCTAssertTrue(confirm.isHittable)
        confirm.click()
        XCTAssertTrue(app.buttons["开始 14:07"].waitForExistence(timeout: 3))
        let close = app.buttons["smart-entry-close"]
        app.typeKey(.escape, modifierFlags: [])
        let resume = app.buttons["calendar-resume-draft"]
        XCTAssertTrue(resume.waitForExistence(timeout: 3))
        resume.click()
        XCTAssertTrue(app.buttons["开始 14:07"].waitForExistence(timeout: 3))
        app.buttons["smart-entry-request-discard"].click()
        let discard = app.buttons["smart-entry-discard"]
        XCTAssertTrue(discard.waitForExistence(timeout: 3))
        discard.click()
        XCTAssertTrue(close.waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testSmartEntryOpensProviderSettingsAndReturnsWithoutSending() throws {
        let suite = "SmartEntrySettingsUITests-\(UUID())"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let app = XCUIApplication(url: try applicationURL())
        try launchApplication(app, environment: [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite,
            "CALENDAR_PRO_UI_TEST_PASTE": "12月22日 14:00 开会"
        ])
        XCTAssertTrue(app.buttons["calendar-search"].waitForExistence(timeout: 5))
        app.typeKey("v", modifierFlags: .command)
        let settingsButton = app.descendants(matching: .any)["smart-entry-settings-button"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 8))
        settingsButton.click()
        let settings = app.windows["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        let provider = settings.descendants(matching: .any)["smart-entry-provider"]
        XCTAssertTrue(provider.waitForExistence(timeout: 5))
        provider.radioButtons.element(boundBy: 2).click()
        let endpoint = settings.textFields["smart-entry-endpoint"]
        XCTAssertTrue(endpoint.waitForExistence(timeout: 5))
        XCTAssertTrue(endpoint.isHittable)
        endpoint.click()
        endpoint.typeText("http://127.0.0.1:3425/v1")
        XCTAssertEqual(endpoint.value as? String, "http://127.0.0.1:3425/v1")
        settings.links["smart-entry-request-urls"].click()
        XCTAssertTrue(settings.descendants(matching: .any)["smart-entry-request-paths"].waitForExistence(timeout: 3))
        let attachment = XCTAttachment(screenshot: settings.screenshot())
        attachment.name = "smart-entry-custom-provider"
        attachment.lifetime = .keepAlways
        add(attachment)
        let keyField = settings.descendants(matching: .any)["smart-entry-api-key"]
        XCTAssertTrue(keyField.waitForExistence(timeout: 3))
        if !keyField.isHittable {
            settings.scrollViews["settings-smart-scroll"].scroll(byDeltaX: 0, deltaY: -220)
        }
        XCTAssertTrue(keyField.isHittable)
        XCTAssertTrue(keyField.isEnabled)
        keyField.click()
        keyField.typeText("sk-ui-local-test")
        let visibility = settings.buttons["smart-entry-api-key-visibility"]
        XCTAssertTrue(visibility.waitForExistence(timeout: 2))
        XCTAssertTrue(visibility.isEnabled)
        visibility.click()
        let revealedKey = settings.textFields["smart-entry-api-key"]
        XCTAssertTrue(revealedKey.waitForExistence(timeout: 2))
        XCTAssertEqual(revealedKey.value as? String, "sk-ui-local-test")
        visibility.click()
        XCTAssertTrue(settings.buttons["smart-entry-load-models"].isEnabled)
        settings.buttons[XCUIIdentifierCloseWindow].click()
        let discard = app.buttons["放弃更改"]
        XCTAssertTrue(discard.waitForExistence(timeout: 3))
        discard.click()
        XCTAssertTrue(app.buttons["smart-entry-analyze"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.buttons["smart-entry-analyze"].label, "配置自定义 AI")
        app.buttons["smart-entry-request-discard"].click()
        app.buttons["smart-entry-discard"].click()
        XCTAssertTrue(settingsButton.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.buttons["calendar-search"].exists)
    }

    @MainActor
    func testSearchAndReturnToCalendarWithoutGrantingAccess() throws {
        let suiteName = "CalendarSearchUITests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            terminateExistingInstances()
            defaults.removePersistentDomain(forName: suiteName)
        }
        let app = XCUIApplication(url: try applicationURL())
        try launchApplication(app, environment: [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suiteName,
            "CALENDAR_PRO_UI_TEST_NOW": "2027-02-10T12:00:00Z"
        ])
        let search = app.buttons["calendar-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        app.typeKey("f", modifierFlags: .command)
        let text = app.textFields["calendar-search-title"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        app.typeKey("r", modifierFlags: [])
        XCTAssertEqual(text.value as? String, "r")
        attachScreenshot(app, name: "calendar-search-focused")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        let summary = app.descendants(matching: .any)["calendar-popover-selected-date-summary"]
        let original = summary.label
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertNotEqual(summary.label, original)
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertEqual(summary.label, original)
        attachScreenshot(app, name: "calendar-after-search")
        app.buttons["vacation-guide-button"].click()
        let picker = app.descendants(matching: .any)["vacation-mode"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        let plans = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "vacation-plan-春节-"))
        XCTAssertTrue(plans.firstMatch.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(plans.count, 1)
        plans.element(boundBy: 1).click()
        let planner = app.descendants(matching: .any)["vacation-guide-content"]
        attachScreenshot(of: planner, name: "leave-comparison")
        picker.radioButtons.element(boundBy: 1).click()
        XCTAssertTrue(app.descendants(matching: .any)["workday-result"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testVacationPlannerOpensNextYearAndKeepsOneHolidayExpanded() throws {
        let suite = "LeavePlannerUITests-\(UUID())"
        let app = XCUIApplication(url: try applicationURL())
        defer {
            app.terminate()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        try launchApplication(app, environment: [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite,
            "CALENDAR_PRO_UI_TEST_NOW": "2026-12-25T04:00:00Z"
        ], initialZone: "Asia/Shanghai", preferences: holidayPreferences(activeRegionIDs: ["mainland-cn"]))

        let entry = app.buttons["vacation-guide-button"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.click()
        let planner = app.descendants(matching: .any)["vacation-guide-content"]
        XCTAssertTrue(planner.waitForExistence(timeout: 5))
        let newYear = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "vacation-plan-元旦-"))
        let spring = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "vacation-plan-春节-"))
        XCTAssertTrue(newYear.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(planner.staticTexts["2027年"].exists)
        XCTAssertTrue(newYear.firstMatch.label.contains("未检查"), newYear.firstMatch.label)
        XCTAssertEqual(spring.count, 0)
        let size = planner.frame.size
        XCTAssertEqual(size.width, 460, accuracy: 1)
        XCTAssertLessThanOrEqual(size.height, 616)

        let grid = planner.descendants(matching: .any)["vacation-calendar"]
        XCTAssertTrue(grid.waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(grid.frame.height, 2 * 44 + 16)
        attachScreenshot(of: planner, name: "leave-planner-upcoming")
        let springHeader = app.buttons["vacation-group-春节"]
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(spring.firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(newYear.firstMatch.waitForNonExistence(timeout: 3))
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(app.descendants(matching: .any)["vacation-comparison"].waitForExistence(timeout: 3))
        XCTAssertEqual(planner.frame.size, size)
        attachScreenshot(of: planner, name: "leave-planner-spring-alternative")
        springHeader.click()
        XCTAssertTrue(spring.firstMatch.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.buttons["vacation-copy-image"].exists)

        app.buttons["vacation-previous-year"].click()
        XCTAssertTrue(app.staticTexts["2026年"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["vacation-copy-image"].waitForExistence(timeout: 3))
        XCTAssertEqual(planner.frame.size, size)
        attachScreenshot(of: planner, name: "leave-planner-year-review")
        let budget = app.popUpButtons["vacation-budget"]
        budget.click()
        let oneDay = app.menuItems["1 天"]
        XCTAssertTrue(oneDay.waitForExistence(timeout: 3))
        oneDay.click()
        XCTAssertEqual(budget.value as? String, "1 天")
        let moon = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "vacation-plan-中秋节-"))
        XCTAssertTrue(moon.firstMatch.waitForExistence(timeout: 3))
        XCTAssertEqual(planner.frame.size, size)
        let picker = app.descendants(matching: .any)["vacation-mode"]
        picker.radioButtons.element(boundBy: 1).click()
        XCTAssertTrue(app.descendants(matching: .any)["workday-result"].waitForExistence(timeout: 3))
        picker.radioButtons.element(boundBy: 0).click()
        XCTAssertTrue(moon.firstMatch.waitForExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(planner.waitForNonExistence(timeout: 3))

        // Selecting a different day in the current month is an explicit request to browse that year.
        app.descendants(matching: .any)["calendar-day-2026-12-23"].click()
        entry.click()
        XCTAssertTrue(planner.staticTexts["2026年"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["vacation-locate"].waitForExistence(timeout: 3))
        app.buttons["vacation-locate"].click()
        XCTAssertTrue(planner.waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testReminderListOpensBesideCalendarAndSharesPlannerPlacement() throws {
        let suite = "ReminderListUITests-\(UUID())"
        let environment = [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite,
            "CALENDAR_PRO_UI_TEST_NOW": "2026-12-25T04:00:00Z"
        ]
        var preferences = holidayPreferences(activeRegionIDs: ["mainland-cn"])
        preferences["compactPopover"] = true
        preferences["showEvents"] = true
        preferences["showUpcomingSection"] = true
        preferences["eventListMode"] = "overview"
        preferences["upcomingEnabledCalendarIDs"] = ["ui-test-unavailable-calendar"]
        preferences["showRemindersBoard"] = true
        preferences["boardEnabledReminderCalendarIDs"] = ["ui-test-unavailable-list"]
        preferences["boardDefaultExpanded"] = true // Legacy settings must still open on the calendar.
        let app = XCUIApplication(url: try applicationURL())
        defer {
            app.terminate()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        try launchApplication(app, environment: environment, initialZone: "Asia/Shanghai", preferences: preferences)

        let panel = app.windows["Calendar Pro"]
        let elements = panel.descendants(matching: .any)
        let summary = elements["calendar-popover-selected-date-summary"]
        let overview = elements["calendar-popover-overview-events"]
        let entry = panel.buttons["calendar-popover-reminders-list-button"]
        let list = app.descendants(matching: .any)["calendar-popover-reminders-list"]
        let close = app.buttons["reminders-board-close"]
        let planner = app.descendants(matching: .any)["vacation-guide-content"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertEqual(entry.label, "提醒清单")
        XCTAssertFalse(list.exists)
        app.activate()
        elements["calendar-day-2026-12-24"].click()
        XCTAssertTrue(summary.label.contains("12月24日"), summary.label)
        XCTAssertTrue(overview.exists)
        let selection = summary.label
        let size = panel.frame.size
        XCTAssertEqual(size.width, 340, accuracy: 1)
        attachScreenshot(app, name: "reminder-list-footer")

        entry.click()
        guard list.waitForExistence(timeout: 5) else { return XCTFail("Missing reminder list window") }
        guard !elements["calendar-popover-reminders-list"].exists else {
            return XCTFail("The reminder list replaced the calendar instead of opening a separate window")
        }
        XCTAssertTrue(close.exists)
        XCTAssertTrue(entry.isHittable)
        XCTAssertTrue(overview.exists)
        XCTAssertEqual(summary.label, selection)
        XCTAssertEqual(panel.frame.width, size.width, accuracy: 1)
        XCTAssertEqual(panel.frame.height, size.height, accuracy: 1)
        let listFrame = list.frame
        XCTAssertEqual(listFrame.width, 460, accuracy: 1)
        let screenshot = XCTAttachment(screenshot: list.screenshot())
        screenshot.name = "reminder-list"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.typeKey(.rightArrow, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(list.waitForNonExistence(timeout: 3))
        XCTAssertEqual(summary.label, selection)

        entry.click()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        entry.click()
        XCTAssertEqual(app.buttons.matching(identifier: "reminders-board-close").count, 1)
        let day = elements["calendar-day-2026-12-23"]
        XCTAssertTrue(day.isHittable)
        day.click()
        XCTAssertTrue(day.wait(for: \.isSelected, toEqual: true, timeout: 3), summary.label)
        XCTAssertTrue(summary.label.contains("12月23日"), summary.label)
        XCTAssertTrue(list.exists)
        close.click()
        XCTAssertTrue(list.waitForNonExistence(timeout: 3))
        XCTAssertTrue(summary.label.contains("12月23日"), summary.label)

        entry.click()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        panel.buttons["vacation-guide-button"].click()
        XCTAssertTrue(planner.waitForExistence(timeout: 5))
        XCTAssertTrue(list.waitForNonExistence(timeout: 3))
        XCTAssertEqual(planner.frame.minX, listFrame.minX, accuracy: 1)
        XCTAssertEqual(planner.frame.minY, listFrame.minY, accuracy: 1)
        XCTAssertEqual(planner.frame.width, listFrame.width, accuracy: 1)
        entry.click()
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertTrue(planner.waitForNonExistence(timeout: 3))
        app.terminate()
        try launchApplication(app, environment: environment, preferences: preferences)
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertFalse(list.exists)
    }

    @MainActor
    func testSettingsMenuReusesExistingWindow() throws {
        try assertSettingsWindowReused { app in
            let current = openSettingsMenuItem(in: app)
            XCTAssertFalse(current.isEnabled)
            XCTAssertEqual(current.title, "Settings…")
            app.typeKey(.escape, modifierFlags: [])

            // Give the existing calendar window focus without closing Settings.
            let windows = app.menuBars.firstMatch.menuBarItems["Window"]
            windows.click()
            windows.menuItems["Calendar Pro"].click()
            let available = openSettingsMenuItem(in: app)
            XCTAssertTrue(available.isEnabled)
            available.click()
        }
    }

    @MainActor
    func testSettingsShortcutReusesExistingWindow() throws {
        try assertSettingsWindowReused { app in
            app.typeKey(",", modifierFlags: .command)
        }
    }

    @MainActor
    func testSettingsMenuUsesSystemLanguageWhenAppLanguageDiffers() throws {
        let suite = "SettingsLanguageUITests-\(UUID())"
        let app = XCUIApplication(url: try applicationURL())
        defer {
            app.terminate()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        try launchApplication(
            app, environment: ["CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite],
            appLanguage: "english", systemLanguage: "zh-Hans"
        )
        XCTAssertTrue(app.buttons["calendar-popover-settings"].waitForExistence(timeout: 5))
        let item = openSettingsMenuItem(in: app)
        XCTAssertEqual(item.title, "设置…")
        XCTAssertTrue(item.isEnabled)
        item.click()
        XCTAssertTrue(app.windows["Settings"].textFields["settings-search"].waitForExistence(timeout: 5))
        XCTAssertFalse(openSettingsMenuItem(in: app).isEnabled)
        app.typeKey(.escape, modifierFlags: [])
    }

    @MainActor
    func testSettingsMenuStaysDisabledDuringCloseConfirmation() throws {
        let suite = "SettingsSheetUITests-\(UUID())"
        let app = XCUIApplication(url: try applicationURL())
        defer {
            app.terminate()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        try launchApplication(app, environment: ["CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite])
        let gear = app.buttons["calendar-popover-settings"]
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.click()
        let settings = app.windows["设置"]
        let smart = settings.buttons["settings-smart"]
        XCTAssertTrue(smart.waitForExistence(timeout: 5))
        smart.click()
        let provider = settings.descendants(matching: .any)["smart-entry-provider"]
        provider.radioButtons.element(boundBy: 2).click()
        let endpoint = settings.textFields["smart-entry-endpoint"]
        XCTAssertTrue(endpoint.waitForExistence(timeout: 3))
        endpoint.click()
        endpoint.typeText("https://example.com/v1")
        settings.buttons[XCUIIdentifierCloseWindow].click()
        let keepEditing = app.buttons["继续编辑"]
        XCTAssertTrue(keepEditing.waitForExistence(timeout: 3))
        XCTAssertFalse(openSettingsMenuItem(in: app).isEnabled)
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(keepEditing.isHittable)
        keepEditing.click()
        XCTAssertTrue(keepEditing.waitForNonExistence(timeout: 3))
        XCTAssertEqual(endpoint.value as? String, "https://example.com/v1")
        XCTAssertFalse(openSettingsMenuItem(in: app).isEnabled)
        app.typeKey(.escape, modifierFlags: [])
    }

    @MainActor
    private func openSettingsMenuItem(in app: XCUIApplication) -> XCUIElement {
        let menu = app.menuBars.firstMatch.menuBarItems.matching(
            NSPredicate(format: "title BEGINSWITH[c] 'Calendar'")
        ).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 3))
        menu.click()
        let items = menu.menuItems.matching(NSPredicate(format: "title IN %@", ["Settings…", "设置…"]))
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 3))
        XCTAssertEqual(items.count, 1)
        return items.firstMatch
    }

    @MainActor
    private func assertSettingsWindowReused(reopen: (XCUIApplication) -> Void) throws {
        let suite = "SettingsReopenUITests-\(UUID())"
        let app = XCUIApplication(url: try applicationURL())
        defer {
            app.terminate()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        try launchApplication(app, environment: ["CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite], systemLanguage: "en")
        let gear = app.buttons["calendar-popover-settings"]
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.click()
        let settings = app.windows["设置"]
        let search = settings.textFields["settings-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.click()
        search.typeText("overview")
        let controls = settings.descendants(matching: .any)
        let result = controls["settings-result-overviewView"]
        XCTAssertTrue(result.waitForExistence(timeout: 3))
        let originalQuery = try XCTUnwrap(search.value as? String)
        XCTAssertFalse(originalQuery.isEmpty)
        let windowCount = app.windows.count

        reopen(app)

        // The empty SwiftUI window has a different title, so count all windows.
        let titles = app.windows.allElementsBoundByIndex.map(\.title)
        XCTAssertEqual(titles.count, windowCount, "Windows after reopening: \(titles)")
        XCTAssertEqual(search.value as? String, originalQuery)
        XCTAssertTrue(result.isHittable)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(controls["settings-overview-enabled"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testSettingsPagesAndKeyboardSearch() throws {
        let suite = "SettingsNavigationUITests-\(UUID())"
        let app = XCUIApplication(url: try applicationURL())
        defer {
            app.terminate()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        try launchApplication(app, environment: ["CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite])
        XCTAssertTrue(app.buttons["calendar-popover-settings"].waitForExistence(timeout: 5))
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        let controls = settings.descendants(matching: .any)
        for (page, control) in [
            ("general", "timeZonePicker"), ("panel", "panel-preset-minimal"),
            ("calendar", "settings-theme-classic"), ("menuBar", "settings-menu-preview-scene"),
            ("weather", "settings-weather-enabled"), ("region", "work-region-picker"),
            ("events", "settings-agenda-mode"), ("eventAlerts", "settings-alert-indicator"),
            ("reminders", "settings-showRemindersBoard"), ("pomodoro", "settings-pomodoro-enabled"),
            ("smart", "smart-entry-provider"), ("mcp", "settings-mcp-enabled"),
            ("about", "settings-check-updates")
        ] {
            if page != "general" { settings.buttons["settings-\(page)"].click() }
            XCTAssertTrue(controls[control].waitForExistence(timeout: 4), page)
            attachScreenshot(of: settings, name: "settings-\(page)")
        }
        app.typeKey("f", modifierFlags: .command)
        app.typeText("overview")
        XCTAssertTrue(controls["settings-result-overviewView"].waitForExistence(timeout: 3))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(controls["settings-overview-enabled"].waitForExistence(timeout: 3))
        XCTAssertFalse(controls["settings-day-enabled"].exists)
        app.typeKey("f", modifierFlags: .command)
        app.typeText("api key")
        XCTAssertTrue(controls["settings-result-service"].waitForExistence(timeout: 3))
        XCTAssertTrue(controls["settings-result-smartConfig"].exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(controls["settings-general"].waitForExistence(timeout: 3))
        XCTAssertTrue(controls["settings-overview-enabled"].exists)
        app.typeKey("f", modifierFlags: .command)
        app.typeText("api key")
        XCTAssertTrue(controls["settings-result-smartConfig"].waitForExistence(timeout: 3))
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(controls["smart-entry-provider"].waitForExistence(timeout: 3))
        XCTAssertFalse(controls["smart-entry-endpoint"].exists)
    }

    @MainActor
    func testAvailableUpdateMarksSettingsAndOffersReview() throws {
        let suite = "AvailableUpdateUITests-\(UUID())"
        let app = XCUIApplication(url: try applicationURL())
        defer {
            app.terminate()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        try launchApplication(app, environment: [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite,
            "CALENDAR_PRO_UI_TEST_UPDATE_SCENARIO": "available"
        ])
        let gear = app.buttons["calendar-popover-settings"]
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        XCTAssertEqual(gear.label, "设置，有新版本")
        app.typeKey(",", modifierFlags: .command)

        let settings = app.windows["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        let about = settings.buttons["settings-about"]
        XCTAssertTrue(about.waitForExistence(timeout: 5))
        XCTAssertEqual(about.label, "关于与更新，有新版本")
        about.click()
        let review = settings.buttons["settings-check-updates"]
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        XCTAssertEqual(review.label, "查看更新")
        let status = settings.staticTexts["settings-update-status"]
        XCTAssertTrue(status.exists)
        XCTAssertTrue((status.value as? String ?? status.label).contains("发现新版本 0.3.10"))
        XCTAssertFalse(settings.links["settings-update-download"].exists)
        attachScreenshot(of: settings, name: "settings-update-available")
        app.activate()
        XCTAssertTrue(review.wait(for: \.isHittable, toEqual: true, timeout: 5))
        review.click()
        XCTAssertTrue(about.wait(for: \.label, toEqual: "关于与更新", timeout: 3))
        XCTAssertEqual(gear.label, "设置")
        XCTAssertTrue(status.exists)
    }

    @MainActor
    func testFailedUpdateOffersDownloadAndRetry() throws {
        let suite = "FailedUpdateUITests-\(UUID())"
        let app = XCUIApplication(url: try applicationURL())
        defer {
            app.terminate()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        try launchApplication(app, environment: [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite,
            "CALENDAR_PRO_UI_TEST_UPDATE_SCENARIO": "failed"
        ])
        let gear = app.buttons["calendar-popover-settings"]
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        XCTAssertEqual(gear.label, "设置")
        gear.click()

        let settings = app.windows["设置"]
        let about = settings.buttons["settings-about"]
        XCTAssertTrue(about.waitForExistence(timeout: 5))
        about.click()
        let download = settings.links["settings-update-download"]
        XCTAssertTrue(download.waitForExistence(timeout: 5))
        let status = settings.staticTexts["settings-update-status"]
        XCTAssertEqual(status.value as? String ?? status.label, "检查更新失败")
        let retry = settings.buttons["settings-check-updates"]
        XCTAssertEqual(retry.label, "重试")
        attachScreenshot(of: settings, name: "settings-update-failed")
        app.activate()
        XCTAssertTrue(retry.wait(for: \.isHittable, toEqual: true, timeout: 5))
        retry.click()
        XCTAssertTrue(settings.staticTexts["settings-update-last-success"].waitForExistence(timeout: 3))
        XCTAssertEqual(status.value as? String ?? status.label, "已是最新版本")
        XCTAssertFalse(download.exists)
        XCTAssertEqual(retry.label, "检查更新")
    }

    @MainActor
    func testUpdatePreferencesRespectAutomaticChecksAndResetChannelStatus() throws {
        let suite = "UpdatePreferencesUITests-\(UUID())"
        let app = XCUIApplication(url: try applicationURL())
        defer {
            app.terminate()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        try launchApplication(app, environment: [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite,
            "CALENDAR_PRO_UI_TEST_UPDATE_SCENARIO": "failed"
        ])
        let gear = app.buttons["calendar-popover-settings"]
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.click()
        let settings = app.windows["设置"]
        let about = settings.buttons["settings-about"]
        XCTAssertTrue(about.waitForExistence(timeout: 5))
        about.click()

        let controls = settings.descendants(matching: .any)
        let check = controls["settings-auto-check-updates"]
        let install = controls["settings-auto-install-updates"]
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        XCTAssertTrue(settings.staticTexts["在后台下载，退出 Calendar Pro 时安装。"].exists)
        XCTAssertTrue(install.isEnabled)
        XCTAssertEqual(install.value as? Int, 0)
        install.click()
        XCTAssertEqual(install.value as? Int, 1)
        check.click()
        XCTAssertTrue(install.wait(for: \.isEnabled, toEqual: false, timeout: 3))
        XCTAssertTrue(settings.staticTexts["请先开启自动检查更新。"].waitForExistence(timeout: 3))
        XCTAssertTrue(settings.buttons["settings-check-updates"].isEnabled)

        let channel = controls["settings-update-channel"]
        XCTAssertEqual(channel.radioButtons["稳定版"].value as? Int, 1)
        let beta = channel.radioButtons["测试版"]
        XCTAssertTrue(beta.wait(for: \.isHittable, toEqual: true, timeout: 3))
        beta.click()
        XCTAssertEqual(channel.radioButtons["测试版"].value as? Int, 1)
        XCTAssertTrue(settings.links["settings-update-download"].waitForNonExistence(timeout: 3))
        let status = settings.staticTexts["settings-update-status"]
        XCTAssertEqual(status.value as? String ?? status.label, "尚未检查更新")
        XCTAssertTrue(settings.staticTexts.matching(NSPredicate(format: "value CONTAINS '预发布版'")).firstMatch.exists)
        XCTAssertEqual(settings.buttons["settings-check-updates"].label, "检查更新")
        check.click()
        XCTAssertTrue(install.wait(for: \.isEnabled, toEqual: true, timeout: 3))
    }

    @MainActor
    func testEventAlertSettingsSeparateIndicatorAndNotifications() throws {
        let suite = "EventAlertSettingsUITests-\(UUID())"
        let app = XCUIApplication(url: try applicationURL())
        defer {
            app.terminate()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        var preferences = holidayPreferences(activeRegionIDs: [])
        preferences["upcomingDisplayStyle"] = "compact"
        try launchApplication(app, environment: ["CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite], preferences: preferences)
        let settingsButton = app.buttons["calendar-popover-settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        settingsButton.click()

        let settings = app.windows["设置"]
        let controls = settings.descendants(matching: .any)
        let menuBar = controls["settings-menuBar"]
        XCTAssertTrue(menuBar.waitForExistence(timeout: 5))
        menuBar.click()
        let openAlerts = controls["settings-openEventAlerts"]
        XCTAssertTrue(openAlerts.waitForExistence(timeout: 5))
        openAlerts.click()

        let indicator = controls["settings-alert-indicator"]
        let emphasis = controls["settings-alert-emphasis"]
        let notifications = controls["settings-alert-notifications"]
        let notificationTime = controls["settings-alert-notification-time"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 5))
        XCTAssertTrue(emphasis.exists)
        XCTAssertTrue(notifications.exists)
        XCTAssertFalse(notificationTime.exists)
        attachScreenshot(of: settings, name: "event-alert-settings")

        indicator.click()
        XCTAssertTrue(emphasis.waitForNonExistence(timeout: 3))
        XCTAssertTrue(notifications.exists)
        XCTAssertFalse(notificationTime.exists)
        indicator.click()
        XCTAssertTrue(emphasis.waitForExistence(timeout: 3))
        settings.buttons["settings-back"].click()
        XCTAssertTrue(openAlerts.waitForExistence(timeout: 3))
        XCTAssertTrue(openAlerts.isHittable)
    }

    @MainActor
    func testPomodoroStartsPausesAndResumesWithoutCalendarSources() throws {
        let suite = "PomodoroUITests-\(UUID())"
        let app = XCUIApplication(url: try applicationURL())
        defer {
            app.terminate()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        var preferences = holidayPreferences(activeRegionIDs: [])
        preferences["compactPopover"] = true
        try launchApplication(app, environment: [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite,
            "CALENDAR_PRO_UI_TEST_NOW": "2027-02-03T01:00:00Z"
        ], initialZone: "Asia/Shanghai", preferences: preferences)

        let panel = app.windows["Calendar Pro"]
        let start = panel.buttons["pomodoro-start"]
        let pause = panel.buttons["pomodoro-pause"]
        let resume = panel.buttons["pomodoro-resume"]
        let settingsButton = panel.buttons["calendar-popover-settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        XCTAssertFalse(start.exists)
        settingsButton.click()
        let settings = app.windows["设置"]
        let section = settings.buttons["settings-pomodoro"]
        XCTAssertTrue(section.waitForExistence(timeout: 5))
        section.click()
        let toggle = settings.descendants(matching: .any)["settings-pomodoro-enabled"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.click()
        settings.buttons[XCUIIdentifierCloseWindow].click()
        XCTAssertTrue(settings.waitForNonExistence(timeout: 3))

        XCTAssertTrue(start.waitForExistence(timeout: 5))
        let stats = panel.buttons["pomodoro-statistics-toggle"]
        XCTAssertTrue(stats.waitForExistence(timeout: 3), panel.debugDescription)
        stats.click()
        let statistics = app.descendants(matching: .any)["pomodoro-statistics-panel"]
        XCTAssertTrue(statistics.waitForExistence(timeout: 3))
        stats.click()
        XCTAssertTrue(statistics.waitForNonExistence(timeout: 3))
        let duration = panel.buttons["pomodoro-duration"]
        XCTAssertTrue(duration.waitForExistence(timeout: 3))
        duration.click()
        let preset = app.buttons["pomodoro-duration-15"]
        XCTAssertTrue(preset.waitForExistence(timeout: 3))
        preset.click()
        XCTAssertTrue(preset.waitForNonExistence(timeout: 3))
        XCTAssertTrue(start.label.contains("15"), start.label)
        start.click()
        XCTAssertTrue(pause.waitForExistence(timeout: 3))
        XCTAssertFalse(start.exists)
        pause.click()
        XCTAssertTrue(resume.waitForExistence(timeout: 3))
        XCTAssertFalse(pause.exists)
        resume.click()
        XCTAssertTrue(pause.waitForExistence(timeout: 3))
        XCTAssertFalse(resume.exists)
    }

    @MainActor
    func testReminderListSettingOnlyChangesFooterEntry() throws {
        let suite = "ReminderListSettingsUITests-\(UUID())"
        let app = XCUIApplication(url: try applicationURL())
        defer {
            app.terminate()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        var preferences = holidayPreferences(activeRegionIDs: [])
        preferences["showEvents"] = true
        preferences["showReminders"] = true
        preferences["enabledReminderCalendarIDs"] = ["ui-test-unavailable-list"]
        preferences["boardEnabledReminderCalendarIDs"] = ["ui-test-unavailable-list"]
        try launchApplication(app, environment: ["CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite], preferences: preferences)

        let panel = app.windows["Calendar Pro"]
        let entry = panel.buttons["calendar-popover-reminders-list-button"]
        let day = panel.descendants(matching: .any)["calendar-popover-day-events"]
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        XCTAssertFalse(entry.exists)
        panel.buttons["calendar-popover-settings"].click()
        let settings = app.windows["设置"]
        let section = settings.descendants(matching: .any)["settings-reminders"]
        XCTAssertTrue(section.waitForExistence(timeout: 5))
        section.click()
        let toggle = settings.descendants(matching: .any)["settings-showRemindersBoard"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.click()
        XCTAssertTrue(entry.waitForExistence(timeout: 3))
        XCTAssertTrue(day.exists)
        toggle.click()
        XCTAssertTrue(entry.waitForNonExistence(timeout: 3))
        XCTAssertTrue(day.exists)
    }

    @MainActor
    func testTimeZonePickerUpdatesOpenCalendarAndPersistsSelection() throws {
        let suiteName = "CalendarPopoverTimeZonePickerUITests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            terminateExistingInstances()
            defaults.removePersistentDomain(forName: suiteName)
        }
        let environment = [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suiteName,
            "CALENDAR_PRO_UI_TEST_NOW": "2027-01-01T04:30:00Z"
        ]
        let app = XCUIApplication(url: try applicationURL())
        try launchApplication(app, environment: environment, initialZone: "Pacific/Honolulu")
        let year = app.buttons["calendar-popover-year"]
        XCTAssertTrue(year.waitForExistence(timeout: 5))
        XCTAssertTrue(year.label.contains("2026"), year.debugDescription)

        app.buttons["calendar-popover-settings"].click()
        let picker = app.buttons["timeZonePicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        attachScreenshot(app, name: "time-zone-settings")
        picker.click()
        let search = app.textFields["timeZoneSearch"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        // Use a visible UTC zone. Synthesized text can switch macOS input sources
        // and dismiss this transient picker before the selection click.
        let option = app.buttons["timeZoneOption-Africa/Abidjan"]
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        option.click()

        let yearUpdated = expectation(for: NSPredicate(format: "label CONTAINS %@", "2027"), evaluatedWith: year)
        wait(for: [yearUpdated], timeout: 5)
        app.terminate()
        try launchApplication(app, environment: environment)
        XCTAssertTrue(year.waitForExistence(timeout: 5))
        XCTAssertTrue(year.label.contains("2027"), year.debugDescription)
    }

    @MainActor
    func testPanelPresetsImmediatelyHideAndRestoreTheSchedule() throws {
        let suiteName = "CalendarPanelPresetUITests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            terminateExistingInstances()
            defaults.removePersistentDomain(forName: suiteName)
        }
        let app = XCUIApplication(url: try applicationURL())
        try launchApplication(app, environment: ["CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suiteName])
        let schedule = app.descendants(matching: .any)["calendar-popover-day-events"]
        XCTAssertTrue(schedule.waitForExistence(timeout: 5))
        app.buttons["calendar-popover-settings"].click()
        let panel = app.windows["设置"].buttons["settings-panel"]
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        panel.click()
        let minimal = app.buttons["panel-preset-minimal"]
        XCTAssertTrue(minimal.waitForExistence(timeout: 5))
        XCTAssertTrue(minimal.isHittable, minimal.debugDescription)
        minimal.click()
        let apply = app.buttons["panel-apply-preset"]
        XCTAssertTrue(apply.waitForExistence(timeout: 3))
        XCTAssertTrue(schedule.exists)
        apply.click()
        XCTAssertTrue(schedule.waitForNonExistence(timeout: 3), minimal.debugDescription)
        XCTAssertFalse(app.buttons["calendar-search"].exists)
        app.buttons["panel-undo-preset"].click()
        XCTAssertTrue(schedule.waitForExistence(timeout: 3))
        minimal.click()
        apply.click()
        XCTAssertTrue(schedule.waitForNonExistence(timeout: 3))
        app.buttons["panel-preset-office"].click()
        apply.click()
        XCTAssertTrue(schedule.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["calendar-search"].exists)
    }

    @MainActor
    func testWeatherCalendarAndForecastShareSelection() throws {
        let suite = "WeatherCalendarUITests-\(UUID())"
        let app = XCUIApplication(url: try applicationURL())
        defer {
            app.terminate()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        var preferences = holidayPreferences(activeRegionIDs: ["mainland-cn"])
        preferences["showWeather"] = true
        preferences["compactPopover"] = true
        try launchApplication(app, environment: [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite,
            "CALENDAR_PRO_UI_TEST_NOW": "2026-12-26T04:00:00Z",
            "CALENDAR_PRO_UI_TEST_WEATHER": "1"
        ], initialZone: "Asia/Shanghai", preferences: preferences)

        let panel = app.windows["Calendar Pro"]
        let elements = panel.descendants(matching: .any)
        let summary = elements["calendar-popover-selected-date-summary"]
        let toggle = panel.buttons["calendar-weather-toggle"]
        let strip = panel.buttons["calendar-weather-strip"]
        let rainDay = elements["calendar-day-2026-12-29"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        XCTAssertTrue(strip.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertLessThanOrEqual(strip.frame.height, 36)
        XCTAssertTrue(strip.label.contains("现在") && strip.label.contains("11°"), strip.label)
        XCTAssertFalse(toggle.isSelected)
        XCTAssertFalse(try dayText("2026-12-29", in: app).contains("17°–21°"))
        toggle.click()
        XCTAssertTrue(toggle.wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertTrue(try dayText("2026-12-29", in: app).contains("17°–21°"))
        attachScreenshot(of: panel, name: "weather-calendar-today")

        strip.click()
        let rainRow = app.buttons["weather-forecast-2026-12-29"]
        XCTAssertTrue(rainRow.waitForExistence(timeout: 5))
        rainDay.click()
        XCTAssertTrue(rainRow.wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertTrue(summary.label.contains("12月29日"), summary.label)
        XCTAssertTrue(strip.label.contains("小雨") && strip.label.contains("17°–21°"), strip.label)
        XCTAssertFalse(strip.label.contains("现在"), strip.label)
        let detail = app.dialogs.containing(.button, identifier: "weather-detail-close").firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 3))
        attachScreenshot(of: detail, name: "weather-forecast-selection")
        attachScreenshot(of: panel, name: "weather-calendar-compact")

        app.buttons["weather-forecast-2027-01-01"].click()
        // January 1 is already visible in December's last week.
        let january15 = elements["calendar-day-2027-01-15"]
        XCTAssertTrue(january15.waitForExistence(timeout: 3))
        let newYear = elements["calendar-day-2027-01-01"]
        XCTAssertTrue(newYear.isSelected)
        XCTAssertTrue(summary.label.contains("1月1日"), summary.label)
        XCTAssertTrue(strip.label.contains("10°–18°"), strip.label)
        app.buttons["weather-detail-close"].click()
        XCTAssertTrue(detail.waitForNonExistence(timeout: 3))
        XCTAssertTrue(newYear.isSelected)

        january15.click()
        XCTAssertTrue(january15.wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertTrue(strip.label.contains("暂无当日预报"), strip.label)
        XCTAssertFalse(strip.label.contains("°"), strip.label)
        XCTAssertTrue(strip.isEnabled)
    }

    @MainActor
    func testWeatherProviderPickerListsEveryProvider() throws {
        let suiteName = "CalendarPopoverWeatherProviderUITests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            terminateExistingInstances()
            defaults.removePersistentDomain(forName: suiteName)
        }
        let preferences: [String: Any] = [
            "tokens": [],
            "separator": " ",
            "showLunarInMenuBar": true,
            "activeRegionIDs": ["mainland-cn"],
            "enabledHolidayIDs": [],
            "weekStart": "monday",
            "showEvents": true,
            "enabledCalendarIDs": [],
            "showReminders": true,
            "enabledReminderCalendarIDs": [],
            "showWeather": true,
            "weatherProvider": "openMeteo",
            "locationMode": "manual",
            "manualLocation": [
                "latitude": 31.2304,
                "longitude": 121.4737,
                "name": "Shanghai",
                "country": "China",
                "admin1": "Shanghai"
            ]
        ]

        let app = XCUIApplication(url: try applicationURL())
        try launchApplication(app, environment: ["CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suiteName], preferences: preferences)
        let settingsButton = app.buttons["calendar-popover-settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        // Weather can change the panel height between locating and clicking its footer.
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.buttons["settings-weather"].click()
        let picker = settings.popUpButtons["weatherProviderPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.click()

        for provider in ["Open-Meteo", "和风天气", "wttr.in", "7Timer"] {
            XCTAssertTrue(app.menuItems[provider].waitForExistence(timeout: 2), "Missing \(provider)")
        }
        attachScreenshot(app, name: "weather-provider-picker")
    }

    @MainActor
    func testPopoverUsesConfiguredAppTimeZoneAcrossYearBoundary() throws {
        let suiteName = "CalendarPopoverTimeZoneUITests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            terminateExistingInstances()
            defaults.removePersistentDomain(forName: suiteName)
        }
        let environment = [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suiteName,
            "CALENDAR_PRO_UI_TEST_NOW": "2026-12-31T12:30:00Z"
        ]
        let app = XCUIApplication(url: try applicationURL())
        try launchApplication(app, environment: environment, initialZone: "Pacific/Kiritimati")
        let year = app.buttons["calendar-popover-year"]
        XCTAssertTrue(year.waitForExistence(timeout: 5))
        XCTAssertTrue(year.label.contains("2027"), year.debugDescription)
        attachScreenshot(app, name: "time-zone-kiritimati-new-year")

        app.terminate()
        try launchApplication(app, environment: environment, initialZone: "Pacific/Honolulu")
        XCTAssertTrue(year.waitForExistence(timeout: 5))
        XCTAssertTrue(year.label.contains("2026"), year.debugDescription)
        attachScreenshot(app, name: "time-zone-honolulu-previous-year")
    }

    @MainActor
    func testPopoverRendersMonthNavigation() throws {
        let app = try launchHolidayCalendar(regions: [], on: "2027-01-15")
        defer { app.terminate() }

        XCTAssertTrue(app.buttons["previous-month-button"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["next-month-button"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["calendar-popover-selected-date-summary"].exists)
    }

    @MainActor
    func testThemeStyleUpdatesOpenCalendarAndSurvivesRelaunch() throws {
        let suite = "ThemeStyleUITests-\(UUID())"
        let environment = [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suite,
            "CALENDAR_PRO_UI_TEST_NOW": "2026-12-25T04:00:00Z"
        ]
        var preferences = holidayPreferences(activeRegionIDs: ["mainland-cn"])
        preferences["compactPopover"] = true
        preferences["showRemindersBoard"] = true
        preferences["boardEnabledReminderCalendarIDs"] = ["ui-test-unavailable-list"]
        let app = XCUIApplication(url: try applicationURL())
        defer {
            app.terminate()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        try launchApplication(app, environment: environment, initialZone: "Asia/Shanghai", preferences: preferences)

        let panel = app.windows["Calendar Pro"]
        let settings = app.windows["设置"]
        let theme = settings.descendants(matching: .any)["settings-calendar"]
        let classic = settings.buttons["settings-theme-classic"]
        let glass = settings.buttons["settings-theme-liquidGlass"]
        let summary = panel.descendants(matching: .any)["calendar-popover-selected-date-summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        panel.descendants(matching: .any)["calendar-day-2026-12-24"].click()
        let selection = summary.label
        panel.buttons["calendar-popover-settings"].click()
        XCTAssertTrue(theme.waitForExistence(timeout: 5))
        theme.click()
        XCTAssertTrue(classic.waitForExistence(timeout: 5))
        XCTAssertTrue(classic.isSelected)
        XCTAssertTrue(glass.exists)
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            XCTAssertTrue(glass.isEnabled)
            glass.click()
            XCTAssertTrue(glass.isSelected)
            XCTAssertFalse(classic.isSelected)
            XCTAssertTrue(settings.descendants(matching: .any)["settings-calendarPreview"].exists)
            settings.buttons[XCUIIdentifierCloseWindow].click()
            XCTAssertEqual(summary.label, selection)
            XCTAssertEqual(panel.frame.width, 340, accuracy: 1)
            panel.buttons["calendar-popover-reminders-list-button"].click()
            let close = app.buttons["reminders-board-close"]
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            XCTAssertFalse(panel.buttons["reminders-board-close"].exists)
            close.click()
            XCTAssertTrue(close.waitForNonExistence(timeout: 3))
            XCTAssertEqual(summary.label, selection)

            app.terminate()
            try launchApplication(app, environment: environment, initialZone: "Asia/Shanghai", preferences: preferences)
            XCTAssertTrue(summary.waitForExistence(timeout: 5))
            panel.buttons["next-month-button"].click()
            let january = panel.descendants(matching: .any)["calendar-day-2027-01-15"]
            XCTAssertTrue(january.waitForExistence(timeout: 5))
            panel.buttons["reset-to-today-button"].click()
            XCTAssertTrue(panel.descendants(matching: .any)["calendar-day-2026-12-25"].waitForExistence(timeout: 5))
            panel.buttons["calendar-search"].click()
            XCTAssertTrue(panel.textFields["calendar-search-title"].waitForExistence(timeout: 5))
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(summary.waitForExistence(timeout: 5))
            app.typeKey(",", modifierFlags: .command)
            XCTAssertTrue(theme.waitForExistence(timeout: 5))
            theme.click()
            XCTAssertTrue(glass.waitForExistence(timeout: 5))
            XCTAssertTrue(glass.isSelected)
            classic.click()
            XCTAssertTrue(classic.isSelected)
            return
        }
        #endif
        XCTAssertFalse(glass.isEnabled)
    }

    @MainActor
    func testCalendarDisplayAndWeekNavigation() throws {
        let suiteName = "CalendarDisplayUITests-\(UUID().uuidString)"
        defer {
            terminateExistingInstances()
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
        let app = XCUIApplication(url: try applicationURL())
        try launchApplication(app, environment: [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suiteName,
            "CALENDAR_PRO_UI_TEST_NOW": "2027-02-03T04:00:00Z"
        ], initialZone: "Asia/Shanghai", preferences: holidayPreferences(activeRegionIDs: ["mainland-cn"]))
        let panel = app.windows["Calendar Pro"]
        let summary = panel.descendants(matching: .any)["calendar-popover-selected-date-summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertEqual(panel.frame.width, 360, accuracy: 1)
        XCTAssertFalse(panel.buttons["calendar-day-marker-counts-toggle"].exists)
        let march = panel.descendants(matching: .any)["calendar-day-2027-03-01"]
        XCTAssertFalse(march.exists)
        let original = summary.label
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertNotEqual(summary.label, original)
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertEqual(summary.label, original)
        app.typeKey(.rightArrow, modifierFlags: .command)
        XCTAssertTrue(march.waitForExistence(timeout: 3))
        app.typeKey(.leftArrow, modifierFlags: .command)
        XCTAssertFalse(march.exists)
        XCTAssertEqual(summary.label, original)
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertNotEqual(summary.label, original, summary.debugDescription)
        app.typeKey(.upArrow, modifierFlags: [])
        XCTAssertEqual(summary.label, original)
        panel.descendants(matching: .any)["calendar-day-2027-02-14"].click()
        XCTAssertNotEqual(summary.label, original)
        attachScreenshot(app, name: "calendar-adjusted-workday")
        app.typeKey("t", modifierFlags: .command)
        XCTAssertEqual(summary.label, original)
        app.buttons["calendar-popover-settings"].click()
        let settings = app.windows["设置"]
        let calendar = settings.descendants(matching: .any)["settings-calendar"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 5))
        calendar.click()
        let fixed = settings.descendants(matching: .any)["settings-fixedSixWeeks"]
        XCTAssertTrue(fixed.waitForExistence(timeout: 5))
        let markers = settings.descendants(matching: .any)["settings-showDayMarkers"]
        let sample = settings.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND value CONTAINS %@ AND value CONTAINS %@",
            "calendar-day-", "日程：10", "未完成提醒：7"
        )).firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 3))
        markers.click()
        XCTAssertTrue(sample.waitForNonExistence(timeout: 3))
        markers.click()
        XCTAssertTrue(sample.waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(settings.frame.height, 520)
        XCTAssertGreaterThanOrEqual(settings.frame.width, 760)
        fixed.click()
        XCTAssertTrue(march.waitForExistence(timeout: 3))
        let width = settings.descendants(matching: .any)["settings-compactPopover"]
        XCTAssertTrue(width.waitForExistence(timeout: 3))
        width.radioButtons.element(boundBy: 1).click()
        XCTAssertEqual(panel.frame.width, 340, accuracy: 1)
        attachScreenshot(app, name: "calendar-display-settings")
    }

    @MainActor
    func testClippedHolidaySummaryJumpsToMayWorkdayAndHolidayStart() throws {
        let suiteName = "CalendarHolidaySummaryUITests-\(UUID().uuidString)"
        defer {
            terminateExistingInstances()
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
        let app = XCUIApplication(url: try applicationURL())
        var preferences = holidayPreferences(activeRegionIDs: ["mainland-cn"])
        preferences["fixedSixWeeks"] = false
        try launchApplication(app, environment: [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suiteName,
            "CALENDAR_PRO_UI_TEST_NOW": "2026-04-09T04:00:00Z"
        ], initialZone: "Asia/Shanghai", preferences: preferences)

        let workday = app.buttons["calendar-holiday-workday-2026-05-09"]
        let start = app.buttons["calendar-holiday-start-2026-05-01"]
        let mayNinth = app.descendants(matching: .any)["calendar-day-2026-05-09"]
        let selection = app.descendants(matching: .any)["calendar-popover-selected-date-summary"]
        XCTAssertTrue(workday.waitForExistence(timeout: 5))
        XCTAssertTrue(start.exists)
        XCTAssertFalse(mayNinth.exists)

        workday.click()
        XCTAssertTrue(mayNinth.waitForExistence(timeout: 5))
        XCTAssertTrue(selection.label.contains("5月9日"), selection.label)
        XCTAssertFalse(workday.exists)
        XCTAssertFalse(start.exists)

        app.buttons["reset-to-today-button"].click()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.click()
        XCTAssertTrue(mayNinth.waitForExistence(timeout: 5))
        XCTAssertTrue(selection.label.contains("5月1日"), selection.label)
        XCTAssertFalse(start.exists)
    }

    @MainActor
    func testPublished2027HolidayScheduleAppearsInCalendar() throws {
        let suiteName = "CalendarPopover2027HolidayUITests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            terminateExistingInstances()
            defaults.removePersistentDomain(forName: suiteName)
        }
        let environment = [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suiteName,
            "CALENDAR_PRO_UI_TEST_NOW": "2027-02-10T12:00:00Z"
        ]
        let app = XCUIApplication(url: try applicationURL())
        try launchApplication(app, environment: environment)

        let springFestival = try dayText("2027-02-06", in: app)
        XCTAssertTrue(springFestival.contains("春节"))
        XCTAssertTrue(springFestival.contains("休"))

        let adjustmentWorkday = try dayText("2027-02-14", in: app)
        XCTAssertTrue(adjustmentWorkday.contains("班"))
        attachScreenshot(app, name: "holiday-schedule-2027")
    }

    @MainActor
    func testMainlandChristmasFestivalsAppearInGridAndSelectedDateSummary() throws {
        let suiteName = "CalendarPopoverChristmasUITests-\(UUID().uuidString)"
        let app = XCUIApplication(url: try applicationURL())
        defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }
        try launchApplication(app, environment: [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suiteName,
            "CALENDAR_PRO_UI_TEST_NOW": "2026-12-24T04:00:00Z"
        ], initialZone: "Asia/Shanghai", preferences: holidayPreferences(activeRegionIDs: ["mainland-cn"]))
        defer { app.terminate() }

        for (date, festival) in [("2026-12-24", "平安夜"), ("2026-12-25", "圣诞节")] {
            let text = try dayText(date, in: app)
            XCTAssertTrue(text.contains(festival), text)
            XCTAssertFalse(text.contains("休"), text)
            app.descendants(matching: .any)["calendar-day-\(date)"].click()
            let summary = app.descendants(matching: .any)["calendar-popover-selected-date-summary"]
            XCTAssertTrue(summary.waitForExistence(timeout: 5))
            XCTAssertTrue(summary.label.contains(festival), summary.label)
        }
        attachScreenshot(app, name: "mainland-christmas-festivals")
    }

    @MainActor
    func testUnitedKingdom2027ObservedHolidaysAppearInCalendar() throws {
        let app = try launchHolidayCalendar(regions: ["uk"], on: "2027-12-01")
        defer { app.terminate() }
        let christmas = try dayText("2027-12-27", in: app)
        XCTAssertTrue(christmas.contains("Christmas Day (Observed)"))
        XCTAssertTrue(christmas.contains("OFF"))
        let boxingDay = try dayText("2027-12-28", in: app)
        XCTAssertTrue(boxingDay.contains("Boxing Day (Observed)"))
        XCTAssertTrue(boxingDay.contains("OFF"))

        let actualChristmas = try dayText("2027-12-25", in: app)
        XCTAssertFalse(actualChristmas.contains("Christmas Day"))
        XCTAssertFalse(actualChristmas.contains("OFF"))
        let actualBoxingDay = try dayText("2027-12-26", in: app)
        XCTAssertFalse(actualBoxingDay.contains("Boxing Day"))
        XCTAssertFalse(actualBoxingDay.contains("OFF"))
        attachScreenshot(app, name: "uk-2027-observed-holidays")
    }

    @MainActor
    func testUnitedStates2027FederalHolidaysUseOriginalDates() throws {
        for (date, name, excludedDates) in [
            ("2027-06-19", "Juneteenth", [("2027-06-18", "Juneteenth")]),
            ("2027-07-04", "Independence Day", [("2027-07-05", "Independence Day")]),
            ("2027-12-25", "Christmas Day", [("2027-12-24", "Christmas Day"), ("2027-12-31", "New Year's Day")])
        ] {
            let app = try launchHolidayCalendar(regions: ["us"], on: date)
            defer { app.terminate() }
            let holiday = try dayText(date, in: app)
            XCTAssertTrue(holiday.contains(name), "\(date): \(holiday)")
            XCTAssertTrue(holiday.contains("OFF"), "\(date): \(holiday)")
            for (excludedDate, excludedName) in excludedDates {
                let text = try dayText(excludedDate, in: app)
                XCTAssertFalse(text.contains(excludedName), excludedDate)
                XCTAssertFalse(text.contains("OFF"), excludedDate)
            }
            attachScreenshot(app, name: "us-original-date-\(date)")
        }
    }

    @MainActor
    func testDayLayoutSyncsBetweenSettingsAndPopoverAndSurvivesRelaunch() throws {
        let suiteName = "CalendarDayLayoutUITests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let environment = [
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suiteName,
            "CALENDAR_PRO_UI_TEST_NOW": "2027-02-03T04:00:00Z"
        ]
        var preferences = holidayPreferences(activeRegionIDs: [])
        preferences["showEvents"] = true
        preferences["showUpcomingSection"] = true
        let app = XCUIApplication(url: try applicationURL())
        try launchApplication(app, environment: environment, preferences: preferences)
        defer { app.terminate() }

        let shortcut = app.buttons["calendar-day-layout"]
        let timeline = app.descendants(matching: .any)["calendar-popover-day-timeline-scroll"]
        XCTAssertTrue(shortcut.waitForExistence(timeout: 5))
        XCTAssertFalse(timeline.exists)

        let settings = app.windows["设置"]
        let events = settings.descendants(matching: .any)["settings-events"]
        let layout = settings.descendants(matching: .any)["settings-day-layout"]
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(events.waitForExistence(timeout: 5))
        events.click()
        XCTAssertTrue(layout.waitForExistence(timeout: 5))
        layout.radioButtons["时间轴"].click()
        XCTAssertTrue(timeline.waitForExistence(timeout: 5))
        attachScreenshot(app, name: "day-layout-settings")

        app.terminate()
        try launchApplication(app, environment: environment, preferences: preferences)
        XCTAssertTrue(timeline.waitForExistence(timeout: 5))
        attachScreenshot(app, name: "day-layout-timeline")
        let viewPicker = app.descendants(matching: .any)["calendar-popover-event-view-picker"]
        viewPicker.radioButtons.element(boundBy: 1).click()
        XCTAssertTrue(timeline.waitForNonExistence(timeout: 5))
        XCTAssertFalse(shortcut.exists)
        viewPicker.radioButtons.element(boundBy: 0).click()
        XCTAssertTrue(timeline.waitForExistence(timeout: 5))

        shortcut.click()
        XCTAssertTrue(timeline.waitForNonExistence(timeout: 5))
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(events.waitForExistence(timeout: 5))
        events.click()
        XCTAssertTrue(layout.waitForExistence(timeout: 5))
        XCTAssertEqual(layout.radioButtons["列表"].value as? Int, 1)
    }

    @MainActor
    func testEventViewSwitchShowsOneListAndRemembersSelection() throws {
        let suiteName = "CalendarPopoverUITests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            terminateExistingInstances()
            defaults.removePersistentDomain(forName: suiteName)
        }
        let preferences: [String: Any] = [
            "tokens": [["token": "date", "isEnabled": true, "order": 0, "style": "short"]],
            "separator": " ",
            "showLunarInMenuBar": false,
            "activeRegionIDs": [],
            "enabledHolidayIDs": [],
            "weekStart": "monday",
            "showEvents": true,
            "showCalendarEvents": false,
            "enabledCalendarIDs": [],
            "showReminders": false,
            "enabledReminderCalendarIDs": [],
            "showUpcomingSection": true,
            "upcomingIncludeReminders": false,
            "upcomingEnabledCalendarIDs": ["ui-test-unavailable-calendar"],
            "showRemindersBoard": false,
            "eventListMode": "day"
        ]
        let environment = ["CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": suiteName]
        let app = XCUIApplication(url: try applicationURL())
        try launchApplication(app, environment: environment, preferences: preferences)

        let picker = app.descendants(matching: .any)["calendar-popover-event-view-picker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["calendar-popover-day-events"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["calendar-popover-overview-events"].exists)
        attachScreenshot(app, name: "day-view")

        picker.radioButtons.element(boundBy: 1).click()
        XCTAssertTrue(app.descendants(matching: .any)["calendar-popover-overview-events"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["calendar-popover-day-events"].exists)
        XCTAssertFalse(app.buttons["calendar-popover-upcoming-toggle"].exists)
        attachScreenshot(app, name: "overview-view")

        app.terminate()
        try launchApplication(app, environment: environment)
        XCTAssertTrue(app.descendants(matching: .any)["calendar-popover-overview-events"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["calendar-popover-day-events"].exists)

        picker.radioButtons.element(boundBy: 0).click()
        XCTAssertTrue(app.descendants(matching: .any)["calendar-popover-day-events"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["calendar-popover-overview-events"].exists)
    }

    @MainActor
    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        attachScreenshot(of: app.windows.firstMatch, name: name)
    }

    @MainActor
    private func attachScreenshot(of element: XCUIElement, name: String) {
        let attachment = XCTAttachment(screenshot: element.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func launchApplication(
        _ app: XCUIApplication,
        environment: [String: String] = [:],
        appLanguage: String = "simplifiedChinese",
        systemLanguage: String? = nil,
        initialZone: String? = nil,
        preferences: [String: Any]? = nil
    ) throws {
        try checkIsolatedLaunch(at: applicationURL())
        app.launchArguments = ["-appLanguage", appLanguage]
        if let systemLanguage {
            app.launchArguments += ["-AppleLanguages", "(\"\(systemLanguage)\")"]
        }
        if let initialZone {
            app.launchArguments += ["-appTimeZoneIdentifier", initialZone]
        }
        if let preferences {
            let data = try JSONSerialization.data(withJSONObject: preferences)
            let hex = data.map { String(format: "%02x", $0) }.joined()
            app.launchArguments += ["-menuBarPreferences", "<\(hex)>"]
        }
        app.launchEnvironment = ["CALENDAR_PRO_UI_TEST_MODE": "popover-window"]
            .merging(environment) { _, override in override }
        app.launch()
    }
}
    
private extension CalendarPopoverUITests {
    @MainActor
    func launchHolidayCalendar(regions: [String], on date: String) throws -> XCUIApplication {
        let url = try applicationURL()
        try checkIsolatedLaunch(at: url)
        let app = XCUIApplication(url: url)
        let preferences = try JSONSerialization.data(withJSONObject: holidayPreferences(activeRegionIDs: regions))
        let hex = preferences.map { String(format: "%02x", $0) }.joined()
        app.launchArguments = ["-appLanguage", "english", "-menuBarPreferences", "<\(hex)>"]
        app.launchEnvironment = [
            "CALENDAR_PRO_UI_TEST_MODE": "popover-window",
            "CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE": "CalendarProHolidayUITests-\(UUID().uuidString)",
            "CALENDAR_PRO_UI_TEST_NOW": "\(date)T12:00:00Z"
        ]
        app.launch()
        return app
    }

    @MainActor
    func dayText(_ date: String, in app: XCUIApplication) throws -> String {
        let cell = app.descendants(matching: .any)["calendar-day-\(date)"]
        XCTAssertTrue(cell.waitForExistence(timeout: 5), date)
        let text = try XCTUnwrap(cell.value as? String, date)
        XCTAssertFalse(text.isEmpty, date)
        return text
    }

    func holidayPreferences(activeRegionIDs: [String]) -> [String: Any] {
        [
            "tokens": [],
            "separator": " ",
            "showLunarInMenuBar": false,
            "activeRegionIDs": activeRegionIDs,
            "enabledHolidayIDs": [],
            "weekStart": "monday",
            "showEvents": false,
            "showCalendarEvents": false,
            "enabledCalendarIDs": [],
            "showReminders": false,
            "enabledReminderCalendarIDs": [],
            "showAlmanac": false,
            "showWeather": false,
            "showUpcomingSection": false,
            "upcomingIncludeReminders": false,
            "showRemindersBoard": false
        ]
    }

    func checkIsolatedLaunch(at url: URL) throws {
        let id = try XCTUnwrap(Bundle(url: url)?.bundleIdentifier)
        let testURL = url.resolvingSymlinksInPath().standardizedFileURL
        let conflict = NSRunningApplication.runningApplications(withBundleIdentifier: id).contains {
            $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL != testURL
        }
        try XCTSkipIf(conflict, "Another CalendarPro instance is running. Use the isolated UI test command in README.")
    }

    func applicationURL() throws -> URL {
        let productsDirectory = Bundle.main.bundleURL.deletingLastPathComponent()
        let appURL = productsDirectory.appendingPathComponent("CalendarPro.app")
        guard FileManager.default.fileExists(atPath: appURL.path) else {
            throw NSError(
                domain: "CalendarPopoverUITests",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Missing app at \(appURL.path)"]
            )
        }
        return appURL
    }

    func terminateExistingInstances() {
        guard let testAppURL = try? applicationURL().resolvingSymlinksInPath().standardizedFileURL,
              let bundleIdentifier = Bundle(url: testAppURL)?.bundleIdentifier else { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).forEach { runningApplication in
            guard runningApplication.bundleURL?.resolvingSymlinksInPath().standardizedFileURL == testAppURL else { return }
            _ = runningApplication.terminate()
        }
    }
}
