import SwiftUI

@main
struct CalendarProApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // 替换默认设置命令，避免 SwiftUI 为这个空场景另开窗口。
        Settings { EmptyView() }
            .commands {
                SettingsCommands(appDelegate: appDelegate)
            }
    }
}

private struct SettingsCommands: Commands {
    @ObservedObject var appDelegate: AppDelegate

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            // 与相邻的系统菜单使用相同语言，窗口内部仍由应用语言控制。
            Button(String(localized: "Settings") + "…") {
                appDelegate.openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)
            .disabled(appDelegate.isSettingsCommandDisabled)
        }
    }
}
