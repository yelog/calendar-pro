import AppKit
import Combine
import Sparkle

enum UpdateChannel: String, CaseIterable, Codable {
    case stable
    case beta

    var title: String {
        switch self {
        case .stable: L("Stable")
        case .beta: L("Beta")
        }
    }
}

enum UpdateStatus: Equatable, Codable {
    case idle
    case checking
    case upToDate
    case available(version: String, size: Int64)
    case ready(version: String)
    case skipped(version: String)
    case unavailable
    case failed
    case installFailed
    case postponed
}

/// Keep the last result separate from transient checks. Sparkle's lastUpdateCheckDate
/// also advances on failures and cannot serve as the last successful check time.
struct UpdateRecord: Codable {
    let build: String
    let channel: UpdateChannel
    var status: UpdateStatus = .idle
    var lastSuccess: Date?
    var unread = false
    var remindAfter: Date?

    var hasPendingInstallation: Bool {
        switch status {
        case .ready, .postponed: true
        default: false
        }
    }

    mutating func found(version: String, size: Int64, automatic: Bool, at date: Date) {
        lastSuccess = date
        status = .available(version: version, size: size)
        unread = automatic && (remindAfter.map { date >= $0 } ?? true)
    }

    mutating func noUpdate(compatible: Bool, automatic: Bool, at date: Date) {
        lastSuccess = date
        unread = false
        // Scheduled checks exclude skipped releases from their results.
        if automatic, compatible, case .skipped = status { return }
        status = compatible ? .upToDate : .unavailable
    }

    mutating func respond(_ choice: SPUUserUpdateChoice, version: String, at date: Date) {
        unread = false
        switch choice {
        case .skip:
            status = .skipped(version: version)
        case .dismiss:
            remindAfter = date.addingTimeInterval(24 * 60 * 60)
        default:
            break
        }
    }
}

/// A hidden Sparkle window would leave the entire update session open indefinitely.
/// Dismiss only the scheduled prompt. Reviewing it later starts a fresh, user-initiated
/// check, so Sparkle can pick a newer release or notice a withdrawn update.
final class MenuBarUpdateDriver: SPUStandardUserDriver {
    static func shouldPresent(userInitiated: Bool, critical: Bool) -> Bool {
        userInitiated || critical
    }

    override func showUpdateFound(
        with appcastItem: SUAppcastItem,
        state: SPUUserUpdateState,
        reply: @escaping (SPUUserUpdateChoice) -> Void
    ) {
        guard Self.shouldPresent(userInitiated: state.userInitiated, critical: appcastItem.isCriticalUpdate) else {
            reply(.dismiss)
            return
        }
        super.showUpdateFound(with: appcastItem, state: state, reply: reply)
    }
}

