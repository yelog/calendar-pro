import AppKit
import SwiftUI

struct RemindersSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var eventService: EventService
    @EnvironmentObject private var navigation: SettingsNavigation
    @State private var editingColors = false
    @State private var previousPalette: (colors: BoardColorPreferences, preset: BoardColorPreset)?

    private var preferences: MenuBarPreferences { store.menuBarPreferences }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                GeneralSettingsSection(L("Footer and sources")) {
                    GeneralSettingsRow(
                        title: L("在底栏显示提醒清单"),
                        description: L("Reminders Detail Description")
                    ) {
                        Toggle(L("在底栏显示提醒清单"), isOn: Binding(
                            get: { preferences.showRemindersBoard }, set: store.setShowRemindersBoard
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityIdentifier("settings-showRemindersBoard")
                    }

                    Divider()
                    ScheduleSourceRow(
                        store: store, service: eventService, kind: .reminder,
                        selection: \.boardEnabledReminderCalendarIDs,
                        setSource: store.setBoardReminderCalendarEnabled
                    )
                }
                .settingsTarget("boardSources")

                displaySection.settingsTarget("boardDisplay")
                colorSection.settingsTarget("boardColors")
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .task(id: navigation.destination.id) {
            if navigation.destination.target == "boardColors" { editingColors = true }
        }
    }

    private var displaySection: some View {
        GeneralSettingsSection(L("List display")) {
            GeneralSettingsRow(title: L("分组模式")) {
                Picker(L("分组模式"), selection: Binding(
                    get: { preferences.boardGroupingMode }, set: store.setBoardGroupingMode
                )) {
                    ForEach(RemindersBoardGroupingMode.allCases) { mode in
                        Text(mode.displayTitle).tag(mode)
                    }
                }
                .frame(width: 180, alignment: .trailing)
                .labelsHidden()
            }
            Divider()
            GeneralSettingsRow(title: L("After completion")) {
                Picker(L("After completion"), selection: completionDelay) {
                    Text(L("立即隐藏")).tag(Int?.some(0))
                    ForEach([1, 3, 5, 10], id: \.self) { seconds in
                        Text(seconds == 1 ? L("Hide after 1 second") : LF("Hide after %d seconds", seconds))
                            .tag(Int?.some(seconds))
                    }
                    Text(L("Always show")).tag(Int?.none)
                }
                .frame(width: 180, alignment: .trailing)
                .labelsHidden()
                .accessibilityIdentifier("settings-board-completion")
            }
        }
    }

    // nil maps to “Always show”, keeping the previous delay in the persisted preferences.
    private var completionDelay: Binding<Int?> {
        Binding(
            get: { preferences.boardShowCompleted ? nil : preferences.boardCompletedRetentionSeconds },
            set: { seconds in
                if let seconds {
                    store.setBoardCompletedRetentionSeconds(seconds)
                }
                if preferences.boardShowCompleted != (seconds == nil) {
                    store.setBoardShowCompleted(seconds == nil)
                }
            }
        )
    }

    private var colorSection: some View {
        GeneralSettingsSection(L("Colors")) {
            GeneralSettingsRow(title: L("颜色模式")) {
                Picker(L("颜色模式"), selection: Binding(
                    get: { preferences.boardColorMode }, set: store.setBoardColorMode
                )) {
                    ForEach(RemindersBoardColorMode.allCases) { mode in
                        Text(mode.displayTitle).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .labelsHidden()
            }

            Divider()
            GeneralSettingsRow(title: L("配色方案")) {
                HStack(spacing: 10) {
                    if let previousPalette {
                        Button(L("Undo")) {
                            store.restoreBoardColors(previousPalette.colors, preset: previousPalette.preset)
                            self.previousPalette = nil
                        }
                        .buttonStyle(.link)
                        .accessibilityIdentifier("settings-board-undo-preset")
                    }
                    Picker(L("配色方案"), selection: Binding(
                        get: { preferences.boardColorPreset }, set: applyPreset
                    )) {
                        ForEach(BoardColorPreset.allCases) { preset in
                            Text(preset.displayTitle).tag(preset)
                        }
                    }
                    .frame(width: 180, alignment: .trailing)
                    .labelsHidden()
                    .accessibilityIdentifier("settings-board-preset")
                }
            } detail: {
                HStack(spacing: 14) {
                    colorSample(L("逾期"), key: preferences.boardColorMode == .overdue ? .overdue : .past)
                    colorSample(L("今天"), key: preferences.boardColorMode == .overdue ? .notOverdue : .today)
                    colorSample(L("已完成"), key: .completed)
                    Spacer()
                    Button(editingColors ? L("Collapse") : L("Customize colors…")) {
                        editingColors.toggle()
                    }
                    .buttonStyle(.link)
                    .accessibilityIdentifier("settings-board-edit-colors")
                }
                .font(.system(size: 12))

                if editingColors {
                    Divider()
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 158), alignment: .leading)], spacing: 10) {
                        ForEach(visibleColorKeys) { key in
                            HStack(spacing: 6) {
                                ColorPicker(key.displayTitle, selection: colorBinding(for: key), supportsOpacity: false)
                                    .labelsHidden()
                                    .accessibilityLabel(key.displayTitle)
                                    .fixedSize()
                                Text(key.displayTitle)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                }
            }
        }
    }

    private var visibleColorKeys: [BoardColorKey] {
        var keys: [BoardColorKey] = preferences.boardColorMode == .overdue
            ? [.overdue, .notOverdue] : [.past, .today, .thisWeek, .later]
        keys.append(.noDate)
        if preferences.boardGroupingMode == .priority {
            keys += [.priorityHigh, .priorityMedium, .priorityLow, .priorityNone]
        }
        keys.append(.completed)
        return keys
    }

    private func colorSample(_ title: String, key: BoardColorKey) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Color(boardColorHex: preferences.boardColorPreferences.colorHex(for: key)))
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            Text(title)
        }
    }

    private func applyPreset(_ preset: BoardColorPreset) {
        if preset == .custom {
            editingColors = true
        }
        guard preferences.boardColorPreset != preset else { return }
        previousPalette = (preferences.boardColorPreferences, preferences.boardColorPreset)
        store.setBoardColorPreset(preset)
    }

    private func colorBinding(for key: BoardColorKey) -> Binding<Color> {
        Binding(
            get: { Color(boardColorHex: preferences.boardColorPreferences.colorHex(for: key)) },
            set: { color in
                guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return }
                let red = Int(round(srgb.redComponent * 255))
                let green = Int(round(srgb.greenComponent * 255))
                let blue = Int(round(srgb.blueComponent * 255))
                previousPalette = nil
                store.setBoardColorHex(String(format: "#%02X%02X%02X", red, green, blue), for: key)
            }
        )
    }
}
