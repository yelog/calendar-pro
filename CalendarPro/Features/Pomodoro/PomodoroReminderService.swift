import AppKit
import Foundation
import UserNotifications

enum PomodoroReminderKind: Equatable {
    case focusCompleted(nextPhase: PomodoroTimerController.Phase, minutes: Int = 5)
    case breakCompleted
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
}

@MainActor
final class PomodoroReminderService: PomodoroReminderServicing {
    var shortFocusAlert: () -> EventAlertPlan? = { nil }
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
        guard case .focusCompleted(nextPhase: .idle, minutes: _) = kind,
              let alert = shortFocusAlert() else { return preferences }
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
        guard await authorizationStatus().canSendNotifications else { return }

        let content = UNMutableNotificationContent()
        content.title = title(for: kind)
        content.body = body(for: kind)
        content.sound = nil

        let request = UNNotificationRequest(
            identifier: "pomodoro-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        try? await notificationCenter.add(request)
    }

    private func title(for kind: PomodoroReminderKind) -> String {
        switch kind {
        case .focusCompleted:
            return L("Pomodoro Focus Completed Notification Title")
        case .breakCompleted:
            return L("Pomodoro Break Completed Notification Title")
        }
    }

    private func body(for kind: PomodoroReminderKind) -> String {
        switch kind {
        case .focusCompleted(let nextPhase, let minutes):
            if nextPhase == .idle {
                return L("Short focus complete. Time to prepare for your event.")
            }
            if nextPhase == .longBreak {
                return LF("Four pomodoros completed. Take a %d-minute break.", minutes)
            }
            return LF("Take a %d-minute break.", minutes)
        case .breakCompleted:
            return L("Pomodoro Break Completed Notification Body")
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
