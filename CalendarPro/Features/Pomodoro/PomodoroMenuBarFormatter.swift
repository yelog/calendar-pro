import Foundation

extension MenuBarEventIndicator {
    var prioritizesEventTime: Bool {
        guard countdownText != nil, let first = events.first else { return false }
        return (1...5).contains(first.minutesUntilStart) || first.justStarted
    }
}

enum PomodoroMenuBarFormatter {
    static func suffix(
        for state: PomodoroTimerController.State,
        preferences: PomodoroPreferences = .default,
        languageCode: String = AppLocalization.languageCode,
        prioritizeEvent: Bool = false
    ) -> String? {
        guard preferences.isEnabled, state.isActive else { return nil }
        if state.needsSleepReview { return languageCode == "zh" ? "待确认" : "Review" }

        let symbol: String
        if state.isPaused {
            symbol = "Ⅱ"
        } else if state.phase == .focus {
            symbol = "🍅"
        } else {
            symbol = languageCode == "zh" ? "休" : "Br"
        }
        guard !prioritizeEvent else { return symbol }

        let prefix = symbol == "Br" || state.isPaused ? symbol + " " : symbol
        let minutes = Int(ceil(Double(max(0, state.remainingSeconds)) / 60))
        switch preferences.menuBarStyle {
        case .countdown:
            return prefix + timeText(seconds: state.remainingSeconds)
        case .progress, .pie:
            // Quantize the elapsed fraction to the nearest quarter. One tick
            // after starting must not look like a quarter of a session.
            let quarters = Int((state.progress * 4).rounded())
            let mark = preferences.menuBarStyle == .pie
                ? ["○", "◔", "◑", "◕", "●"][quarters]
                : String(repeating: "▰", count: quarters) + String(repeating: "▱", count: 4 - quarters)
            return "\(prefix)\(mark) \(minutes)m"
        }
    }

    static func tooltip(for state: PomodoroTimerController.State) -> String? {
        guard state.isActive else { return nil }
        if state.needsSleepReview {
            return L("Timer ended during sleep") + " · " + LF("Focused for %d min %d sec", state.elapsed / 60, state.elapsed % 60)
        }
        return "\(phaseText(for: state)) · \(timeText(seconds: state.remainingSeconds))"
    }

    static func accessibilityText(for state: PomodoroTimerController.State) -> String? {
        guard state.isActive else { return nil }
        if state.needsSleepReview { return tooltip(for: state) }
        let seconds = max(0, state.remainingSeconds)
        return LF("%@, %d min %d sec remaining", phaseText(for: state), seconds / 60, seconds % 60)
    }

    static func timeText(seconds: Int) -> String {
        let clamped = max(0, seconds)
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }

    private static func phaseText(for state: PomodoroTimerController.State) -> String {
        switch state.phase {
        case .idle:
            return L("Pomodoro")
        case .focus:
            return state.isPaused ? L("Focus paused") : L("Focusing")
        case .shortBreak:
            return state.isPaused ? L("Short break paused") : L("Short Break")
        case .longBreak:
            return state.isPaused ? L("Long break paused") : L("Long Break")
        }
    }
}
