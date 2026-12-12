import Carbon.HIToolbox
import Combine
import Foundation

enum GlobalShortcutAction: String, CaseIterable {
    case togglePopover
    case newEvent
    case newReminder
    case joinMeeting

    fileprivate var defaultsKey: String { "globalShortcut.\(rawValue)" }
}

struct GlobalShortcut: Hashable {
    let keyCode: UInt32
    let modifiers: UInt32
    private let label: String

    // Carbon virtual key codes fit in the low byte. Use the same stable ID for persistence and routing.
    var id: UInt32 { (modifiers << 8) | keyCode }

    var title: String {
        let prefix = modifiers == optionKey ? "⌥" : modifiers == controlKey | optionKey ? "⌃⌥" : "⌥⌘"
        return prefix + (keyCode == kVK_Space ? L("Space") : label)
    }

    static let choices: [GlobalShortcut] = {
        let keys = [(kVK_Space, ""), (kVK_ANSI_C, "C"), (kVK_ANSI_N, "N"), (kVK_ANSI_R, "R"), (kVK_ANSI_J, "J")]
        let optionSpace = GlobalShortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey), label: "")
        return [optionSpace] + [controlKey | optionKey, optionKey | cmdKey].flatMap { modifiers in
            keys.map { GlobalShortcut(keyCode: UInt32($0.0), modifiers: UInt32(modifiers), label: $0.1) }
        }
    }()
}

@MainActor
final class GlobalShortcutController: ObservableObject {
    typealias Register = (GlobalShortcut, @escaping @MainActor () -> Void) -> AnyObject?

    var onAction: ((GlobalShortcutAction) -> Void)?
    @Published private(set) var shortcuts: [GlobalShortcutAction: GlobalShortcut] = [:]
    @Published private(set) var unavailable: [GlobalShortcutAction: GlobalShortcut] = [:]

    private let userDefaults: UserDefaults
    private let register: Register
    private var registrations: [GlobalShortcutAction: AnyObject] = [:]
    private var isRunning = false

    init(
        userDefaults: UserDefaults = .standard,
        register: @escaping Register = { CarbonShortcut($0, perform: $1) }
    ) {
        self.userDefaults = userDefaults
        self.register = register
        for action in GlobalShortcutAction.allCases {
            let id = userDefaults.integer(forKey: action.defaultsKey)
            shortcuts[action] = GlobalShortcut.choices.first { $0.id == id }
        }
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        for action in GlobalShortcutAction.allCases {
            if let shortcut = shortcuts[action] {
                activate(shortcut, for: action)
            }
        }
    }

    func stop() {
        isRunning = false
        registrations.removeAll()
        unavailable.removeAll()
    }

    func setShortcut(_ shortcut: GlobalShortcut?, for action: GlobalShortcutAction) {
        if let shortcut {
            guard !shortcuts.contains(where: { $0.key != action && $0.value == shortcut }) else {
                unavailable[action] = shortcut
                return
            }
            if isRunning && !activate(shortcut, for: action) { return }
            userDefaults.set(Int(shortcut.id), forKey: action.defaultsKey)
        } else {
            registrations[action] = nil
            userDefaults.removeObject(forKey: action.defaultsKey)
        }
        shortcuts[action] = shortcut
        unavailable[action] = nil
    }

    @discardableResult
    private func activate(_ shortcut: GlobalShortcut, for action: GlobalShortcutAction) -> Bool {
        if shortcuts[action] == shortcut, registrations[action] != nil { return true }
        // Register first so a collision cannot silently disable the previous working shortcut.
        guard let registration = register(shortcut, { [weak self] in self?.onAction?(action) }) else {
            unavailable[action] = shortcut
            return false
        }
        registrations[action] = registration
        return true
    }
}

// The application event target delivers these callbacks on the main thread. No global
// key monitor or Accessibility permission is needed. The owner retains one token per binding.
private final class CarbonShortcut {
    private static let signature: OSType = 0x4350524F // CPRO
    private let id: UInt32
    private let perform: @MainActor () -> Void
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private var isPressed = false

    @MainActor
    init?(_ shortcut: GlobalShortcut, perform: @escaping @MainActor () -> Void) {
        id = shortcut.id
        self.perform = perform
        let target = GetApplicationEventTarget()
        var types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let installed = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let token = Unmanaged<CarbonShortcut>.fromOpaque(context).takeUnretainedValue()
            return token.handle(event)
        }, types.count, &types, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard installed == noErr else { return nil }
        let status = RegisterEventHotKey(
            shortcut.keyCode, shortcut.modifiers, EventHotKeyID(signature: Self.signature, id: id),
            target, OptionBits(kEventHotKeyExclusive), &hotKey
        )
        guard status == noErr else { return nil }
    }

    private func handle(_ event: EventRef) -> OSStatus {
        var received = EventHotKeyID()
        let status = GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            nil, MemoryLayout<EventHotKeyID>.size, nil, &received
        )
        guard status == noErr, received.signature == Self.signature, received.id == id else {
            return OSStatus(eventNotHandledErr)
        }
        let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
        if pressed && !isPressed {
            isPressed = true
            MainActor.assumeIsolated { [perform] in perform() }
        } else if !pressed {
            isPressed = false
        }
        return noErr
    }

    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }
}
