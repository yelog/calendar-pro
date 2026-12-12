import AppKit
import EventKit
import XCTest
@testable import CalendarPro

final class UpcomingEventMonitorTests: XCTestCase {
    private let store = EKEventStore()
    private let now = ISO8601DateFormatter().date(from: "2026-12-31T15:55:00Z")!
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    private func makeEvent(
        _ title: String = "Review",
        inMinutes: Int = 5,
        duration: Int = 30,
        link: String? = "https://meet.google.com/abc-defg-hij"
    ) -> EKEvent {
        let event = EKEvent(eventStore: store)
        event.calendar = EKCalendar(for: .event, eventStore: store)
        event.calendar.color = .systemGreen
        event.title = title
        event.startDate = now.addingTimeInterval(TimeInterval(inMinutes * 60))
        event.endDate = event.startDate.addingTimeInterval(TimeInterval(duration * 60))
        event.timeZone = .gmt
        event.url = link.flatMap { URL(string: $0) }
        return event
    }

    func testOverviewOnlyUsesOverviewFiltersButSwitchingTabsKeepsDayFilters() throws {
        var preferences = MenuBarPreferences.default
        preferences.enabledCalendarIDs = ["day"]
        preferences.upcomingEnabledCalendarIDs = ["overview"]
        preferences.upcomingIncludeReminders = false
        preferences.eventListMode = .overview
        XCTAssertEqual(MenuBarEventSources(preferences)?.calendarIDs, ["day"])
        preferences.showEvents = false
        let overview = try XCTUnwrap(MenuBarEventSources(preferences))
        XCTAssertEqual(overview.calendarIDs, ["overview"])
        XCTAssertNil(overview.reminderIDs)
        preferences.showUpcomingSection = false
        XCTAssertNil(MenuBarEventSources(preferences))
        preferences.showUpcomingSection = true
        preferences.showUpcomingIndicator = false
        XCTAssertNil(MenuBarEventSources(preferences))
    }

    func testReminderWindowIncludesMidnightInApplicationZone() throws {
        XCTAssertEqual(MenuBarEventSources.queryDays(at: now, minutes: 4, calendar: calendar).count, 1)
        let days = MenuBarEventSources.queryDays(at: now, minutes: 5, calendar: calendar)
        XCTAssertEqual(days, [calendar.startOfDay(for: now), now.addingTimeInterval(300)])
        var preferences = MenuBarPreferences.default
        preferences.upcomingReminderMinutes = 5
        let indicator = try XCTUnwrap(MenuBarEventIndicator.make(
            items: [.event(makeEvent()), .event(makeEvent(inMinutes: 6))],
            now: now, calendar: calendar, preferences: preferences
        ))
        XCTAssertEqual(indicator.count, 1)
        XCTAssertEqual(indicator.meetings.first?.timeText, "00:00")
        XCTAssertEqual(indicator.meetings.first?.dayText, CalendarDayDisplayMetadata.selectedDaySummaryTitle(
            for: days[1], calendar: calendar, locale: AppLocalization.locale
        ))
        XCTAssertEqual(indicator.meetings.first?.minutesUntilStart, 5)
        XCTAssertNil(indicator.countdownText)
    }

    func testDotsKeepOrdinaryEventsAndMeetingsRemainSelectableBeyondThreeDots() throws {
        var preferences = MenuBarPreferences.default
        preferences.showMeetingCountdown = true
        let indicator = try XCTUnwrap(MenuBarEventIndicator.make(
            items: [
                .event(makeEvent("Next", inMinutes: 5)),
                .event(makeEvent("Current", inMinutes: -5, link: "https://zoom.us/j/123")),
                .event(makeEvent("Busy", inMinutes: 3, link: nil)),
                .event(makeEvent("Call", inMinutes: 1, link: nil))
            ],
            now: now, calendar: calendar, preferences: preferences
        ))
        XCTAssertEqual(indicator.count, 4)
        XCTAssertEqual(indicator.dots.map(\.status), [.ongoing, .upcoming, .upcoming])
        XCTAssertEqual(indicator.meetings.map(\.title), ["Current", "Next"])
        XCTAssertEqual(indicator.meetings.first?.dayText, L("Today Nav"))
        XCTAssertEqual(indicator.meetings.map(\.minutesUntilStart), [0, 5])
        XCTAssertTrue(indicator.countdownText?.contains("Next") == true)
        XCTAssertTrue(indicator.tooltipText.contains("+1"))
    }

    func testPrivacyHidesTitlesInQuickJoinTooltipAndCountdown() throws {
        var preferences = MenuBarPreferences.default
        preferences.showMeetingCountdown = true
        preferences.hideMeetingTitles = true
        let indicator = try XCTUnwrap(MenuBarEventIndicator.make(
            items: [.event(makeEvent("Private meeting")), .event(makeEvent("Private event", link: nil))],
            now: now, calendar: calendar, preferences: preferences
        ))
        XCTAssertFalse(indicator.tooltipText.contains("Private"))
        XCTAssertEqual(indicator.meetings.first?.title, L("Meeting"))
        XCTAssertFalse(try XCTUnwrap(indicator.countdownText).contains("Private"))
    }

    func testEndedAllDayAndCompletedItemsAreNotSuggested() {
        let allDay = makeEvent()
        allDay.isAllDay = true
        let reminder = EKReminder(eventStore: store)
        reminder.dueDateComponents = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        reminder.isCompleted = true
        XCTAssertNil(MenuBarEventIndicator.make(
            items: [.event(makeEvent(inMinutes: -30)), .event(allDay), .reminder(reminder)],
            now: now, calendar: calendar, preferences: .default
        ))
    }

    func testCopyPrefersOriginalWebLinkAndRejectsIndirectDestinations() throws {
        let webURL = "https://teams.microsoft.com/l/meetup-join/abc/0"
        let meeting = makeEvent(link: webURL)
        XCTAssertEqual(MeetingActionResolver.resolve(for: meeting).first?.openPlan.copyURL, URL(string: webURL))
        let indirect = makeEvent(link: "https://example.com/?redirect=" + webURL)
        XCTAssertTrue(MeetingActionResolver.resolve(for: indirect).isEmpty)
        XCTAssertNil(MeetingLinkDetector.findInText("https://notzoom.us/j/123"))
        XCTAssertNil(MeetingLinkDetector.findInText("https://notwebex.com/meet/here"))
    }
}
