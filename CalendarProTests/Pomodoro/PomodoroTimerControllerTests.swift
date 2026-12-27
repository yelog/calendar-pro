import XCTest
import EventKit
@testable import CalendarPro

@MainActor
final class PomodoroTimerControllerTests: XCTestCase {
    private let eventStore = EKEventStore()
    private let start = Date(timeIntervalSince1970: 9 * 3600)

    func testInitialStateIsIdle() {
        let controller = makeController()

        XCTAssertEqual(controller.state, .idle)
    }

    func testStartFocusCreatesTwentyFiveMinuteSession() {
        let controller = makeController()

        controller.startFocus()

        XCTAssertEqual(controller.state.phase, .focus)
        XCTAssertEqual(controller.state.remainingSeconds, 25 * 60)
        XCTAssertEqual(controller.state.totalSeconds, 25 * 60)
        XCTAssertEqual(controller.state.completedFocusCount, 0)
        XCTAssertFalse(controller.state.isPaused)
    }

    func testLegacyPreferencesUseDefaultDurationsAndCustomDurationsRoundTrip() throws {
        let data = Data(#"{"isEnabled":true,"menuBarStyle":"pie","reminders":{"notificationsEnabled":false,"soundEnabled":true}}"#.utf8)
        var prefs = try JSONDecoder().decode(PomodoroPreferences.self, from: data)
        XCTAssertTrue(prefs.isEnabled)
        XCTAssertEqual(prefs.menuBarStyle, .pie)
        XCTAssertFalse(prefs.reminders.notificationsEnabled)
        XCTAssertEqual(prefs.focusMinutes, 25)
        XCTAssertEqual(prefs.shortBreakMinutes, 5)
        XCTAssertEqual(prefs.longBreakMinutes, 15)
        prefs.setDuration(45, for: .focus)
        prefs.setDuration(-4, for: .shortBreak)
        prefs.setDuration(90, for: .longBreak)
        XCTAssertEqual(prefs.shortBreakMinutes, 1)
        XCTAssertEqual(prefs.longBreakMinutes, 60)
        let encoded = try JSONEncoder().encode(prefs)
        XCTAssertEqual(try JSONDecoder().decode(PomodoroPreferences.self, from: encoded), prefs)
    }

    func testCustomDurationsApplyAtPhaseBoundariesAndRecordRealMinutes() {
        let clock = PomodoroTimerTestClock(Date(timeIntervalSince1970: 0))
        let stats = makeStatsStore(now: { clock.value })
        var prefs = PomodoroPreferences.default
        prefs.setDuration(40, for: .focus)
        prefs.setDuration(7, for: .shortBreak)
        prefs.setDuration(20, for: .longBreak)
        let controller = PomodoroTimerController(
            now: { clock.value }, startsTimer: false, statsStore: stats, preferences: { prefs }
        )
        controller.startFocus()
        prefs.setDuration(35, for: .focus)
        XCTAssertEqual(controller.state.totalSeconds, 40 * 60)
        clock.value.addTimeInterval(40 * 60)
        controller.refresh()
        XCTAssertEqual(stats.summary(forRecentDays: 1).completedFocusMinutes, 40)
        XCTAssertEqual(controller.state.totalSeconds, 7 * 60)
        for _ in 0..<3 {
            controller.skip()
            XCTAssertEqual(controller.state.totalSeconds, 35 * 60)
            clock.value.addTimeInterval(35 * 60)
            controller.refresh()
        }
        XCTAssertEqual(controller.state.phase, .longBreak)
        XCTAssertEqual(controller.state.totalSeconds, 20 * 60)
    }

    func testShortFocusKeepsDeadlineAndExcludesDelayAndPauseFromStats() async {
        let clock = PomodoroTimerTestClock(start)
        let event = meeting(20)
        let stats = makeStatsStore(now: { clock.value })
        let reminders = SpyPomodoroReminderService()
        let controller = makeController(
            now: { clock.value }, statsStore: stats, reminderService: reminders, busy: { [event] }
        )
        controller.refreshPlan()
        clock.value.addTimeInterval(10)
        controller.startFocus(accepting: controller.plan)
        XCTAssertTrue(controller.state.endsAfterFocus)
        XCTAssertEqual(controller.state.remainingSeconds, 890)
        clock.value.addTimeInterval(120)
        controller.pause()
        clock.value.addTimeInterval(180)
        controller.resume()
        XCTAssertEqual(controller.state.endDate, start.addingTimeInterval(900))
        XCTAssertEqual(controller.state.remainingSeconds, 590)
        clock.value.addTimeInterval(590)
        controller.refresh()
        await Task.yield()
        XCTAssertEqual(controller.state.phase, .idle)
        XCTAssertEqual(controller.state.idleStatus, .completed(event))
        XCTAssertEqual(stats.summary(forRecentDays: 1).completedFocusSeconds, 710)
        XCTAssertEqual(stats.summary(forRecentDays: 1).focusStartedCount, 1)
        XCTAssertEqual(reminders.sentReminders.map(\.kind), [.shortFocusCompleted(event)])
    }

    func testScheduleExcludesExpiredAllDayAndInvalidEventsAndIncludesOngoingEvents() {
        let calendar = Calendar.gregorianMondayFirst
        func blocks(_ event: EKEvent) -> Bool {
            PomodoroSchedule.blocks(event, at: start, through: start.addingTimeInterval(1800), calendar: calendar)
        }
        let allDay = makeEvent(1)
        allDay.isAllDay = true
        let empty = makeEvent(3)
        empty.endDate = empty.startDate
        XCTAssertFalse(blocks(allDay))
        XCTAssertFalse(blocks(empty))
        XCTAssertFalse(blocks(makeEvent(-30)))
        XCTAssertFalse(blocks(makeEvent(31)))
        XCTAssertTrue(blocks(makeEvent(-5)))
        XCTAssertTrue(blocks(makeEvent(30)))
    }

    func testScheduleUsesEarliestBusyEventAndChecksPreparationEvenAtBoundary() {
        let end = start.addingTimeInterval(25 * 60)
        let schedule = PomodoroSchedule(busy: [meeting(27), meeting(25)])
        XCTAssertNil(schedule.limit(before: end, preparation: 0))
        XCTAssertEqual(schedule.limit(before: end, preparation: 5)?.deadline, start.addingTimeInterval(20 * 60))
        XCTAssertNil(PomodoroSchedule(busy: [meeting(30)]).limit(before: end, preparation: 5))
    }

    func testStaleOrTooShortPlanRequiresNewDecisionAndExplicitOverride() {
        let clock = PomodoroTimerTestClock(start)
        var busy: [EventAlertID]? = [meeting(20)]
        let controller = makeController(now: { clock.value }, busy: { busy })
        controller.refreshPlan()
        busy = [meeting(6)]
        controller.startFocus(accepting: controller.plan, override: true)
        XCTAssertEqual(controller.state, .idle)
        XCTAssertEqual(controller.plan?.canShorten, true)
        clock.value.addTimeInterval(1)
        controller.startFocus(accepting: controller.plan)
        XCTAssertEqual(controller.plan?.canShorten, false)
        XCTAssertEqual(controller.state, .idle)
        busy = nil
        controller.startFocus(accepting: controller.plan, override: true)
        XCTAssertEqual(controller.state, .idle)
        XCTAssertEqual(controller.plan?.checked, false)
        busy = [meeting(-1)]
        controller.refreshPlan()
        controller.startFocus(accepting: controller.plan)
        XCTAssertEqual(controller.state, .idle)
        controller.startFocus(accepting: controller.plan, override: true)
        XCTAssertEqual(controller.state.remainingSeconds, 25 * 60)
        XCTAssertNil(controller.changedLimit)
    }

    func testPausedFocusChecksScheduleAgainWithoutRecordingAnotherStart() {
        let clock = PomodoroTimerTestClock(start)
        let event = meeting(30)
        let stats = makeStatsStore(now: { clock.value })
        let controller = makeController(now: { clock.value }, statsStore: stats, busy: { [event] })
        controller.startFocus()
        clock.value.addTimeInterval(10 * 60)
        controller.pause()
        clock.value.addTimeInterval(6 * 60)
        controller.resume(accepting: controller.plan)
        XCTAssertTrue(controller.state.isPaused)
        controller.resume(accepting: controller.plan)
        XCTAssertEqual(controller.state.remainingSeconds, 9 * 60)
        XCTAssertEqual(controller.state.totalSeconds, 19 * 60)
        XCTAssertEqual(controller.state.boundEvent, event)
        XCTAssertEqual(stats.summary(forRecentDays: 1).focusStartedCount, 1)
    }

    func testKeepingOriginalCutoffAfterAnotherConflictDoesNotExtendPausedShortFocus() {
        let clock = PomodoroTimerTestClock(start)
        let original = meeting(20)
        var busy = [original]
        let controller = makeController(now: { clock.value }, busy: { busy })
        controller.refreshPlan()
        controller.startFocus(accepting: controller.plan)
        clock.value.addTimeInterval(120)
        controller.pause()
        clock.value.addTimeInterval(180)
        busy.append(meeting(17))
        controller.refreshPlan()
        XCTAssertEqual(controller.plan?.limit?.deadline, start.addingTimeInterval(12 * 60))
        XCTAssertEqual(controller.plan?.end, start.addingTimeInterval(15 * 60))
        controller.resume(accepting: controller.plan, override: true)
        XCTAssertEqual(controller.state.endDate, start.addingTimeInterval(15 * 60))
        XCTAssertEqual(controller.state.boundEvent, original)
        XCTAssertEqual(controller.state.remainingSeconds, 10 * 60)
        XCTAssertEqual(controller.state.totalSeconds, 12 * 60)
    }

    func testPausedShortFocusCannotResumePastItsDeadline() {
        let clock = PomodoroTimerTestClock(start)
        let stats = makeStatsStore(now: { clock.value })
        let event = meeting(20)
        let controller = makeController(now: { clock.value }, statsStore: stats, busy: { [event] })
        controller.refreshPlan()
        controller.startFocus(accepting: controller.plan)
        controller.pause()
        clock.value.addTimeInterval(16 * 60)
        controller.resume(accepting: controller.plan)
        XCTAssertTrue(controller.state.isPaused)
        XCTAssertEqual(stats.summary(forRecentDays: 1).completedFocusCount, 0)
    }

    func testRescheduleRequiresConsentAndCancellationDoesNotExtendShortFocus() async throws {
        let clock = PomodoroTimerTestClock(start)
        let reminders = SpyPomodoroReminderService()
        var busy: [EventAlertID] = []
        let controller = makeController(now: { clock.value }, reminderService: reminders, busy: { busy })
        controller.startFocus()
        clock.value.addTimeInterval(120)
        busy = [meeting(23)]
        controller.refreshPlan()
        let previous = try XCTUnwrap(controller.changedLimit)
        busy = [meeting(20)]
        controller.shortenRunningFocus(to: previous)
        XCTAssertEqual(controller.state.endDate, start.addingTimeInterval(25 * 60))
        controller.keepCurrentEnd()
        controller.refreshPlan()
        XCTAssertNil(controller.changedLimit)
        busy = [meeting(18)]
        controller.refreshPlan()
        controller.shortenRunningFocus(to: try XCTUnwrap(controller.changedLimit))
        XCTAssertEqual(controller.state.totalSeconds, 13 * 60)
        busy = []
        controller.refreshPlan()
        XCTAssertEqual(controller.state.endDate, start.addingTimeInterval(13 * 60))
        clock.value.addTimeInterval(11 * 60)
        controller.refresh()
        await Task.yield()
        XCTAssertEqual(controller.state.idleStatus, .completed(nil))
        XCTAssertEqual(reminders.sentReminders.map(\.kind), [.focusStopped])
    }

    func testTemporaryDurationAndReminderRespectScheduleAndClearAfterUse() {
        let clock = PomodoroTimerTestClock(start)
        let event = meeting(20)
        let controller = makeController(now: { clock.value }, busy: { [event] })
        controller.selectDuration(12)
        XCTAssertNil(controller.plan?.limit)
        controller.startFocus(accepting: controller.plan)
        XCTAssertEqual(controller.state.totalSeconds, 12 * 60)
        XCTAssertNil(controller.temporaryMinutes)
        controller.end()
        controller.startFromReminder("Draft")
        XCTAssertEqual(controller.state.phase, .idle)
        XCTAssertEqual(controller.reminderTitle, "Draft")
        XCTAssertEqual(controller.plan?.limit?.event, event)
        controller.startFocus(accepting: controller.plan)
        XCTAssertEqual(controller.state.totalSeconds, 15 * 60)
        controller.startFromReminder("Other")
        XCTAssertEqual(controller.reminderTitle, "Draft")
        controller.end()
        XCTAssertNil(controller.reminderTitle)
    }

    func testStartFocusRecordsStatsStarted() {
        let statsStore = makeStatsStore()
        let controller = makeController(statsStore: statsStore)

        controller.startFocus()

        XCTAssertEqual(statsStore.summary(forRecentDays: 1).focusStartedCount, 1)
    }

    func testCompletingEarlyFocusRoundStartsShortBreak() {
        let clock = PomodoroTimerTestClock(Date(timeIntervalSince1970: 0))
        let controller = makeController(now: { clock.value })

        controller.startFocus()
        clock.value = clock.value.addingTimeInterval(TimeInterval(PomodoroTimerController.focusDuration))
        controller.refresh()

        XCTAssertEqual(controller.state.phase, .shortBreak)
        XCTAssertEqual(controller.state.remainingSeconds, PomodoroTimerController.shortBreakDuration)
        XCTAssertEqual(controller.state.completedFocusCount, 1)
    }

    func testNaturalFocusCompletionRecordsCompletedStats() {
        let clock = PomodoroTimerTestClock(Date(timeIntervalSince1970: 0))
        let statsStore = makeStatsStore(now: { clock.value })
        let controller = makeController(now: { clock.value }, statsStore: statsStore)

        controller.startFocus()
        clock.value = clock.value.addingTimeInterval(TimeInterval(PomodoroTimerController.focusDuration))
        controller.refresh()

        XCTAssertEqual(statsStore.summary(forRecentDays: 1).completedFocusCount, 1)
        XCTAssertEqual(statsStore.summary(forRecentDays: 1).completedFocusMinutes, 25)
    }

    func testNaturalFocusCompletionSendsReminder() async {
        let clock = PomodoroTimerTestClock(Date(timeIntervalSince1970: 0))
        let reminderService = SpyPomodoroReminderService()
        let controller = makeController(now: { clock.value }, reminderService: reminderService)

        controller.startFocus()
        clock.value = clock.value.addingTimeInterval(TimeInterval(PomodoroTimerController.focusDuration))
        controller.refresh()
        await Task.yield()

        XCTAssertEqual(reminderService.sentReminders.map(\.kind), [.focusCompleted(nextPhase: .shortBreak)])
        XCTAssertEqual(reminderService.sentReminders.first?.preferences, .default)
    }

    func testFourthFocusRoundStartsLongBreakAndResetsRoundCycle() {
        let clock = PomodoroTimerTestClock(Date(timeIntervalSince1970: 0))
        let controller = makeController(now: { clock.value })

        controller.startFocus()
        for _ in 0..<3 {
            clock.value.addTimeInterval(25 * 60)
            controller.refresh()
            controller.skip()
        }

        clock.value.addTimeInterval(25 * 60)
        controller.refresh()

        XCTAssertEqual(controller.state.phase, .longBreak)
        XCTAssertEqual(controller.state.remainingSeconds, PomodoroTimerController.longBreakDuration)
        XCTAssertEqual(controller.state.completedFocusCount, 0)
    }

    func testDefaultWaitsForConfirmationAfterBreak() async throws {
        let clock = PomodoroTimerTestClock(start)
        let reminders = SpyPomodoroReminderService()
        let stats = makeStatsStore(now: { clock.value })
        let controller = makeController(now: { clock.value }, statsStore: stats, reminderService: reminders)
        controller.startFocus()
        clock.value.addTimeInterval(25 * 60)
        controller.refresh()
        clock.value.addTimeInterval(5 * 60)
        controller.refresh()
        await Task.yield()

        XCTAssertEqual(controller.state.idleStatus, .waiting)
        XCTAssertEqual(stats.summary(forRecentDays: 1).focusStartedCount, 1)
        let id = try XCTUnwrap(reminders.waitingBreakID)
        controller.startFocus(accepting: controller.plan)
        XCTAssertEqual(controller.state.phase, .focus)
        XCTAssertEqual(controller.state.completedFocusCount, 1)
        XCTAssertEqual(reminders.removedBreakIDs, [id])
        XCTAssertEqual(controller.handleBreakAction(.extendBreak, id: id), .ignored)
        XCTAssertEqual(controller.state.phase, .focus)
    }

    func testStartFromBreakNotificationUsesClickTimeAndCanOnlyRunOnce() async throws {
        let clock = PomodoroTimerTestClock(start)
        let reminders = SpyPomodoroReminderService()
        let stats = makeStatsStore(now: { clock.value })
        let controller = makeController(now: { clock.value }, statsStore: stats, reminderService: reminders)
        let id = try await finishOneCycle(controller, clock: clock, reminders: reminders)
        clock.value.addTimeInterval(73)
        XCTAssertEqual(controller.handleBreakAction(.startNextFocus, id: UUID()), .ignored)
        XCTAssertEqual(controller.handleBreakAction(.startNextFocus, id: id), .applied)
        XCTAssertEqual(controller.state.phase, .focus)
        XCTAssertEqual(controller.state.endDate, clock.value.addingTimeInterval(25 * 60))
        XCTAssertEqual(controller.state.completedFocusCount, 1)
        XCTAssertEqual(controller.handleBreakAction(.startNextFocus, id: id), .ignored)
        XCTAssertEqual(controller.handleBreakAction(.extendBreak, id: id), .ignored)
        XCTAssertEqual(reminders.removedBreakIDs, [id])
        XCTAssertEqual(stats.summary(forRecentDays: 1).focusStartedCount, 2)
    }

    func testExtendBreakRestartsFiveMinutesWithoutChangingCountsAndReplacesOldActions() async throws {
        let clock = PomodoroTimerTestClock(start)
        let reminders = SpyPomodoroReminderService()
        let stats = makeStatsStore(now: { clock.value })
        let controller = makeController(now: { clock.value }, statsStore: stats, reminderService: reminders)
        let id = try await finishOneCycle(controller, clock: clock, reminders: reminders)
        let before = stats.dailyStats
        clock.value.addTimeInterval(90)
        XCTAssertEqual(controller.handleBreakAction(.extendBreak, id: id), .applied)
        XCTAssertEqual(controller.state.phase, .shortBreak)
        XCTAssertEqual(controller.state.completedFocusCount, 1)
        XCTAssertEqual(controller.state.endDate, clock.value.addingTimeInterval(300))
        XCTAssertEqual(controller.state.remainingSeconds, 300)
        clock.value.addTimeInterval(300)
        controller.refresh()
        await Task.yield()
        let nextID = try XCTUnwrap(reminders.waitingBreakID)
        XCTAssertNotEqual(nextID, id)
        XCTAssertEqual(controller.handleBreakAction(.startNextFocus, id: id), .ignored)
        XCTAssertEqual(controller.state.idleStatus, .waiting)
        XCTAssertEqual(controller.handleBreakAction(.extendBreak, id: nextID), .applied)
        XCTAssertEqual(controller.state.remainingSeconds, 300)
        XCTAssertEqual(reminders.removedBreakIDs, [id, nextID])
        XCTAssertEqual(stats.dailyStats, before)
    }

    func testExtendingLongBreakKeepsItsPhaseAndUsesFiveMinutesInsteadOfConfiguredDuration() async throws {
        let clock = PomodoroTimerTestClock(start)
        let reminders = SpyPomodoroReminderService()
        let controller = makeController(now: { clock.value }, reminderService: reminders)
        controller.startFocus()
        for round in 1...4 {
            clock.value.addTimeInterval(25 * 60)
            controller.refresh()
            if round < 4 { controller.skip() }
        }
        clock.value.addTimeInterval(15 * 60)
        controller.refresh()
        await Task.yield()
        let id = try XCTUnwrap(reminders.waitingBreakID)
        XCTAssertEqual(controller.handleBreakAction(.extendBreak, id: id), .applied)
        XCTAssertEqual(controller.state.phase, .longBreak)
        XCTAssertEqual(controller.state.remainingSeconds, 300)
        XCTAssertEqual(controller.state.completedFocusCount, 0)
    }

    func testNotificationStartRequiresReviewOnNewConflictOrLossOfCalendar() async throws {
        for losesSource in [true, false] {
            let clock = PomodoroTimerTestClock(start)
            let reminders = SpyPomodoroReminderService()
            let stats = makeStatsStore(now: { clock.value })
            var busy: [EventAlertID]? = []
            let controller = makeController(
                now: { clock.value }, statsStore: stats, reminderService: reminders, busy: { busy }
            )
            let id = try await finishOneCycle(controller, clock: clock, reminders: reminders)
            busy = losesSource ? nil : [meeting(40)]
            XCTAssertEqual(controller.handleBreakAction(.startNextFocus, id: id), .needsReview)
            XCTAssertEqual(controller.state.idleStatus, .waiting)
            XCTAssertEqual(controller.plan?.checked, !losesSource)
            XCTAssertEqual(controller.plan?.limit?.deadline, losesSource ? nil : start.addingTimeInterval(35 * 60))
            XCTAssertEqual(controller.handleBreakAction(.extendBreak, id: id), .ignored)
            XCTAssertEqual(stats.summary(forRecentDays: 1).focusStartedCount, 1)
        }
    }

    func testBreakActionsDoNothingAfterDisablingNotificationsTimerOrEndingCycle() async throws {
        let clock = PomodoroTimerTestClock(start)
        let reminders = SpyPomodoroReminderService()
        var preferences = PomodoroPreferences.default
        preferences.isEnabled = true
        let controller = PomodoroTimerController(
            now: { clock.value }, startsTimer: false, reminderService: reminders,
            reminderPreferences: { preferences.reminders }, preferences: { preferences }
        )
        let id = try await finishOneCycle(controller, clock: clock, reminders: reminders)
        preferences.reminders.notificationsEnabled = false
        XCTAssertEqual(controller.handleBreakAction(.startNextFocus, id: id), .ignored)
        preferences.reminders.notificationsEnabled = true
        preferences.isEnabled = false
        XCTAssertEqual(controller.handleBreakAction(.extendBreak, id: id), .ignored)
        controller.end()
        preferences.isEnabled = true
        XCTAssertEqual(controller.handleBreakAction(.startNextFocus, id: id), .ignored)
        XCTAssertEqual(controller.state, .idle)
        XCTAssertEqual(reminders.removedBreakIDs, [id])
    }

    func testAutoStartWithoutCalendarStartsAndAnnouncesNextFocus() async {
        let clock = PomodoroTimerTestClock(Date(timeIntervalSince1970: 0))
        let reminderService = SpyPomodoroReminderService()
        let controller = makeController(now: { clock.value }, reminderService: reminderService, autoStart: true)

        controller.startFocus()
        clock.value = clock.value.addingTimeInterval(TimeInterval(PomodoroTimerController.focusDuration))
        controller.refresh()
        clock.value = clock.value.addingTimeInterval(TimeInterval(PomodoroTimerController.shortBreakDuration))
        controller.refresh()
        await Task.yield()

        XCTAssertEqual(controller.state.phase, .focus)
        XCTAssertEqual(controller.state.remainingSeconds, 25 * 60)
        XCTAssertEqual(controller.plan?.checked, false)
        XCTAssertEqual(
            reminderService.sentReminders.map(\.kind),
            [.focusCompleted(nextPhase: .shortBreak), .breakCompleted]
        )
    }

    func testAutomaticAndManualEndOfBreakRecheckUpcomingEventsAndLostSources() {
        let event = meeting(40)
        for manual in [true, false] {
            for losesSource in [true, false] {
                let clock = PomodoroTimerTestClock(start)
                var busy: [EventAlertID]? = [event]
                let controller = makeController(now: { clock.value }, autoStart: true, busy: { busy })
                controller.startFocus()
                clock.value.addTimeInterval(25 * 60)
                controller.refresh()
                if losesSource { busy = nil }
                if manual {
                    controller.skip()
                } else {
                    clock.value.addTimeInterval(5 * 60)
                    controller.refresh()
                }
                XCTAssertEqual(controller.state.phase, .idle)
                XCTAssertEqual(controller.state.idleStatus, .waiting)
                XCTAssertEqual(controller.plan?.checked, !losesSource)
                XCTAssertEqual(controller.plan?.limit?.deadline, losesSource ? nil : start.addingTimeInterval(35 * 60))
            }
        }
    }

    func testManualResumeAfterLosingCalendarAccessDoesNotAuthorizeAutomaticNextFocus() {
        let clock = PomodoroTimerTestClock(start)
        var busy: [EventAlertID]? = []
        let controller = makeController(now: { clock.value }, autoStart: true, busy: { busy })
        controller.startFocus()
        controller.pause()
        busy = nil
        controller.refreshPlan()
        XCTAssertEqual(controller.plan?.checked, false)
        controller.resume(accepting: controller.plan)
        XCTAssertFalse(controller.state.isPaused)
        clock.value.addTimeInterval(25 * 60)
        controller.refresh()
        XCTAssertEqual(controller.state.phase, .shortBreak)
        clock.value.addTimeInterval(5 * 60)
        controller.refresh()
        XCTAssertEqual(controller.state.phase, .idle)
        XCTAssertEqual(controller.state.idleStatus, .waiting)
    }

    func testCannotCompleteAnEmptySessionWhenSleepingImmediately() {
        let clock = PomodoroTimerTestClock(start)
        let stats = makeStatsStore(now: { clock.value })
        let controller = makeController(now: { clock.value }, statsStore: stats)
        controller.startFocus()
        controller.willSleep()
        clock.value.addTimeInterval(25 * 60)
        controller.didWake()
        controller.confirmBeforeSleep()
        XCTAssertTrue(controller.state.needsSleepReview)
        XCTAssertEqual(stats.summary(forRecentDays: 1).completedFocusCount, 0)
    }

    func testSleepAcrossDeadlineRequiresReviewAndOnlyCreditsTimeBeforeSleep() {
        let clock = PomodoroTimerTestClock(start)
        let stats = makeStatsStore(now: { clock.value })
        let controller = makeController(now: { clock.value }, statsStore: stats, autoStart: true)
        controller.startFocus()
        clock.value.addTimeInterval(360)
        controller.willSleep()
        clock.value.addTimeInterval(2 * 3600)
        controller.didWake()
        controller.resume()
        XCTAssertTrue(controller.state.needsSleepReview)
        XCTAssertTrue(controller.state.isPaused)
        XCTAssertEqual(stats.summary(forRecentDays: 1).completedFocusCount, 0)
        controller.confirmBeforeSleep()
        controller.confirmBeforeSleep()
        XCTAssertEqual(controller.state.idleStatus, .completed(nil))
        XCTAssertEqual(stats.summary(forRecentDays: 1).completedFocusSeconds, 360)
        XCTAssertEqual(stats.summary(forRecentDays: 1).focusStartedCount, 1)
    }

    func testBriefSleepExcludesTimeAsleepAndSleepingThroughBreakPreventsAutoStart() {
        let clock = PomodoroTimerTestClock(start)
        let stats = makeStatsStore(now: { clock.value })
        let controller = makeController(now: { clock.value }, statsStore: stats, autoStart: true)
        controller.startFocus()
        clock.value.addTimeInterval(10 * 60)
        controller.willSleep()
        clock.value.addTimeInterval(7 * 60)
        controller.didWake()
        XCTAssertEqual(controller.state.remainingSeconds, 8 * 60)
        clock.value.addTimeInterval(8 * 60)
        controller.refresh()
        XCTAssertEqual(stats.summary(forRecentDays: 1).completedFocusMinutes, 18)
        controller.willSleep()
        clock.value.addTimeInterval(20 * 60)
        controller.didWake()
        XCTAssertEqual(controller.state.idleStatus, .waiting)
        XCTAssertEqual(stats.summary(forRecentDays: 1).focusStartedCount, 1)
    }

    func testPauseAndResumePreserveRemainingSeconds() {
        let clock = PomodoroTimerTestClock(Date(timeIntervalSince1970: 0))
        let controller = makeController(now: { clock.value })

        controller.startFocus()
        clock.value = clock.value.addingTimeInterval(60)
        controller.pause()
        let pausedRemaining = controller.state.remainingSeconds
        clock.value = clock.value.addingTimeInterval(300)
        controller.resume()
        controller.refresh()

        XCTAssertEqual(pausedRemaining, PomodoroTimerController.focusDuration - 60)
        XCTAssertEqual(controller.state.remainingSeconds, pausedRemaining)
        XCTAssertFalse(controller.state.isPaused)
    }

    func testSkippedSessionsDoNotAdvanceLongBreakCounter() {
        let clock = PomodoroTimerTestClock(start)
        let controller = makeController(now: { clock.value })

        controller.startFocus()
        for _ in 0..<3 {
            controller.skip()
            XCTAssertEqual(controller.state.phase, .shortBreak)
            XCTAssertEqual(controller.state.completedFocusCount, 0)
            controller.skip()
        }
        clock.value.addTimeInterval(25 * 60)
        controller.refresh()
        XCTAssertEqual(controller.state.phase, .shortBreak)
        XCTAssertEqual(controller.state.completedFocusCount, 1)
    }

    func testSkipFocusRecordsSkippedStats() {
        let statsStore = makeStatsStore()
        let controller = makeController(statsStore: statsStore)

        controller.startFocus()
        controller.skip()

        XCTAssertEqual(statsStore.summary(forRecentDays: 1).focusSkippedCount, 1)
        XCTAssertEqual(statsStore.summary(forRecentDays: 1).completedFocusCount, 0)
    }

    func testSkipDoesNotSendReminder() async {
        let reminderService = SpyPomodoroReminderService()
        let controller = makeController(reminderService: reminderService)

        controller.startFocus()
        controller.skip()
        await Task.yield()

        XCTAssertTrue(reminderService.sentReminders.isEmpty)
    }

    func testSkipBreakAdvancesToFocus() {
        let controller = makeController()

        controller.startFocus()
        controller.skip()
        controller.skip()

        XCTAssertEqual(controller.state.phase, .focus)
        XCTAssertEqual(controller.state.completedFocusCount, 0)
    }

    func testSkipBreakDoesNotRecordSkippedFocus() {
        let statsStore = makeStatsStore()
        let controller = makeController(statsStore: statsStore)

        controller.startFocus()
        controller.skip()
        controller.skip()

        XCTAssertEqual(statsStore.summary(forRecentDays: 1).focusSkippedCount, 1)
    }

    func testEndResetsToIdle() {
        let controller = makeController()

        controller.startFocus()
        controller.end()

        XCTAssertEqual(controller.state, .idle)
    }

    func testEndFocusRecordsInterruptedStats() {
        let statsStore = makeStatsStore()
        let controller = makeController(statsStore: statsStore)

        controller.startFocus()
        controller.end()

        XCTAssertEqual(statsStore.summary(forRecentDays: 1).focusInterruptedCount, 1)
        XCTAssertEqual(statsStore.summary(forRecentDays: 1).completedFocusCount, 0)
    }

    func testEndDoesNotSendReminder() async {
        let reminderService = SpyPomodoroReminderService()
        let controller = makeController(reminderService: reminderService)

        controller.startFocus()
        controller.end()
        await Task.yield()

        XCTAssertTrue(reminderService.sentReminders.isEmpty)
    }

    private func finishOneCycle(
        _ controller: PomodoroTimerController, clock: PomodoroTimerTestClock, reminders: SpyPomodoroReminderService
    ) async throws -> UUID {
        controller.startFocus()
        clock.value.addTimeInterval(25 * 60)
        controller.refresh()
        clock.value.addTimeInterval(5 * 60)
        controller.refresh()
        await Task.yield()
        XCTAssertEqual(controller.state.idleStatus, .waiting)
        return try XCTUnwrap(reminders.waitingBreakID)
    }

    private func makeEvent(_ minutes: Int) -> EKEvent {
        let event = EKEvent(eventStore: eventStore)
        event.startDate = start.addingTimeInterval(TimeInterval(minutes * 60))
        event.endDate = event.startDate.addingTimeInterval(30 * 60)
        event.timeZone = .gmt
        return event
    }

    private func meeting(_ minutes: Int) -> EventAlertID {
        EventAlertID(event: makeEvent(minutes), calendar: .gregorianMondayFirst)
    }

    private func makeController(
        now: @escaping () -> Date = Date.init,
        statsStore: PomodoroStatsStore? = nil,
        reminderService: PomodoroReminderServicing? = nil,
        autoStart: Bool = false,
        busy: @escaping () -> [EventAlertID]? = { nil }
    ) -> PomodoroTimerController {
        var preferences = PomodoroPreferences.default
        preferences.isEnabled = true
        preferences.autoStartNextFocus = autoStart
        return PomodoroTimerController(
            now: now,
            startsTimer: false,
            statsStore: statsStore,
            reminderService: reminderService,
            preferences: { preferences },
            schedule: { _, end in PomodoroSchedule(busy: busy()?.filter { $0.start <= end }) }
        )
    }

    private func makeStatsStore(now: @escaping () -> Date = Date.init) -> PomodoroStatsStore {
        let suiteName = "PomodoroTimerControllerTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return PomodoroStatsStore(userDefaults: defaults, calendar: calendar, now: now)
    }
}

private final class SpyPomodoroReminderService: PomodoroReminderServicing {
    private(set) var sentReminders: [(kind: PomodoroReminderKind, preferences: PomodoroReminderPreferences)] = []
    private(set) var removedBreakIDs: [UUID] = []

    var waitingBreakID: UUID? {
        guard case .breakWaiting(let id) = sentReminders.last?.kind else { return nil }
        return id
    }

    func removeBreakReminder(_ id: UUID) {
        removedBreakIDs.append(id)
    }

    func authorizationStatus() async -> PomodoroNotificationAuthorizationStatus {
        .authorized
    }

    func requestAuthorization() async -> Bool {
        true
    }

    func sendReminder(_ kind: PomodoroReminderKind, preferences: PomodoroReminderPreferences) async {
        sentReminders.append((kind, preferences))
    }
}

private final class PomodoroTimerTestClock {
    var value: Date

    init(_ value: Date) {
        self.value = value
    }
}
