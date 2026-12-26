import SwiftUI

struct PanelLayoutSettings: View {
    @ObservedObject var store: SettingsStore
    @EnvironmentObject private var navigation: SettingsNavigation
    @State private var pending: PanelPresetChange?
    @State private var applied: PanelPresetChange?
    @State private var undoFailed = false

    private var preferences: MenuBarPreferences { store.menuBarPreferences }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                presets.settingsTarget("presets")
                modules.settingsTarget("modules")
                GeneralSettingsSection(L("Panel footer")) {
                    GeneralSettingsRow(
                        title: L("提醒清单"),
                        description: L("Opens a separate window from the bottom of the calendar.")
                    ) {
                        destination(L("提醒清单"), state: preferences.showRemindersBoard ? L("Shown") : L("Hidden")) {
                            navigation.open(.reminders, from: "panelFooter")
                        }
                    }
                }
                .settingsTarget("panelFooter")
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .sheet(item: $pending) { change in
            presetConfirmation(PanelPresetChange(preset: change.preset, previous: preferences))
        }
    }

    private var presets: some View {
        GeneralSettingsSection(L("Presets")) {
            HStack(spacing: 8) {
                ForEach(PanelPreset.allCases, id: \.self) { preset in
                    let change = PanelPresetChange(preset: preset, previous: preferences)
                    let matches = change.changes.isEmpty
                    if preset != .minimal { Divider().frame(height: 56) }
                    Button {
                        pending = change
                    } label: {
                        HStack(spacing: 9) {
                            thumbnail(for: preset)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 4) {
                                    Text(preset.title).fontWeight(.medium)
                                    if matches {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                                    }
                                }
                                Text(preset.summary).font(.callout).foregroundStyle(.secondary)
                            }
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                        .padding(.horizontal, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(matches)
                    .accessibilityIdentifier("panel-preset-\(preset.rawValue)")
                    .accessibilityValue(matches ? L("Current layout") : L("Preview changes"))
                }
            }
            .padding(.vertical, 10)
            if let applied {
                HStack {
                    Text(LF("Applied the %@ layout", applied.preset.title))
                    Spacer()
                    Button(L("Undo")) {
                        undoFailed = !store.undoPanelPreset(applied.preset, previous: applied.previous)
                        self.applied = nil
                    }
                    .accessibilityIdentifier("panel-undo-preset")
                }
                .padding(.bottom, 10)
            } else if undoFailed {
                Text(L("Layout settings changed again. Your recent changes were kept."))
                    .foregroundStyle(.orange)
                    .padding(.bottom, 10)
            }
        }
        .overlay(alignment: .topTrailing) {
            Text(L("Preview before applying. Pomodoro and selected sources stay unchanged."))
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func thumbnail(for preset: PanelPreset) -> some View {
        let accent = Color.accentColor
        return Canvas { context, size in
            let margin: CGFloat = 5
            let width = size.width - 2 * margin
            context.fill(Path(CGRect(x: margin, y: margin, width: width, height: 3)), with: .color(accent))
            let spacing: CGFloat = preset == .minimal ? 7 : 5
            for row in 0..<5 {
                for column in 0..<7 {
                    let x = margin + width * (CGFloat(column) + 0.5) / 7
                    let y = 12 + CGFloat(row) * spacing
                    let dot = CGRect(x: x - 1.3, y: y - 1.3, width: 2.6, height: 2.6)
                    context.fill(Path(ellipseIn: dot), with: .color(.secondary.opacity(0.6)))
                }
            }
            guard preset != .minimal else { return }
            let colors: [Color] = preset == .office ? [accent, .red] : [.blue, .orange]
            for (row, color) in colors.enumerated() {
                let rect = CGRect(x: margin, y: 36 + CGFloat(row) * 7, width: width, height: 4)
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color.opacity(0.4)))
            }
        }
        .frame(width: 54, height: 52)
        .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.separator, lineWidth: 0.5) }
        .accessibilityHidden(true)
    }

    private func presetConfirmation(_ change: PanelPresetChange) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(LF("Apply the %@ layout?", change.preset.title)).font(.title2.bold())
            VStack(alignment: .leading, spacing: 8) {
                ForEach(change.changes, id: \.self) { line in
                    Text("•  \(line)")
                }
            }
            if change.removesSchedule {
                Label(L("With both views off, event notifications will have no calendar source."), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            Text(L("Pomodoro and selected sources stay unchanged."))
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(L("Cancel")) { pending = nil }
                    .keyboardShortcut(.cancelAction)
                Button(L("Apply layout")) {
                    store.applyPanelPreset(change.preset)
                    applied = change
                    undoFailed = false
                    pending = nil
                }
                .disabled(change.changes.isEmpty)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("panel-apply-preset")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .frame(width: 440)
    }

    private var modules: some View {
        GeneralSettingsSection(L("Below the calendar")) {
            SettingsOrderList(
                order: preferences.panelOrder.filter { $0 != .almanac || LocaleFeatureAvailability.showAlmanacFeatures },
                name: { $0.settingsTitle },
                save: store.reorderPanelModules
            ) { module in
                Label(module.settingsTitle, systemImage: module.settingsIcon)
                    .labelStyle(.titleAndIcon)
                Spacer()
                switch module {
                case .almanac:
                    Toggle(module.title, isOn: Binding(get: { preferences.showAlmanac }, set: store.setShowAlmanac))
                        .labelsHidden()
                        .toggleStyle(.switch)
                case .weather:
                    destination(module.title, state: preferences.showWeather ? L("Enabled") : L("Disabled")) {
                        navigation.open(.weather, from: "order-weather")
                    }
                case .pomodoro:
                    destination(module.title, state: store.pomodoroPreferences.isEnabled ? L("Enabled") : L("Disabled")) {
                        navigation.open(.pomodoro, from: "order-pomodoro")
                    }
                case .events:
                    destination(module.settingsTitle, state: eventState) {
                        navigation.open(.events, from: "order-events")
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            Text(L("Drag or use the arrows to reorder")).font(.callout).foregroundStyle(.secondary)
        }
    }

    private var eventState: String {
        switch (preferences.showEvents, preferences.showUpcomingSection) {
        case (true, true): L("Day and overview")
        case (true, false): L("Day only")
        case (false, true): L("Overview only")
        case (false, false): L("Disabled")
        }
    }

    private func destination(_ title: String, state: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(state)
                Image(systemName: "chevron.right").font(.caption)
            }
        }
        .buttonStyle(.link)
        .accessibilityLabel(title)
        .accessibilityValue(state)
    }
}

struct PanelPresetChange: Identifiable {
    let preset: PanelPreset
    let previous: MenuBarPreferences
    var id: String { preset.rawValue }

    var removesSchedule: Bool {
        preset != .office && previous.effectiveEventListMode != nil
    }

    var changes: [String] {
        var next = previous
        next.apply(preset)
        var changes: [String] = []
        func compare(_ field: KeyPath<MenuBarPreferences, Bool>, _ label: String) {
            guard previous[keyPath: field] != next[keyPath: field] else { return }
            changes.append(next[keyPath: field] ? LF("Enable %@", label) : LF("Disable %@", label))
        }
        compare(\.showEvents, L("Event View Day"))
        compare(\.showUpcomingSection, L("Event View Overview"))
        compare(\.showRemindersBoard, L("提醒清单"))
        compare(\.showWeather, L("Weather"))
        compare(\.showAlmanac, L("Almanac"))
        compare(\.showCalendarEvents, L("Calendar events"))
        compare(\.showReminders, L("Reminders"))
        compare(\.showUpcomingIndicator, L("Menu bar event indicator"))
        if previous.eventListMode != next.eventListMode {
            changes.append(L("Switch the calendar to Day view"))
        }
        if previous.panelOrder != next.panelOrder {
            changes.append(LF("Order: %@", next.panelOrder.map(\.settingsTitle).joined(separator: " → ")))
        }
        return changes
    }
}

private extension PanelPreset {
    var summary: String {
        switch self {
        case .minimal: L("Calendar only")
        case .office: L("Events and lists")
        case .personal: LocaleFeatureAvailability.showAlmanacFeatures ? L("Weather and almanac") : L("Weather")
        }
    }
}

private extension PanelModule {
    var settingsTitle: String { self == .events ? L("Schedule Views") : title }

    var settingsIcon: String {
        switch self {
        case .weather: "cloud.sun"
        case .almanac: "moon.stars"
        case .pomodoro: "timer"
        case .events: "calendar.badge.clock"
        }
    }
}

/// The handle and arrow buttons use the same insertion order. Only accept drags from this list.
struct SettingsOrderList<Item: Hashable & RawRepresentable, Content: View>: View where Item.RawValue == String {
    let order: [Item]
    let name: (Item) -> String
    let save: ([Item]) -> Void
    @ViewBuilder let content: (Item) -> Content
    @State private var dragScope = UUID().uuidString
    @State private var dropTarget: Item?

    var body: some View {
        ForEach(order, id: \.self) { item in
            if item != order.first { Divider() }
            HStack(spacing: 12) {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 30)
                    .contentShape(Rectangle())
                    .draggable(dragScope + item.rawValue) {
                        Label(name(item), systemImage: "line.3.horizontal").padding(8)
                    }
                    .focusable()
                    .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                        guard let index = order.firstIndex(of: item) else { return .ignored }
                        move(from: index, to: index + (press.key == .upArrow ? -1 : 1))
                        return .handled
                    }
                    .help(L("Drag or use the arrows to reorder"))
                    .accessibilityLabel(name(item))
                    .accessibilityHint(L("Drag or use the arrows to reorder"))
                content(item)
                HStack(spacing: 4) {
                    moveButton(item, up: true)
                    moveButton(item, up: false)
                }
            }
            .frame(minHeight: 44)
            .background(dropTarget == item ? Color.accentColor.opacity(0.12) : .clear, in: .rect(cornerRadius: 6))
            .contentShape(Rectangle())
            .dropDestination(for: String.self) { values, _ in
                guard values.count == 1,
                      let source = order.firstIndex(where: { dragScope + $0.rawValue == values.first }),
                      let target = order.firstIndex(of: item) else { return false }
                move(from: source, to: target)
                return true
            } isTargeted: { over in
                if over { dropTarget = item } else if dropTarget == item { dropTarget = nil }
            }
            .settingsTarget("order-\(item.rawValue)")
        }
    }

    private func moveButton(_ item: Item, up: Bool) -> some View {
        let title = "\(up ? L("Move Up") : L("Move Down")) \(name(item))"
        return Button {
            guard let index = order.firstIndex(of: item) else { return }
            move(from: index, to: index + (up ? -1 : 1))
        } label: {
            Image(systemName: up ? "chevron.up" : "chevron.down")
                .frame(width: 22, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(title)
        .accessibilityLabel(title)
        .disabled(up ? item == order.first : item == order.last)
    }

    private func move(from source: Int, to target: Int) {
        guard order.indices.contains(target), source != target else { return }
        var updated = order
        let moved = updated.remove(at: source)
        updated.insert(moved, at: target)
        save(updated)
    }
}
