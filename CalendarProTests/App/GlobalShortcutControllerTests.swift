import XCTest
@testable import CalendarPro

@MainActor
final class GlobalShortcutControllerTests: XCTestCase {
    private final class Token {}

    func testNewInstallationLeavesAllShortcutsUnregistered() {
        let suite = "GlobalShortcuts.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = GlobalShortcutController(userDefaults: defaults) { _, _ in
            XCTFail("Unexpected global key registration")
            return nil
        }
        controller.start()
        XCTAssertTrue(controller.shortcuts.isEmpty)
        let ids = GlobalShortcut.choices.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertFalse(ids.contains(0))
    }

    func testRegistrationRoutesActionsAndReleasesTokensWhenDisabledOrStopped() {
        let suite = "GlobalShortcuts.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        weak var token: Token?
        var callback: (@MainActor () -> Void)?
        let controller = GlobalShortcutController(userDefaults: defaults) { _, perform in
            let registration = Token()
            token = registration
            callback = perform
            return registration
        }
        var actions: [GlobalShortcutAction] = []
        controller.onAction = { actions.append($0) }
        controller.start()
        let shortcut = GlobalShortcut.choices[0]
        for action in GlobalShortcutAction.allCases {
            controller.setShortcut(shortcut, for: action)
            XCTAssertNotNil(token)
            callback?()
            controller.setShortcut(nil, for: action)
            XCTAssertNil(token)
        }
        XCTAssertEqual(actions, GlobalShortcutAction.allCases)
        controller.setShortcut(shortcut, for: .newEvent)
        controller.stop()
        XCTAssertNil(token)
        let restored = GlobalShortcutController(userDefaults: defaults) { _, _ in Token() }
        XCTAssertEqual(restored.shortcuts, [.newEvent: shortcut])
    }

    func testConflictsPreserveExistingShortcutAndAllowRetry() {
        let suite = "GlobalShortcuts.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = GlobalShortcut.choices[0]
        let second = GlobalShortcut.choices[1]
        weak var firstToken: Token?
        let controller = GlobalShortcutController(userDefaults: defaults) { shortcut, _ in
            guard shortcut == first else { return nil }
            let token = Token()
            firstToken = token
            return token
        }
        controller.start()
        controller.setShortcut(first, for: .newReminder)
        controller.setShortcut(first, for: .togglePopover)
        XCTAssertNil(controller.shortcuts[.togglePopover])
        XCTAssertEqual(controller.unavailable[.togglePopover], first)
        controller.setShortcut(second, for: .newReminder)
        XCTAssertEqual(controller.unavailable[.newReminder], second)
        XCTAssertEqual(controller.shortcuts[.newReminder], first)
        XCTAssertNotNil(firstToken)
        controller.stop()

        var isAvailable = false
        let restored = GlobalShortcutController(userDefaults: defaults) { _, _ in isAvailable ? Token() : nil }
        restored.start()
        XCTAssertEqual(restored.unavailable, [.newReminder: first])
        isAvailable = true
        restored.setShortcut(first, for: .newReminder)
        XCTAssertTrue(restored.unavailable.isEmpty)
        XCTAssertEqual(restored.shortcuts, [.newReminder: first])
    }
}
