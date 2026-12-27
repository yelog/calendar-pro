import AppKit
import EventKit
import SwiftUI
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
        XCTAssertEqual(indicator.meetings.first?.dayText, L("All Tomorrow"))
        XCTAssertEqual(indicator.meetings.first?.minutesUntilStart, 5)
        XCTAssertEqual(indicator.countdownText, LF("In %dm", 5))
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
        XCTAssertEqual(indicator.dots.map(\.status), [.upcoming, .upcoming, .upcoming])
        XCTAssertEqual(indicator.events.map(\.title), ["Call", "Busy", "Next", "Current"])
        XCTAssertEqual(indicator.meetings.map(\.title), ["Next", "Current"])
        XCTAssertEqual(indicator.meetings.last?.dayText, L("All Today"))
        XCTAssertEqual(indicator.meetings.map(\.minutesUntilStart), [5, 0])
        XCTAssertTrue(indicator.countdownText?.contains("Call") == true)
        XCTAssertTrue(indicator.tooltipText.contains("+1"))
    }

    func testOrdinaryEventCountdownAndStartEmphasisRespectExactBoundaries() throws {
        let event = makeEvent("Visit", inMinutes: 0, link: nil)
        event.location = "Room\n302"
        var preferences = MenuBarPreferences.default
        func indicator(_ seconds: TimeInterval) -> MenuBarEventIndicator? {
            .make(items: [.event(event)], now: now.addingTimeInterval(seconds), calendar: calendar, preferences: preferences)
        }
        XCTAssertNil(indicator(-901))
        XCTAssertNil(indicator(-301)?.countdownText)
        XCTAssertEqual(indicator(-300)?.countdownText, LF("In %dm", 5))
        XCTAssertEqual(indicator(-301)?.prioritizesEventTime, false)
        XCTAssertEqual(indicator(-300)?.prioritizesEventTime, true)
        XCTAssertEqual(indicator(-1)?.countdownText, LF("In %dm", 1))
        XCTAssertEqual(indicator(0)?.countdownText, L("Just started"))
        XCTAssertEqual(indicator(179)?.countdownText, L("Just started"))
        XCTAssertEqual(indicator(179)?.prioritizesEventTime, true)
        XCTAssertEqual(indicator(180)?.prioritizesEventTime, false)
        XCTAssertEqual(indicator(179)?.events.first?.statusText, LF("Started %d min ago", 2))
        XCTAssertNil(indicator(180)?.countdownText)
        XCTAssertEqual(indicator(180)?.events.first?.statusText, L("Ongoing"))
        XCTAssertEqual(indicator(180)?.events.first?.location, "Room 302")
        XCTAssertNil(indicator(1800))
        preferences.emphasizeEventStart = false
        XCTAssertNil(indicator(0)?.countdownText)
        preferences.upcomingDisplayStyle = .title
        XCTAssertEqual(indicator(0)?.countdownText, "Visit · \(L("Ongoing"))")
        XCTAssertEqual(indicator(-301)?.prioritizesEventTime, false)
        preferences.upcomingDisplayStyle = .dots
        XCTAssertNil(indicator(-60)?.countdownText)
        XCTAssertEqual(indicator(-60)?.prioritizesEventTime, false)
        XCTAssertEqual(indicator(-60)?.events.first?.title, "Visit")
    }

    func testFreshStartWinsUntilThreeMinutesThenYieldsToNextEvent() throws {
        let events = [
            makeEvent("Earlier", inMinutes: -20),
            makeEvent("Next", inMinutes: 5),
            makeEvent("Now", inMinutes: 0)
        ].map(CalendarItem.event)
        var preferences = MenuBarPreferences.default
        preferences.upcomingDisplayStyle = .title
        for (seconds, expected) in [(179.0, "Now"), (180.0, "Next")] {
            let indicator = try XCTUnwrap(MenuBarEventIndicator.make(
                items: events, now: now.addingTimeInterval(seconds), calendar: calendar, preferences: preferences
            ))
            XCTAssertEqual(indicator.events.first?.title, expected)
            XCTAssertEqual(indicator.dots.first?.status, expected == "Now" ? .ongoing : .upcoming)
            XCTAssertTrue(indicator.countdownText?.hasPrefix(expected) == true)
            XCTAssertTrue(indicator.tooltipText.hasPrefix("\(L("Upcoming")): \(expected)"))
        }
    }

    @MainActor
    func testNotificationCardsAndStartActionsWorkWithoutMenuIndicator() async throws {
        let suite = "CalendarProTests.UpcomingEvents.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(userDefaults: defaults)
        settings.setShowUpcomingIndicator(false)
        settings.setEventAlerts(EventAlertPreferences(enabled: true, minutesBefore: 30))
        let monitor = UpcomingEventMonitor(
            eventService: EventService(), settingsStore: settings,
            timeRefreshCoordinator: TimeRefreshCoordinator(now: { [now] in now }),
            calendar: { [calendar] in calendar }
        )
        let online = makeEvent("设计评审", inMinutes: 30)
        let offline = makeEvent("产品周会", inMinutes: 30, link: nil)
        offline.calendar.color = .systemTeal
        offline.location = "科技园 B 座 · 302 室"
        monitor.showNotificationEvents([online], showDetail: true)
        let card = try XCTUnwrap(monitor.cards.first)
        XCTAssertNil(monitor.activeIndicator)
        XCTAssertEqual(monitor.pendingDetailID, card.id)
        XCTAssertFalse(monitor.canChangeStartReminder(for: card))
        monitor.canScheduleAlerts = true
        XCTAssertTrue(monitor.canChangeStartReminder(for: card))
        monitor.suppressedAlertIDs = [card.id]
        XCTAssertFalse(monitor.canChangeStartReminder(for: card))
        monitor.suppressedAlertIDs = []
        monitor.startReminderIDs = [card.id]
        monitor.showNotificationEvents([online, offline], showDetail: false)
        XCTAssertTrue(monitor.showsEventList)
        XCTAssertNil(monitor.pendingDetailID)
        XCTAssertEqual(monitor.cards.count, 2)

        let view = UpcomingMeetingView(monitor: monitor, onShowDetails: { _ in })
            .frame(width: PopoverSurfaceMetrics.calendarWidth(compact: true) - 2 * PopoverSurfaceMetrics.outerPadding)
            .padding()
            .background(Color(nsColor: .windowBackgroundColor))
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 240),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let host = NSHostingController(rootView: view)
        panel.contentViewController = host
        let content = try XCTUnwrap(panel.contentView)
        panel.setContentSize(host.view.fittingSize)
        content.layoutSubtreeIfNeeded()
        await Task.yield()
        content.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(content.bounds.height, 100)
        XCTAssertLessThanOrEqual(content.bounds.width, 350)
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let image = NSImage(size: content.bounds.size)
        image.addRepresentation(bitmap)
        let attachment = XCTAttachment(image: image)
        attachment.name = "upcoming-events-overlap"
        attachment.lifetime = .keepAlways
        add(attachment)

        monitor.clearNotificationEvents()
        XCTAssertTrue(monitor.cards.isEmpty)
        XCTAssertFalse(monitor.showsEventList)
    }

    func testPrivacyHidesTitlesInQuickJoinTooltipAndCountdown() throws {
        var preferences = MenuBarPreferences.default
        preferences.showMeetingCountdown = true
        preferences.hideMeetingTitles = true
        let offline = makeEvent("Private event", link: nil)
        offline.location = "Private location"
        let indicator = try XCTUnwrap(MenuBarEventIndicator.make(
            items: [.event(makeEvent("Private meeting")), .event(offline)],
            now: now, calendar: calendar, preferences: preferences
        ))
        XCTAssertFalse(indicator.tooltipText.contains("Private"))
        XCTAssertTrue(indicator.events.allSatisfy { $0.location == nil && !$0.title.contains("Private") })
        XCTAssertEqual(indicator.meetings.first?.title, L("Meeting"))
        XCTAssertTrue(try XCTUnwrap(indicator.countdownText).contains(LF("%d events", 2)))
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
