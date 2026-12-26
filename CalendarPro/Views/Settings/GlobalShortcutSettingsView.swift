import SwiftUI

struct GlobalShortcutSettingsView: View {
    @ObservedObject var controller: GlobalShortcutController

    var body: some View {
        GeneralSettingsSection(L("Global Shortcuts")) {
            ForEach(GlobalShortcutAction.allCases, id: \.self) { action in
                if action != .togglePopover { Divider() }
                GeneralSettingsRow(title: action.title) {
                    Picker(action.title, selection: Binding(
                        get: { controller.shortcuts[action] },
                        set: { controller.setShortcut($0, for: action) }
                    )) {
                        Text(L("No Shortcut")).tag(nil as GlobalShortcut?)
                        Divider()
                        ForEach(GlobalShortcut.choices, id: \.id) { choice in
                            Text(choice.title)
                                .tag(Optional(choice))
                                .disabled(controller.shortcuts.contains { $0.key != action && $0.value == choice })
                        }
                    }
                    .labelsHidden()
                    .frame(width: 160, alignment: .trailing)
                    .help(action.hint)
                    .accessibilityIdentifier("global-shortcut-\(action.rawValue)")
                } detail: {
                    if let shortcut = controller.unavailable[action] {
                        HStack(spacing: 8) {
                            Text(LF("%@ is unavailable. Try a different shortcut.", shortcut.title))
                                .font(.system(size: 11))
                                .foregroundStyle(.red)
                                .fixedSize(horizontal: false, vertical: true)
                            if let current = controller.shortcuts[action], current != shortcut {
                                Text(LF("%@ remains active.", current.title)).font(.callout)
                            }
                            Button(L("Retry")) {
                                controller.setShortcut(shortcut, for: action)
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }
}

private extension GlobalShortcutAction {
    var title: String {
        switch self {
        case .togglePopover: L("Show or Hide Calendar")
        case .newEvent: L("New Event")
        case .newReminder: L("New Reminder")
        case .joinMeeting: L("Join Next Meeting")
        }
    }

    var hint: String {
        switch self {
        case .togglePopover: L("Toggle the menu bar calendar from any app.")
        case .newEvent: L("Open the event editor from any app.")
        case .newReminder: L("Open the reminder editor from any app.")
        case .joinMeeting: L("Open the link for a current or upcoming meeting.")
        }
    }
}
