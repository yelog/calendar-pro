import Combine
import Foundation
import UserNotifications

enum EventNotificationAction: String, Sendable {
    case join = "event.join"
    case show = "event.show"
    case remindAtStart = "event.remindAtStart"
}

/// Only occurrence identifiers and metadata travel with an action. Resolve links and
/// permissions again from EventKit when handling the response.
struct EventNotification: Sendable {
    static let prefix = "calendar.event."
    private static let payloadKey = "occurrences"
    private static let privacyKey = "hidden"
    private static let revisionKey = "revision"

    let eventIDs: [EventAlertID]
    let hidden: Bool
    let meetingRevision: Date?

    init?(_ request: UNNotificationRequest) {
        guard request.identifier.hasPrefix(Self.prefix),
              let data = request.content.userInfo[Self.payloadKey] as? Data,
              let ids = try? JSONDecoder().decode([EventAlertID].self, from: data),
              !ids.isEmpty else { return nil }
        eventIDs = ids
        hidden = request.content.userInfo[Self.privacyKey] as? Bool ?? false
        meetingRevision = request.content.userInfo[Self.revisionKey] as? Date
    }

    static func request(for plan: EventAlertPlan, hidden: Bool) throws -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = plan.title
        content.body = plan.body
        content.sound = plan.soundEnabled ? .default : nil
        content.categoryIdentifier = categoryID(
            join: plan.canJoin, group: plan.eventIDs.count > 1, repeatable: plan.canRemindAtStart
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        content.userInfo = [
            payloadKey: try encoder.encode(plan.eventIDs),
            privacyKey: hidden
        ]
        if let revision = plan.meetingRevision { content.userInfo[revisionKey] = revision }

        // Use an absolute instant, including when the display zone differs from the Mac's.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let components = utc.dateComponents(
            [.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: plan.fireDate
        )
        return UNNotificationRequest(
            identifier: prefix + String(Int64(plan.fireDate.timeIntervalSince1970 * 1000)),
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        )
    }

    private static func categoryID(join: Bool, group: Bool, repeatable: Bool) -> String {
        let kind = group ? "group" : (join ? "meeting" : "detail")
        return prefix + kind + (repeatable ? ".early" : "")
    }

    static func categories() -> Set<UNNotificationCategory> {
        var categories = Set<UNNotificationCategory>()
        let later = UNNotificationAction(
            identifier: EventNotificationAction.remindAtStart.rawValue,
            title: L("Remind at start"), options: []
        )
        for (join, group, title) in [
            (true, false, L("Join Meeting")),
            (false, false, L("View Details")),
            (false, true, L("Choose Event"))
        ] {
            let primary = UNNotificationAction(
                identifier: join ? EventNotificationAction.join.rawValue : EventNotificationAction.show.rawValue,
                title: title, options: [.foreground]
            )
            for repeatable in [false, true] {
                categories.insert(UNNotificationCategory(
                    identifier: categoryID(join: join, group: group, repeatable: repeatable),
                    actions: repeatable ? [primary, later] : [primary],
                    intentIdentifiers: [], options: []
                ))
            }
        }
        return categories
    }
}

/// Reconcile only this feature's requests, leaving Pomodoro and test alerts alone.
struct EventNotificationChanges {
    let cancel: [String]
    let schedule: [UNNotificationRequest]
    let clear: [String]

    init(
        desired: [UNNotificationRequest], pending: [UNNotificationRequest], delivered: [UNNotificationRequest],
        visibleIDs: Set<EventAlertID>, hidden: Bool
    ) {
        let identifiers = Set(desired.map(\.identifier))
        let current = Dictionary(uniqueKeysWithValues: pending.map { ($0.identifier, $0) })
        cancel = current.keys.filter { $0.hasPrefix(EventNotification.prefix) && !identifiers.contains($0) }
        schedule = desired.filter { request in
            guard let previous = current[request.identifier] else { return true }
            let old = previous.content
            let new = request.content
            return old.title != new.title || old.body != new.body
                || old.categoryIdentifier != new.categoryIdentifier
                || (old.sound == nil) != (new.sound == nil)
                || !(old.userInfo as NSDictionary).isEqual(to: new.userInfo)
                || previous.trigger != request.trigger
        }
        clear = delivered.compactMap { request in
            guard request.identifier.hasPrefix(EventNotification.prefix) else { return nil }
            guard let payload = EventNotification(request), (!hidden || payload.hidden),
                  payload.eventIDs.contains(where: visibleIDs.contains) else { return request.identifier }
            return nil
        }
    }
}