@MainActor
final class UpdateChecker: NSObject, ObservableObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    static let shared: UpdateChecker = {
        let environment = ProcessInfo.processInfo.environment
        if environment["CALENDAR_PRO_UI_TEST_MODE"] == "popover-window",
           let suite = environment["CALENDAR_PRO_UI_TEST_DEFAULTS_SUITE"],
           let defaults = UserDefaults(suiteName: suite) {
            return UpdateChecker(userDefaults: defaults)
        }
        return UpdateChecker(userDefaults: .standard)
    }()

    static let stableFeedURLString = "https://raw.githubusercontent.com/yelog/calendar-pro/main/docs/appcast.xml"
    static let betaFeedURLString = "https://raw.githubusercontent.com/yelog/calendar-pro/main/docs/appcast-beta.xml"
    static let updateChannelDefaultsKey = "updateChannel"
    static let autoCheckUpdatesDefaultsKey = "autoCheckUpdates"
    private static let recordKey = "updateCheckResult"

    private let defaults: UserDefaults
    private var updater: SPUUpdater?
    private var isUITest = false
    private var automaticCheck = false
    private var loadedFeed = false
    var canRelaunch: () -> Bool = { true }

    @Published private var checking = false
    @Published private var sessionInProgress = false
    @Published private var hasResumableDownload = false
    @Published private var sparkleCanCheck = true
    @Published private var downloadsUpdates = false
    @Published private var record: UpdateRecord {
        didSet {
            if let data = try? JSONEncoder().encode(record) {
                defaults.set(data, forKey: Self.recordKey)
            }
        }
    }

    @Published var automaticallyChecksForUpdates: Bool {
        didSet {
            if !automaticallyChecksForUpdates {
                updater?.automaticallyDownloadsUpdates = false
                downloadsUpdates = false
            }
            updater?.automaticallyChecksForUpdates = automaticallyChecksForUpdates
            defaults.set(automaticallyChecksForUpdates, forKey: Self.autoCheckUpdatesDefaultsKey)
        }
    }

    var automaticallyDownloadsUpdates: Bool {
        get { automaticallyChecksForUpdates && downloadsUpdates }
        set {
            guard automaticallyChecksForUpdates else { return }
            updater?.automaticallyDownloadsUpdates = newValue
            downloadsUpdates = updater?.automaticallyDownloadsUpdates ?? newValue
        }
    }

    var status: UpdateStatus { checking ? .checking : record.status }
    var lastSuccessfulCheck: Date? { record.lastSuccess }
    var hasUnreadUpdate: Bool { record.unread }
    var canCheckForUpdates: Bool { !checking && sparkleCanCheck }
    var canChangeChannel: Bool {
        !checking && !sessionInProgress && !record.hasPendingInstallation && !hasResumableDownload
    }

    var selectedUpdateChannel: UpdateChannel {
        get { record.channel }
        set {
            guard canChangeChannel, newValue != record.channel else { return }
            defaults.set(newValue.rawValue, forKey: Self.updateChannelDefaultsKey)
            record = UpdateRecord(build: record.build, channel: newValue)
            updater?.clearFeedURLFromUserDefaults()
            if automaticallyChecksForUpdates { updater?.resetUpdateCycleAfterShortDelay() }
        }
    }

    var releasePageURL: URL {
        let releases = URL(string: "https://github.com/yelog/calendar-pro/releases")!
        return selectedUpdateChannel == .stable ? releases.appendingPathComponent("latest") : releases
    }

    init(userDefaults: UserDefaults, build: String = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") {
        defaults = userDefaults
        automaticallyChecksForUpdates = Self.defaultAutoCheckUpdatesEnabled(userDefaults: userDefaults)
        let channel = Self.selectedUpdateChannel(userDefaults: userDefaults)
        if let data = userDefaults.data(forKey: Self.recordKey),
           var saved = try? JSONDecoder().decode(UpdateRecord.self, from: data),
           saved.build == build, saved.channel == channel {
            // A previous process's installer may no longer be running.
            if case let .ready(version) = saved.status {
                saved.status = .available(version: version, size: 0)
            } else if saved.status == .postponed {
                saved.status = .idle
            }
            record = saved
        } else {
            record = UpdateRecord(build: build, channel: channel)
        }
        super.init()
    }

    func initialize() {
        guard updater == nil, !isUITest else { return }
        let driver = MenuBarUpdateDriver(hostBundle: .main, delegate: self)
        let sparkle = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
        sparkle.clearFeedURLFromUserDefaults()
        do {
            try sparkle.start()
        } catch {
            record.status = .failed
            record.unread = false
            return
        }
        updater = sparkle
        if sparkle.automaticallyChecksForUpdates != automaticallyChecksForUpdates {
            sparkle.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        }
        sparkle.publisher(for: \.canCheckForUpdates).assign(to: &$sparkleCanCheck)
        sparkle.publisher(for: \.sessionInProgress).assign(to: &$sessionInProgress)
        sparkle.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$downloadsUpdates)
    }

    func checkForUpdates() {
        guard canCheckForUpdates else { return }
        if isUITest {
            if case let .available(version, _) = status {
                record.respond(.dismiss, version: version, at: Date())
            } else {
                record.noUpdate(compatible: true, automatic: false, at: Date())
            }
            return
        }
        if updater == nil { initialize() }
        updater?.checkForUpdates()
    }

    func configureForUITests(environment: [String: String]) {
        isUITest = true
        switch environment["CALENDAR_PRO_UI_TEST_UPDATE_SCENARIO"] {
        case "available":
            record.found(version: "0.3.10", size: 13_368_863, automatic: true, at: Date())
        case "failed":
            record.status = .failed
        default:
            break
        }
    }

    static func defaultAutoCheckUpdatesEnabled(userDefaults: UserDefaults = .standard) -> Bool {
        userDefaults.object(forKey: autoCheckUpdatesDefaultsKey) == nil || userDefaults.bool(forKey: autoCheckUpdatesDefaultsKey)
    }

    static func selectedUpdateChannel(
        userDefaults: UserDefaults = .standard,
        bundleVersion: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    ) -> UpdateChannel {
        userDefaults.string(forKey: updateChannelDefaultsKey).flatMap(UpdateChannel.init(rawValue:)) ?? .stable
    }

    static func appcastFeedURLString(for channel: UpdateChannel) -> String {
        channel == .stable ? stableFeedURLString : betaFeedURLString
    }

    static func appcastFeedURLString(forVersion version: String) -> String {
        let prerelease = ["alpha", "beta", "rc"].contains { version.lowercased().contains($0) }
        return appcastFeedURLString(for: prerelease ? .beta : .stable)
    }

    // MARK: - Sparkle

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    func feedURLString(for updater: SPUUpdater) -> String? {
        Self.appcastFeedURLString(for: selectedUpdateChannel)
    }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        // A pending channel reset can otherwise force a background request after opt-out.
        if updateCheck == .updatesInBackground && !automaticallyChecksForUpdates {
            throw URLError(.cancelled)
        }
        automaticCheck = updateCheck == .updatesInBackground
        loadedFeed = false
        checking = true
    }

    func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
        hasResumableDownload = false
        loadedFeed = true
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        checking = false
        if loadedFeed {
            record.found(version: item.displayVersionString, size: Int64(clamping: item.contentLength),
                         automatic: automaticCheck, at: Date())
        }
    }

    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
                 forUpdate item: SUAppcastItem, state: SPUUserUpdateState) {
        // Sparkle resumes an already downloaded package before consulting the feed.
        hasResumableDownload = choice == .dismiss && state.stage == .downloaded
        if choice == .dismiss && state.stage == .installing {
            record.status = .ready(version: item.displayVersionString)
        }
        guard MenuBarUpdateDriver.shouldPresent(userInitiated: state.userInitiated, critical: item.isCriticalUpdate) else {
            return
        }
        record.respond(choice, version: item.displayVersionString, at: Date())
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock handler: @escaping () -> Void) -> Bool {
        record.status = .ready(version: item.displayVersionString)
        return false
    }

    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
        if approveRelaunch() { return true }
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = L("Update Relaunch Deferred")
            alert.informativeText = L("Update Relaunch Deferred Description")
            alert.runModal()
        }
        return false
    }

    func approveRelaunch() -> Bool {
        guard canRelaunch() else {
            record.status = .postponed
            record.unread = false
            return false
        }
        return true
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        defer { checking = false }
        guard let error = error as NSError? else { return }
        if error.domain == SUSparkleErrorDomain {
            switch SUError(rawValue: Int32(clamping: error.code)) {
            case .noUpdateError:
                let reason = (error.userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber)
                    .flatMap { SPUNoUpdateFoundReason(rawValue: $0.int32Value) }
                let compatible = reason == .onLatestVersion || reason == .onNewerThanLatestVersion
                record.noUpdate(compatible: compatible, automatic: automaticCheck, at: Date())
                return
            case .installationCanceledError, .installationAuthorizeLaterError:
                return
            default:
                break
            }
        }
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        hasResumableDownload = false
        record.status = checking ? .failed : .installFailed
        record.unread = false
    }
}
