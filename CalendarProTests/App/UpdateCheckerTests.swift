import Sparkle
import XCTest
@testable import CalendarPro

@MainActor
final class UpdateCheckerTests: XCTestCase {
    func testOnlyScheduledNoncriticalUpdatesUseQuietReminders() {
        XCTAssertFalse(MenuBarUpdateDriver.shouldPresent(userInitiated: false, critical: false))
        XCTAssertTrue(MenuBarUpdateDriver.shouldPresent(userInitiated: true, critical: false))
        XCTAssertTrue(MenuBarUpdateDriver.shouldPresent(userInitiated: false, critical: true))
    }

    func testDismissalDelaysTheBadgeAcrossReleasesButNotManualChecks() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var result = UpdateRecord(build: "03999", channel: .stable)
        result.found(version: "0.3.10", size: 42, automatic: true, at: now)
        XCTAssertTrue(result.unread)
        result.respond(.dismiss, version: "0.3.10", at: now)
        XCTAssertFalse(result.unread)
        result.found(version: "0.3.11", size: 44, automatic: true, at: now.addingTimeInterval(3600))
        XCTAssertFalse(result.unread)
        XCTAssertEqual(result.status, .available(version: "0.3.11", size: 44))
        result.found(version: "0.3.11", size: 44, automatic: true, at: now.addingTimeInterval(86_400))
        XCTAssertTrue(result.unread)
        result.found(version: "0.3.11", size: 44, automatic: false, at: now.addingTimeInterval(86_500))
        XCTAssertFalse(result.unread)
    }

    func testScheduledCheckDoesNotMisreportSkippedVersionAsLatest() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var result = UpdateRecord(build: "03999", channel: .stable)
        result.respond(.skip, version: "0.3.10", at: now)
        result.noUpdate(compatible: true, automatic: true, at: now)
        XCTAssertEqual(result.status, .skipped(version: "0.3.10"))
        XCTAssertFalse(result.unread)
        result.found(version: "0.4.0", size: 10, automatic: true, at: now)
        XCTAssertTrue(result.unread)
        XCTAssertEqual(result.status, .available(version: "0.4.0", size: 10))
    }

    func testSwitchingFeedsInvalidatesOldResultAndChangesDownloadDestination() {
        let defaults = makeIsolatedUserDefaults(name: #function)
        let checker = UpdateChecker(userDefaults: defaults, build: "03999")
        checker.configureForUITests(environment: ["CALENDAR_PRO_UI_TEST_UPDATE_SCENARIO": "available"])
        XCTAssertTrue(checker.hasUnreadUpdate)
        XCTAssertEqual(checker.releasePageURL.lastPathComponent, "latest")
        let restored = UpdateChecker(userDefaults: defaults, build: "03999")
        XCTAssertEqual(restored.status, checker.status)
        XCTAssertEqual(restored.lastSuccessfulCheck, checker.lastSuccessfulCheck)
        XCTAssertTrue(restored.hasUnreadUpdate)
        XCTAssertEqual(UpdateChecker(userDefaults: defaults, build: "4000").status, .idle)
        restored.selectedUpdateChannel = .beta
        XCTAssertEqual(restored.releasePageURL.lastPathComponent, "releases")
        XCTAssertEqual(restored.status, .idle)
        XCTAssertFalse(restored.hasUnreadUpdate)
        XCTAssertNil(restored.lastSuccessfulCheck)
        XCTAssertEqual(UpdateChecker.selectedUpdateChannel(userDefaults: defaults), .beta)
    }

    func testDisablingAutomaticChecksAlsoDisablesDownloadsAndAllowsManualChecks() {
        let defaults = makeIsolatedUserDefaults(name: #function)
        let checker = UpdateChecker(userDefaults: defaults)
        XCTAssertTrue(checker.automaticallyChecksForUpdates)
        XCTAssertFalse(checker.automaticallyDownloadsUpdates)
        checker.automaticallyDownloadsUpdates = true
        checker.automaticallyChecksForUpdates = false
        checker.automaticallyDownloadsUpdates = true
        XCTAssertFalse(checker.automaticallyDownloadsUpdates)
        XCTAssertFalse(UpdateChecker(userDefaults: defaults).automaticallyChecksForUpdates)
        XCTAssertTrue(checker.canCheckForUpdates)
        checker.automaticallyChecksForUpdates = true
        XCTAssertFalse(checker.automaticallyDownloadsUpdates)
    }

    func testQueuedBackgroundCheckHonorsOptOutAfterChannelChange() throws {
        let checker = UpdateChecker(userDefaults: makeIsolatedUserDefaults(name: #function))
        let sparkle = makeUpdater(checker)
        checker.selectedUpdateChannel = .beta
        checker.automaticallyChecksForUpdates = false
        XCTAssertThrowsError(try checker.updater(sparkle, mayPerform: .updatesInBackground)) { error in
            XCTAssertEqual((error as? URLError)?.code, .cancelled)
        }
        XCTAssertEqual(checker.status, .idle)
        XCTAssertTrue(checker.canCheckForUpdates)
        try checker.updater(sparkle, mayPerform: .updates)
        XCTAssertEqual(checker.status, .checking)
    }

    func testPostponedRestartHoldsChannelUntilPendingInstallationIsResolved() throws {
        let defaults = makeIsolatedUserDefaults(name: #function)
        let checker = UpdateChecker(userDefaults: defaults)
        let sparkle = makeUpdater(checker)
        checker.canRelaunch = { false }
        XCTAssertFalse(checker.approveRelaunch())
        checker.updater(sparkle, didFinishUpdateCycleFor: .updates, error: nil)
        XCTAssertEqual(checker.status, .postponed)
        XCTAssertFalse(checker.canChangeChannel)
        checker.selectedUpdateChannel = .beta
        XCTAssertEqual(checker.selectedUpdateChannel, .stable)
        XCTAssertTrue(checker.canCheckForUpdates)
        checker.canRelaunch = { true }
        XCTAssertTrue(checker.updaterShouldRelaunchApplication(sparkle))
        XCTAssertTrue(UpdateChecker(userDefaults: defaults).canChangeChannel)
    }

    func testSparkleCheckCannotSwitchFeedAndFailureKeepsPreviousSuccessTime() throws {
        let defaults = makeIsolatedUserDefaults(name: #function)
        let checker = UpdateChecker(userDefaults: defaults)
        let sparkle = makeUpdater(checker)
        try checker.updater(sparkle, mayPerform: .updates)
        XCTAssertEqual(checker.status, .checking)
        XCTAssertFalse(checker.canCheckForUpdates)
        checker.selectedUpdateChannel = .beta
        XCTAssertEqual(checker.selectedUpdateChannel, .stable)
        checker.updater(sparkle, didFinishUpdateCycleFor: .updates, error: noUpdate(.onLatestVersion))
        let date = try XCTUnwrap(checker.lastSuccessfulCheck)
        XCTAssertEqual(checker.status, .upToDate)
        try checker.updater(sparkle, mayPerform: .updatesInBackground)
        checker.updater(sparkle, didFinishUpdateCycleFor: .updatesInBackground, error: URLError(.notConnectedToInternet))
        XCTAssertEqual(checker.status, .failed)
        XCTAssertEqual(checker.lastSuccessfulCheck, date)
        XCTAssertTrue(checker.canCheckForUpdates)
        XCTAssertTrue(checker.canChangeChannel)
        try checker.updater(sparkle, mayPerform: .updates)
        checker.updater(sparkle, didFinishUpdateCycleFor: .updates, error: noUpdate(.systemIsTooOld))
        XCTAssertEqual(checker.status, .unavailable)
    }

    func testCancellationAndDownloadFailureAreNotSuccessfulChecks() throws {
        let checker = UpdateChecker(userDefaults: makeIsolatedUserDefaults(name: #function))
        let sparkle = makeUpdater(checker)
        for error in [nil, URLError(.cancelled) as Error?, NSError(
            domain: SUSparkleErrorDomain, code: Int(SUError.installationCanceledError.rawValue)
        )] {
            try checker.updater(sparkle, mayPerform: .updates)
            checker.updater(sparkle, didFinishUpdateCycleFor: .updates, error: error)
            XCTAssertEqual(checker.status, .idle)
            XCTAssertNil(checker.lastSuccessfulCheck)
        }
        checker.updater(sparkle, didFinishUpdateCycleFor: .updates, error: NSError(
            domain: SUSparkleErrorDomain, code: Int(SUError.downloadError.rawValue)
        ))
        XCTAssertEqual(checker.status, .installFailed)
        XCTAssertTrue(checker.canCheckForUpdates)
        XCTAssertNil(checker.lastSuccessfulCheck)
    }

    // No updater is started here. Delegate tests must not access the network or install an update.
    private func makeUpdater(_ checker: UpdateChecker) -> SPUUpdater {
        SPUUpdater(hostBundle: .main, applicationBundle: .main,
                   userDriver: MenuBarUpdateDriver(hostBundle: .main, delegate: checker), delegate: checker)
    }

    private func noUpdate(_ reason: SPUNoUpdateFoundReason) -> NSError {
        NSError(domain: SUSparkleErrorDomain, code: Int(SUError.noUpdateError.rawValue),
                userInfo: [SPUNoUpdateFoundReasonKey: NSNumber(value: reason.rawValue)])
    }

    func testSelectedUpdateChannelDefaultsToStableForStableVersion() {
        let userDefaults = makeIsolatedUserDefaults(name: #function)

        XCTAssertEqual(
            UpdateChecker.selectedUpdateChannel(userDefaults: userDefaults, bundleVersion: "0.1.0"),
            .stable
        )
    }

    func testSelectedUpdateChannelDefaultsToStableForBetaVersion() {
        let userDefaults = makeIsolatedUserDefaults(name: #function)

        XCTAssertEqual(
            UpdateChecker.selectedUpdateChannel(userDefaults: userDefaults, bundleVersion: "0.1.1-beta.1"),
            .stable
        )
    }

    func testSelectedUpdateChannelPrefersStoredStableOverride() {
        let userDefaults = makeIsolatedUserDefaults(name: #function)
        userDefaults.set(UpdateChannel.stable.rawValue, forKey: UpdateChecker.updateChannelDefaultsKey)

        XCTAssertEqual(
            UpdateChecker.selectedUpdateChannel(userDefaults: userDefaults, bundleVersion: "0.1.1-beta.1"),
            .stable
        )
    }

    func testSelectedUpdateChannelPrefersStoredBetaOverride() {
        let userDefaults = makeIsolatedUserDefaults(name: #function)
        userDefaults.set(UpdateChannel.beta.rawValue, forKey: UpdateChecker.updateChannelDefaultsKey)

        XCTAssertEqual(
            UpdateChecker.selectedUpdateChannel(userDefaults: userDefaults, bundleVersion: "0.1.0"),
            .beta
        )
    }

    func testAppcastFeedURLStringUsesStableChannelForStableVersion() {
        XCTAssertEqual(
            UpdateChecker.appcastFeedURLString(forVersion: "0.1.0"),
            UpdateChecker.stableFeedURLString
        )
    }

    func testAppcastFeedURLStringUsesBetaChannelForBetaVersion() {
        XCTAssertEqual(
            UpdateChecker.appcastFeedURLString(forVersion: "0.1.1-beta.1"),
            UpdateChecker.betaFeedURLString
        )
    }

    func testAppcastFeedURLStringUsesBetaChannelForReleaseCandidateVersion() {
        XCTAssertEqual(
            UpdateChecker.appcastFeedURLString(forVersion: "0.1.1-rc.2"),
            UpdateChecker.betaFeedURLString
        )
    }

    private func makeIsolatedUserDefaults(name: String) -> UserDefaults {
        let userDefaults = UserDefaults(suiteName: name)!
        userDefaults.removePersistentDomain(forName: name)
        return userDefaults
    }
}
