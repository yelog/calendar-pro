import SwiftUI

struct PanelLayoutSettings: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        let order = store.menuBarPreferences.panelOrder
        GeneralSettingsSection(L("Panel Layout")) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L("Presets"))
                    Spacer()
                    ForEach(PanelPreset.allCases, id: \.self) { preset in
                        Button(preset.title) { store.applyPanelPreset(preset) }
                            .accessibilityIdentifier("panel-preset-\(preset.rawValue)")
                    }
                }
                Text(L("Minimal shows dates. Office adds events and tasks. Personal shows weather and almanac. Pomodoro stays independent."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
                ForEach(order, id: \.self) { module in
                    if module != .almanac || LocaleFeatureAvailability.showAlmanacFeatures {
                        let visibleOrder = order.filter { $0 != .almanac || LocaleFeatureAvailability.showAlmanacFeatures }
                        HStack {
                            Toggle(module.title, isOn: visibility(for: module))
                                .toggleStyle(.checkbox)
                            Spacer()
                            if module == .reminders && store.menuBarPreferences.showRemindersBoard {
                                Toggle(L("Expand on open"), isOn: Binding(
                                    get: { store.menuBarPreferences.boardDefaultExpanded },
                                    set: store.setBoardDefaultExpanded
                                ))
                                .toggleStyle(.checkbox)
                                .controlSize(.small)
                            }
                            moveButton(module, up: true, order: visibleOrder)
                            moveButton(module, up: false, order: visibleOrder)
                        }
                    }
                }
            }
            .padding(14)
        }
    }

    private func moveButton(_ module: PanelModule, up: Bool, order: [PanelModule]) -> some View {
        let offset = (order.firstIndex(of: module) ?? 0) + (up ? -1 : 1)
        let title = up ? L("Move Up") : L("Move Down")
        return Button {
            let all = store.menuBarPreferences.panelOrder
            guard order.indices.contains(offset),
                  let index = all.firstIndex(of: module),
                  let target = all.firstIndex(of: order[offset]) else { return }
            store.movePanelModule(module, by: target - index)
        } label: {
            Image(systemName: up ? "chevron.up" : "chevron.down")
        }
        .accessibilityLabel("\(title) \(module.title)")
        .controlSize(.small)
        .disabled(!order.indices.contains(offset))
    }

    private func visibility(for module: PanelModule) -> Binding<Bool> {
        Binding {
            let prefs = store.menuBarPreferences
            switch module {
            case .weather: return prefs.showWeather
            case .almanac: return prefs.showAlmanac
            case .pomodoro: return store.pomodoroPreferences.isEnabled
            case .events: return prefs.effectiveEventListMode != nil
            case .reminders: return prefs.showRemindersBoard
            }
        } set: { enabled in
            switch module {
            case .weather: store.setShowWeather(enabled)
            case .almanac: store.setShowAlmanac(enabled)
            case .pomodoro: store.setPomodoroEnabled(enabled)
            case .events:
                store.setShowEvents(enabled)
                store.setShowUpcomingSection(enabled)
            case .reminders: store.setShowRemindersBoard(enabled)
            }
        }
    }
}
