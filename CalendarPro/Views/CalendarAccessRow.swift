import EventKit
import SwiftUI

extension CalendarItemCreationKind {
    var accessTitle: String {
        self == .event ? L("Connect Calendar") : L("Connect Reminders")
    }

    @MainActor
    func accessStatus(in service: EventService) -> EKAuthorizationStatus {
        self == .event ? service.authorizationStatus : service.reminderAuthorizationStatus
    }

    @MainActor
    func connect(to service: EventService) async -> Bool {
        service.checkAuthorizationStatus()
        switch accessStatus(in: service) {
        case .fullAccess:
            return true
        case .notDetermined, .writeOnly:
            if self == .event { return await service.requestAccess() }
            return await service.requestReminderAccess()
        default:
            let pane = self == .event ? "Privacy_Calendars" : "Privacy_Reminders"
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                NSWorkspace.shared.open(url)
            }
            return false
        }
    }
}

struct CalendarAccessRow: View {
    @ObservedObject var service: EventService
    let kind: CalendarItemCreationKind
    @State private var isRequesting = false
    @State private var requestFailed = false

    var body: some View {
        let status = kind.accessStatus(in: service)
        let blocked = status == .denied || status == .restricted
        HStack(spacing: 6) {
            Image(systemName: kind == .event ? "calendar" : "checklist")
                .foregroundStyle(.secondary)
            Text(blocked || requestFailed
                 ? (kind == .event ? L("Calendar Access Required") : L("Reminders Access Required"))
                 : (kind == .event ? L("View your events") : L("View your tasks")))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(blocked ? L("Open System Settings") : kind.accessTitle) {
                isRequesting = true
                Task {
                    requestFailed = !(await kind.connect(to: service))
                    isRequesting = false
                }
            }
            .accessibilityIdentifier(kind == .event ? "connect-calendar" : "connect-reminders")
            .disabled(isRequesting)
            .controlSize(.small)
        }
    }
}