@MainActor
final class EventNotificationService: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = EventNotificationService()
    @Published private(set) var schedulingFailed = false
    var onAction: ((EventNotificationAction, EventNotification) async -> Void)?
    var onPomodoroBreakAction: ((PomodoroBreakAction, UUID) -> Void)?
    private let center = UNUserNotificationCenter.current()

    static func categories() -> Set<UNNotificationCategory> {
        EventNotification.categories().union([PomodoroBreakAction.category()])
    }

    func register() {
        center.delegate = self
        center.setNotificationCategories(Self.categories())
    }

    func authorizationStatus() async -> PomodoroNotificationAuthorizationStatus {
        let settings = await center.notificationSettings()
        return PomodoroNotificationAuthorizationStatus(settings.authorizationStatus)
    }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) == true
    }

    func sendTest(sound: Bool) async throws {
        let content = UNMutableNotificationContent()
        content.title = L("Calendar Pro test notification")
        content.body = L("Event notifications are working.")
        content.sound = sound ? .default : nil
        try await center.add(UNNotificationRequest(identifier: "test.event", content: content, trigger: nil))
    }

    func reconcile(_ plans: [EventAlertPlan], visibleIDs: Set<EventAlertID>, hidden: Bool) async -> [EventAlertPlan] {
        let pending = await center.pendingNotificationRequests()
        let delivered = await center.deliveredNotifications()
        var failed = false
        var requests: [UNNotificationRequest] = []
        var accepted: [String: EventAlertPlan] = [:]
        for plan in plans where plan.fireDate > Date() {
            do {
                let request = try EventNotification.request(for: plan, hidden: hidden)
                requests.append(request)
                accepted[request.identifier] = plan
            } catch {
                failed = true
            }
        }
        let changes = EventNotificationChanges(
            desired: requests, pending: pending, delivered: delivered.map(\.request),
            visibleIDs: visibleIDs, hidden: hidden
        )
        if !changes.cancel.isEmpty { center.removePendingNotificationRequests(withIdentifiers: changes.cancel) }
        if !changes.clear.isEmpty { center.removeDeliveredNotifications(withIdentifiers: changes.clear) }
        for request in changes.schedule {
            guard let plan = accepted[request.identifier], plan.fireDate > Date() else {
                accepted.removeValue(forKey: request.identifier)
                continue
            }
            do {
                try await center.add(request)
            } catch {
                // Never leave an outdated (possibly no longer private) replacement pending.
                center.removePendingNotificationRequests(withIdentifiers: [request.identifier])
                accepted.removeValue(forKey: request.identifier)
                failed = true
            }
        }
        schedulingFailed = failed
        return Array(accepted.values)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        Self.presentationOptions(for: notification.request)
    }

    nonisolated static func presentationOptions(for request: UNNotificationRequest) -> UNNotificationPresentationOptions {
        if request.identifier.hasPrefix(PomodoroReminderService.notificationPrefix) {
            // The timer uses the user's separate sound preference through NSSound.
            return [.banner, .list]
        }
        guard request.identifier.hasPrefix(EventNotification.prefix) || request.identifier == "test.event" else {
            return []
        }
        return request.content.sound == nil ? [.banner, .list] : [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard let action = Response(response.actionIdentifier, for: response.notification.request) else { return }
        await handle(action)
    }

    // Decode on the delegate's executor. Only value types cross to the main actor.
    enum Response: Sendable {
        case pomodoroBreak(PomodoroBreakAction, UUID)
        case event(EventNotificationAction, EventNotification)

        init?(_ identifier: String, for request: UNNotificationRequest) {
            let prefix = PomodoroReminderService.notificationPrefix
            if request.identifier.hasPrefix(prefix) {
                guard request.content.categoryIdentifier == PomodoroBreakAction.categoryIdentifier,
                      let action = PomodoroBreakAction(rawValue: identifier),
                      let id = UUID(uuidString: String(request.identifier.dropFirst(prefix.count))) else { return nil }
                self = .pomodoroBreak(action, id)
            } else {
                guard let payload = EventNotification(request),
                      let action = identifier == UNNotificationDefaultActionIdentifier
                        ? .show : EventNotificationAction(rawValue: identifier) else { return nil }
                self = .event(action, payload)
            }
        }
    }

    func handle(_ response: Response) async {
        switch response {
        case .pomodoroBreak(let action, let id):
            onPomodoroBreakAction?(action, id)
        case .event(let action, let payload):
            await onAction?(action, payload)
        }
    }
}
