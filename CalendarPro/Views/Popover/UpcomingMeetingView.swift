import AppKit
import SwiftUI

struct UpcomingMeetingView: View {
    @Environment(\.hideCalendarTitles) private var hideCalendarTitles
    @ObservedObject var monitor: UpcomingEventMonitor

    var body: some View {
        let meetings = monitor.activeIndicator?.meetings ?? []
        if let first = meetings.first {
            VStack(alignment: .leading, spacing: 6) {
                if meetings.count == 1 {
                    HStack(spacing: 8) {
                        MeetingPlatformMark(platform: first.action.platform, style: .detail)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(first.dayText) \(first.timeText) · \(first.statusText)")
                                .font(.system(size: 12, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(Color.accentColor)
                            Text(hideCalendarTitles ? L("Meeting") : first.title)
                                .font(.system(size: 14, weight: .semibold))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Button(L("Join")) {
                            monitor.joinNextMeeting(first)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .help(first.action.title)
                        .accessibilityLabel(first.action.title)
                        .accessibilityIdentifier("upcoming-meeting-join")
                    }
                } else {
                    Menu {
                        ForEach(meetings.indices, id: \.self) { index in
                            let meeting = meetings[index]
                            Button("\(index + 1). \(meeting.dayText) \(meeting.timeText) · \(hideCalendarTitles ? L("Meeting") : meeting.title) · \(meeting.action.platform.displayName)") {
                                monitor.joinNextMeeting(meeting)
                            }
                        }
                    } label: {
                        Label(LF("Choose a meeting to join (%d)", meetings.count), systemImage: "video.fill")
                    }
                    .accessibilityIdentifier("upcoming-meeting-picker")
                }
                if let action = monitor.joinFailure {
                    MeetingOpenFailureView(action: action)
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        } else if let message = monitor.noMeetingMessage {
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
