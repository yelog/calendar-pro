import SwiftUI

@main
struct CalendarProApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // 替换默认设置命令，避免 SwiftUI 为这个空场景另开窗口。
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button(L("Settings") + "…") {
                        appDelegate.openSettings()
                    }
                    .keyboardShortcut(",", modifiers: .command)
                }
            }
    }
}
