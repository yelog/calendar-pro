import AppKit
import EventKit
import SwiftUI

struct UpcomingMeetingView: View {
    @Environment(\.hideCalendarTitles) private var hideCalendarTitles
    @ObservedObject var monitor: UpcomingEventMonitor
    let onShowDetails: (EKEvent) -> Void

    var body: some View {
        let events = monitor.cards
        if let first = events.first {
            let simultaneous = events.prefix { $0.id.start == first.id.start }
            VStack(alignment: .leading, spacing: 7) {
                if simultaneous.count > 1 {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            timeLabel(first, showEnd: false)
                            Text(LF(simultaneous.allSatisfy { $0.action != nil } ? "%d meetings" : "%d events", simultaneous.count))
                                .font(.system(size: 14, weight: .semibold))
                        }
                        Spacer(minLength: 0)
                        Button(monitor.showsEventList ? L("Collapse") : L("Choose")) {
                            monitor.showsEventList.toggle()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .accessibilityIdentifier("upcoming-meeting-picker")
                    }
                    if monitor.showsEventList {
                        otherEvents(events)
                    }
                } else {
                    eventRow(first, primary: true)
                    if events.count == 2 {
                        Divider()
                        eventRow(events[1], primary: false)
                    } else if events.count > 2 {
                        Button {
                            monitor.showsEventList.toggle()
                        } label: {
                            Label(
                                monitor.showsEventList ? L("Collapse") : LF("Show %d more events", events.count - 1),
                                systemImage: monitor.showsEventList ? "chevron.up" : "chevron.down"
                            )
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 12))
                        .accessibilityIdentifier("upcoming-meeting-picker")
                        if monitor.showsEventList { otherEvents(Array(events.dropFirst())) }
                    }
                }
                if let action = monitor.joinFailure { MeetingOpenFailureView(action: action) }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityIdentifier("upcoming-event-card")
            .task(id: monitor.pendingDetailID) {
                if let event = monitor.takePendingDetail() { onShowDetails(event) }
            }
        }
        if let message = monitor.noMeetingMessage {
            HStack {
                Text(message)
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(action: monitor.clearJoinFeedback) {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Close"))
            }
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func otherEvents(_ events: [UpcomingEvent]) -> some View {
        let rows = ForEach(events) { event in
            Divider()
            eventRow(event, primary: false)
        }
        if events.count > 3 {
            ScrollView {
                VStack(alignment: .leading, spacing: 7) { rows }
            }
            .frame(height: 200)
        } else {
            rows
        }
    }

    private func timeLabel(_ event: UpcomingEvent, showEnd: Bool = true) -> some View {
        let time = showEnd ? "\(event.timeText)–\(event.endText)" : event.timeText
        return Text("\(event.dayText) \(time) · \(event.statusText)")
            .font(.system(size: 12, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(Color.accentColor)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func eventRow(_ event: UpcomingEvent, primary: Bool) -> some View {
        let title = hideCalendarTitles ? L(event.action == nil ? "Event" : "Meeting") : event.title
        let location = hideCalendarTitles ? nil : event.location
        let canRemind = monitor.canChangeStartReminder(for: event)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color(nsColor: NSColor(menuBarHex: event.colorHex) ?? .systemBlue))
                    .frame(width: 4)
                VStack(alignment: .leading, spacing: 2) {
                    timeLabel(event)
                    Text(title)
                        .font(.system(size: primary ? 14 : 13, weight: .semibold))
                        .lineLimit(1)
                        .help(title)
                }
                Spacer(minLength: 0)
                if primary {
                    actionButton(event).buttonStyle(.borderedProminent)
                } else {
                    actionButton(event).buttonStyle(.bordered)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if canRemind || event.action != nil || location?.isEmpty == false {
                HStack(spacing: 5) {
                    if let platform = event.action?.platform {
                        MeetingPlatformMark(platform: platform, style: .compact)
                        Text(platform.displayName).lineLimit(1)
                    } else if let location, !location.isEmpty {
                        Image(systemName: "mappin.and.ellipse")
                        Text(location).lineLimit(1).help(location)
                    }
                    Spacer(minLength: 0)
                    if canRemind {
                        let scheduled = monitor.startReminderIDs.contains(event.id)
                        Button(scheduled ? L("Cancel start reminder") : L("Remind at start")) {
                            monitor.onChangeStartReminder?(event.id, !scheduled)
                        }
                        .buttonStyle(.link)
                        .fixedSize()
                        .accessibilityIdentifier("upcoming-event-remind-at-start")
                    }
                }
                .foregroundStyle(.secondary)
                .font(.system(size: 11))
            }
        }
    }

    private func actionButton(_ event: UpcomingEvent) -> some View {
        Button(event.action == nil ? L("Details") : L("Join")) {
            if event.action != nil {
                monitor.joinNextMeeting(event)
            } else if let current = monitor.currentEvent(for: event.id) {
                onShowDetails(current)
            }
        }
        .controlSize(.small)
        .fixedSize()
        .help(event.action?.title ?? L("Event Details"))
        .accessibilityLabel(event.action?.title ?? L("Event Details"))
        .accessibilityIdentifier(event.action == nil ? "upcoming-event-details" : "upcoming-meeting-join")
    }
}

struct MeetingOpenFailureView: View {
    let action: MeetingAction
    @State private var copied = false

    var body: some View {
        HStack {
            Text(L("Could not open meeting."))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if let url = action.openPlan.copyURL {
                Button(copied ? L("Copied") : L("Copy Link")) {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(url.absoluteString, forType: .string)
                }
                .controlSize(.small)
            }
        }
        .onChange(of: action) { _, _ in copied = false }
    }
}
