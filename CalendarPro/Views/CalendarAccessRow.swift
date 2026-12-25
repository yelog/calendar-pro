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
    var standaloneMessage: String?
    @State private var isRequesting = false
    @State private var requestFailed = false

    var body: some View {
        let status = kind.accessStatus(in: service)
        let blocked = status == .denied || status == .restricted
        let icon = kind == .event ? "calendar" : "checklist"
        let message = blocked || requestFailed
            ? (kind == .event ? L("Calendar Access Required") : L("Reminders Access Required"))
            : (kind == .event ? L("View your events") : L("View your tasks"))
        let connect = Button(blocked ? L("Open System Settings") : kind.accessTitle) {
            isRequesting = true
            Task {
                requestFailed = !(await kind.connect(to: service))
                isRequesting = false
            }
        }
        .accessibilityIdentifier(kind == .event ? "connect-calendar" : "connect-reminders")
        .disabled(isRequesting)

        if let standaloneMessage {
            VStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 30))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(blocked || requestFailed ? message : standaloneMessage)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 240)
                connect.buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .foregroundStyle(.secondary)
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                connect.controlSize(.small)
            }
        }
    }
}
