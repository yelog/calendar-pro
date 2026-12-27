import AppKit
import Foundation
import UserNotifications

enum PomodoroReminderKind: Equatable {
    case focusCompleted(nextPhase: PomodoroTimerController.Phase, minutes: Int = 5)
    case shortFocusCompleted(EventAlertID)
    case focusStopped
    case breakCompleted
    case breakWaiting(UUID)
}

enum PomodoroBreakAction: String, Sendable {
    case startNextFocus = "pomodoro.startNextFocus"
    case extendBreak = "pomodoro.extendBreak"

    static let categoryIdentifier = "pomodoro.breakWaiting"
    static let extensionMinutes = 5

    static func category() -> UNNotificationCategory {
        let start = UNNotificationAction(
            identifier: startNextFocus.rawValue, title: L("Start next focus"), options: []
        )
        let extend = UNNotificationAction(
            identifier: extendBreak.rawValue, title: LF("Rest %d more minutes", extensionMinutes), options: []
        )
        return UNNotificationCategory(
            identifier: categoryIdentifier, actions: [start, extend], intentIdentifiers: [], options: []
        )
    }
}

enum PomodoroNotificationAuthorizationStatus: Equatable {
    case notDetermined
    case denied
    case authorized
    case provisional
    case ephemeral
    case unknown
}

@MainActor
protocol PomodoroReminderServicing: AnyObject {
    func authorizationStatus() async -> PomodoroNotificationAuthorizationStatus
    func requestAuthorization() async -> Bool
    func sendReminder(_ kind: PomodoroReminderKind, preferences: PomodoroReminderPreferences) async
    func removeBreakReminder(_ id: UUID)
}

@MainActor
final class PomodoroReminderService: PomodoroReminderServicing {
    nonisolated static let notificationPrefix = "pomodoro-"
    var shortFocusAlert: (EventAlertID) -> EventAlertPlan? = { _ in nil }
    private let notificationCenter: UNUserNotificationCenter
    private let soundName: NSSound.Name

    init(
        notificationCenter: UNUserNotificationCenter = .current(),
        soundName: NSSound.Name = .init("Glass")
    ) {
        self.notificationCenter = notificationCenter
        self.soundName = soundName
    }

    func authorizationStatus() async -> PomodoroNotificationAuthorizationStatus {
        let settings = await notificationCenter.notificationSettings()
        return PomodoroNotificationAuthorizationStatus(settings.authorizationStatus)
    }

    func requestAuthorization() async -> Bool {
        do {
            return try await notificationCenter.requestAuthorization(options: [.alert, .sound])
        } catch {
            return false
        }
    }

    func effectivePreferences(
        for kind: PomodoroReminderKind, preferences: PomodoroReminderPreferences
    ) -> PomodoroReminderPreferences {
        guard case .shortFocusCompleted(let id) = kind,
              let alert = shortFocusAlert(id) else { return preferences }
        return PomodoroReminderPreferences(
            notificationsEnabled: false, soundEnabled: preferences.soundEnabled && !alert.soundEnabled
        )
    }

    func sendReminder(_ kind: PomodoroReminderKind, preferences: PomodoroReminderPreferences) async {
        let preferences = effectivePreferences(for: kind, preferences: preferences)
        if preferences.soundEnabled {
            NSSound(named: soundName)?.play()
        }

        guard preferences.notificationsEnabled else { return }
        guard await authorizationStatus().canSendNotifications, !Task.isCancelled else { return }
        try? await notificationCenter.add(request(for: kind))
    }

    func request(for kind: PomodoroReminderKind) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title(for: kind)
        content.body = body(for: kind)
        content.sound = nil
        let id: UUID
        if case .breakWaiting(let breakID) = kind {
            content.categoryIdentifier = PomodoroBreakAction.categoryIdentifier
            id = breakID
        } else {
            id = UUID()
        }
        return UNNotificationRequest(identifier: Self.notificationPrefix + id.uuidString, content: content, trigger: nil)
    }

    func removeBreakReminder(_ id: UUID) {
        let identifiers = [Self.notificationPrefix + id.uuidString]
        notificationCenter.removePendingNotificationRequests(withIdentifiers: identifiers)
        notificationCenter.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    private func title(for kind: PomodoroReminderKind) -> String {
        switch kind {
        case .focusCompleted, .shortFocusCompleted, .focusStopped:
            return L("Pomodoro Focus Completed Notification Title")
        case .breakCompleted, .breakWaiting:
            return L("Pomodoro Break Completed Notification Title")
        }
    }

    func body(for kind: PomodoroReminderKind) -> String {
        switch kind {
        case .focusCompleted(let nextPhase, let minutes):
            if nextPhase == .longBreak {
                return LF("Four pomodoros completed. Take a %d-minute break.", minutes)
            }
            return LF("Take a %d-minute break.", minutes)
        case .shortFocusCompleted:
            return L("The timer has stopped for your event.")
        case .focusStopped:
            return L("The timer has stopped.")
        case .breakCompleted:
            return L("Your next focus session has started automatically.")
        case .breakWaiting:
            return L("Start the next focus session when you're ready.")
        }
    }
}

extension PomodoroNotificationAuthorizationStatus {
    init(_ status: UNAuthorizationStatus) {
        switch status {
        case .notDetermined:
            self = .notDetermined
        case .denied:
            self = .denied
        case .authorized:
            self = .authorized
        case .provisional:
            self = .provisional
        case .ephemeral:
            self = .ephemeral
        @unknown default:
            self = .unknown
        }
    }

    var canSendNotifications: Bool {
        switch self {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined, .denied, .unknown:
            return false
        }
    }
}
