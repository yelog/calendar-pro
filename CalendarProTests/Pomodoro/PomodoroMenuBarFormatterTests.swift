import XCTest
@testable import CalendarPro

final class PomodoroMenuBarFormatterTests: XCTestCase {
    func testIdleStateHasNoSuffixOrTooltip() {
        XCTAssertNil(PomodoroMenuBarFormatter.suffix(for: .idle))
        XCTAssertNil(PomodoroMenuBarFormatter.tooltip(for: .idle))
    }

    func testDisabledPreferencesReturnNoSuffix() {
        let state = makeState(phase: .focus, remainingSeconds: 90)
        let preferences = PomodoroPreferences(isEnabled: false, menuBarStyle: .countdown, reminders: .default)

        XCTAssertNil(PomodoroMenuBarFormatter.suffix(for: state, preferences: preferences))
    }

    func testFocusStateReturnsTomatoCountdownSuffix() {
        let state = makeState(phase: .focus, remainingSeconds: 18 * 60 + 42)
        let preferences = PomodoroPreferences(isEnabled: true, menuBarStyle: .countdown, reminders: .default)

        XCTAssertEqual(PomodoroMenuBarFormatter.suffix(for: state, preferences: preferences), "🍅18:42")
    }

    func testBreakStateReturnsLocalizedChineseSuffix() {
        let state = makeState(phase: .shortBreak, remainingSeconds: 4 * 60 + 31)
        let preferences = PomodoroPreferences(isEnabled: true, menuBarStyle: .countdown, reminders: .default)

        XCTAssertEqual(PomodoroMenuBarFormatter.suffix(for: state, preferences: preferences, languageCode: "zh"), "休04:31")
    }

    func testBreakStateReturnsEnglishSuffix() {
        let state = makeState(phase: .longBreak, remainingSeconds: 14 * 60 + 3)
        let preferences = PomodoroPreferences(isEnabled: true, menuBarStyle: .countdown, reminders: .default)

        XCTAssertEqual(PomodoroMenuBarFormatter.suffix(for: state, preferences: preferences, languageCode: "en"), "Br 14:03")
    }

    func testProgressStyleReturnsProgressBarSuffix() {
        let state = makeState(
            phase: .focus,
            remainingSeconds: PomodoroTimerController.focusDuration / 2,
            totalSeconds: PomodoroTimerController.focusDuration
        )
        let preferences = PomodoroPreferences(isEnabled: true, menuBarStyle: .progress, reminders: .default)

        XCTAssertEqual(PomodoroMenuBarFormatter.suffix(for: state, preferences: preferences), "🍅▰▰▱▱ 13m")
    }

    func testPieStyleShowsTheElapsedQuarterAndBreakPhase() {
        let preferences = PomodoroPreferences(isEnabled: true, menuBarStyle: .pie, reminders: .default)
        for (index, mark) in ["○", "◔", "◑", "◕", "●"].enumerated() {
            let state = makeState(phase: .shortBreak, remainingSeconds: 240 - index * 60, totalSeconds: 240)
            XCTAssertEqual(
                PomodoroMenuBarFormatter.suffix(for: state, preferences: preferences, languageCode: "zh"),
                "休\(mark) \(4 - index)m"
            )
        }
        let state = makeState(phase: .focus, remainingSeconds: 150, totalSeconds: 300)
        XCTAssertEqual(PomodoroMenuBarFormatter.suffix(for: state, preferences: preferences), "🍅◑ 3m")
    }

    func testProgressBarDoesNotJumpToOneQuarterOnTheFirstTickOrMixLanguages() {
        let state = makeState(phase: .longBreak, remainingSeconds: 899, totalSeconds: 900)
        let preferences = PomodoroPreferences(isEnabled: true, menuBarStyle: .progress, reminders: .default)
        XCTAssertEqual(
            PomodoroMenuBarFormatter.suffix(for: state, preferences: preferences, languageCode: "en"),
            "Br ▱▱▱▱ 15m"
        )
    }

    func testPausedStateKeepsPhaseAndTimeInTooltipAndAccessibilityLabelInEveryStyle() {
        for (phase, name) in [
            (PomodoroTimerController.Phase.focus, L("Focus paused")),
            (.shortBreak, L("Short break paused")), (.longBreak, L("Long break paused"))
        ] {
            var state = makeState(phase: phase, remainingSeconds: 91)
            state.isPaused = true
            for style in PomodoroMenuBarStyle.allCases {
                let preferences = PomodoroPreferences(isEnabled: true, menuBarStyle: style, reminders: .default)
                let suffix = PomodoroMenuBarFormatter.suffix(for: state, preferences: preferences)
                XCTAssertTrue(suffix?.hasPrefix("Ⅱ ") == true)
                XCTAssertEqual(PomodoroMenuBarFormatter.suffix(
                    for: state, preferences: preferences, prioritizeEvent: true
                ), "Ⅱ")
            }
            XCTAssertEqual(PomodoroMenuBarFormatter.tooltip(for: state), "\(name) · 01:31")
            XCTAssertEqual(
                PomodoroMenuBarFormatter.accessibilityText(for: state),
                LF("%@, %d min %d sec remaining", name, 1, 31)
            )
        }
        XCTAssertNil(PomodoroMenuBarFormatter.accessibilityText(for: .idle))
    }

    func testSleepReviewShowsElapsedTimeInsteadOfAnExpiredCountdown() {
        var state = makeState(phase: .focus, remainingSeconds: 900)
        state.isPaused = true
        state.needsSleepReview = true
        let preferences = PomodoroPreferences(isEnabled: true, menuBarStyle: .countdown, reminders: .default)
        XCTAssertEqual(PomodoroMenuBarFormatter.suffix(for: state, preferences: preferences, languageCode: "zh"), "待确认")
        XCTAssertEqual(PomodoroMenuBarFormatter.suffix(for: state, preferences: preferences, languageCode: "en"), "Review")
        let review = L("Timer ended during sleep") + " · " + LF("Focused for %d min %d sec", 10, 0)
        XCTAssertEqual(PomodoroMenuBarFormatter.tooltip(for: state), review)
        XCTAssertEqual(PomodoroMenuBarFormatter.accessibilityText(for: state), review)
    }

    func testImminentEventHidesTheCompetingCountdownButKeepsThePhase() {
        let preferences = PomodoroPreferences(isEnabled: true, menuBarStyle: .countdown, reminders: .default)
        let focus = makeState(phase: .focus, remainingSeconds: 90)
        let rest = makeState(phase: .longBreak, remainingSeconds: 90)
        XCTAssertEqual(PomodoroMenuBarFormatter.suffix(
            for: focus, preferences: preferences, prioritizeEvent: true
        ), "🍅")
        XCTAssertEqual(PomodoroMenuBarFormatter.suffix(
            for: rest, preferences: preferences, languageCode: "en", prioritizeEvent: true
        ), "Br")
    }

    func testTooltipIncludesPhaseAndRemainingTime() {
        let state = makeState(phase: .focus, remainingSeconds: 90)

        XCTAssertEqual(PomodoroMenuBarFormatter.tooltip(for: state), "专注中 · 01:30")
    }

    private func makeState(
        phase: PomodoroTimerController.Phase,
        remainingSeconds: Int,
        totalSeconds: Int = PomodoroTimerController.focusDuration
    ) -> PomodoroTimerController.State {
        PomodoroTimerController.State(
            phase: phase,
            remainingSeconds: remainingSeconds,
            totalSeconds: totalSeconds,
            completedFocusCount: 0,
            isPaused: false
        )
    }
}
