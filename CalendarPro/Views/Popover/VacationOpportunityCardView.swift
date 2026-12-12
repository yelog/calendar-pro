import EventKit
import SwiftUI

struct VacationOpportunityCardView: View {
    @Environment(\.calendar) private var calendar
    let options: VacationOptions
    let workRegionName: String
    @ObservedObject var eventService: EventService
    let checkedSchedule: Bool
    let onLocate: (Date) -> Void
    @Environment(\.colorScheme) private var colorScheme

    @State private var planIndex = 0
    @State private var previewing = false
    @State private var calendarID = ""
    @State private var saveMessage: String?

    private var opportunity: VacationOpportunity {
        let plans = options.plans
        return plans.indices.contains(planIndex) ? plans[planIndex] : options.recommended
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(opportunity.holidayName)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))

                Spacer(minLength: 8)

                Text(starText)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.orange)
            }

            HStack(alignment: .firstTextBaseline) {
                Text(opportunity.summary)
                    .font(.system(size: 23, weight: .bold, design: .rounded))
                Text(dateRangeText)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer()
                if !options.alternatives.isEmpty {
                    Button("换方案 \(planIndex + 1)/\(options.plans.count)") {
                        planIndex = (planIndex + 1) % options.plans.count
                        clearPreview()
                    }
                    .buttonStyle(.link)
                    .accessibilityIdentifier("vacation-switch-plan")
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(opportunity.segments) { segment in
                        segmentView(segment)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("请假日 · \(datesText(opportunity.leaveDates))")
                if checkedSchedule {
                    if opportunity.conflictDates.isEmpty {
                        Label("请假日未发现定时日程冲突", systemImage: "checkmark.circle")
                            .foregroundStyle(.secondary)
                    } else {
                        Label("\(datesText(opportunity.conflictDates)) 已有日程", systemImage: "calendar.badge.exclamationmark")
                            .foregroundStyle(.orange)
                    }
                }
            }
            .font(.system(size: 12, weight: .medium, design: .rounded))

            if previewing && eventService.authorizationStatus == .fullAccess {
                reservationPreview
            } else {
                HStack(spacing: 8) {
                    Button("定位到月历") { onLocate(opportunity.focusDate) }
                    Button("复制方案图", action: copyPlanImage)
                        .accessibilityIdentifier("vacation-copy-image")
                        .help("仅复制日期与假期安排，不包含日程或冲突信息")
                    Spacer()
                    if eventService.authorizationStatus == .fullAccess {
                        if eventService.writableCalendars.isEmpty {
                            Text("没有可写日历").foregroundStyle(.secondary)
                        } else {
                            Button("预览日历占位") {
                                previewing = true
                                saveMessage = nil
                            }
                            .accessibilityIdentifier("vacation-preview")
                        }
                    }
                }
                .controlSize(.small)
            }
            if let saveMessage {
                Text(saveMessage)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: options) { _, _ in
            planIndex = 0
            clearPreview()
        }
        .onChange(of: eventService.authorizationStatus) { _, _ in clearPreview() }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(cardFillColor)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(cardBorderColor, lineWidth: 0.8)
        }
    }

    private var reservationPreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("每天新增一个全天「\(VacationOpportunity.placeholderTitle)」，跳过已有同名占位。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(datesText(opportunity.leaveDates, includeYear: true))
                .font(.caption)
            Picker("写入日历", selection: $calendarID) {
                Text("请选择日历").tag("")
                ForEach(eventService.writableCalendars, id: \.calendarIdentifier) { target in
                    Text([target.source?.title, target.title].compactMap { $0 }.joined(separator: " · "))
                        .tag(target.calendarIdentifier)
                }
            }
            .accessibilityIdentifier("vacation-target-calendar")
            HStack {
                Spacer()
                Button("取消", action: clearPreview)
                Button("确认添加", action: reserve)
                    .disabled(!eventService.writableCalendars.contains { $0.calendarIdentifier == calendarID })
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("vacation-confirm")
            }
        }
        .controlSize(.small)
    }

    private func clearPreview() {
        previewing = false
        calendarID = ""
        saveMessage = nil
    }

    private func copyPlanImage() {
        // Render just the shareable fields, never a screenshot of the calendar or conflict warnings.
        let card = VacationShareCard(
            region: workRegionName,
            holiday: opportunity.holidayName,
            summary: opportunity.summary,
            range: datesText([opportunity.startDate, opportunity.endDate], includeYear: true, separator: " – "),
            leaveDates: datesText(opportunity.leaveDates, includeYear: true)
        )
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2
        guard let image = renderer.nsImage else {
            saveMessage = "方案图生成失败，请重试。"
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        saveMessage = pasteboard.writeObjects([image]) ? "方案图已复制。" : "复制失败，请重试。"
    }

    private func reserve() {
        do {
            let inserted = try eventService.createLeavePlaceholders(
                for: opportunity, calendarIdentifier: calendarID, calendar: calendar
            )
            clearPreview()
            saveMessage = inserted == 0 ? "这些日期已有同名占位。" : "已添加 \(inserted) 个全天占位。"
        } catch {
            saveMessage = "未能添加占位。\(error.localizedDescription)"
        }
    }

    private func datesText(_ dates: [Date], includeYear: Bool = false, separator: String = "、") -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = includeYear ? "yyyy/M/d" : "M/d"
        return dates.map { formatter.string(from: $0) }.joined(separator: separator)
    }

    private var starText: String {
        String(repeating: "★", count: opportunity.starRating) + String(repeating: "☆", count: max(0, 5 - opportunity.starRating))
    }

    private var dateRangeText: String {
        let formatter = DateFormatter()
        formatter.locale = AppLocalization.locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return "\(formatter.string(from: opportunity.startDate)) - \(formatter.string(from: opportunity.endDate))"
    }

    private func segmentView(_ segment: VacationSegment) -> some View {
        VStack(spacing: 2) {
            Text(dayText(for: segment.date))
                .font(.system(size: 9, weight: .semibold, design: .rounded))

            Text(segment.label)
                .font(.system(size: 9, weight: .bold, design: .rounded))
        }
        .foregroundStyle(segmentForegroundColor(for: segment.kind))
        .frame(width: 24, height: 36)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(segmentFillColor(for: segment.kind))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(segmentBorderColor(for: segment.kind), lineWidth: 0.6)
        }
    }

    private func dayText(for date: Date) -> String {
        String(calendar.component(.day, from: date))
    }

    private func segmentFillColor(for kind: VacationSegmentKind) -> Color {
        switch kind {
        case .weekend:
            return colorScheme == .dark
                ? Color.white.opacity(0.1)
                : Color(nsColor: .controlBackgroundColor).opacity(0.92)
        case .statutoryHoliday:
            return Color(red: 0.95, green: 0.61, blue: 0.18)
        case .leaveRequired:
            return colorScheme == .dark
                ? Color(red: 0.48, green: 0.14, blue: 0.18)
                : Color(red: 0.67, green: 0.19, blue: 0.24)
        case .adjustmentWorkday:
            return colorScheme == .dark
                ? Color(red: 0.15, green: 0.36, blue: 0.70)
                : Color(red: 0.20, green: 0.48, blue: 0.88)
        case .bridgeRestDay:
            return Color.accentColor.opacity(0.2)
        }
    }

    private func segmentBorderColor(for kind: VacationSegmentKind) -> Color {
        segmentFillColor(for: kind).opacity(colorScheme == .dark ? 0.7 : 0.4)
    }

    private func segmentForegroundColor(for kind: VacationSegmentKind) -> Color {
        switch kind {
        case .weekend:
            return .secondary
        case .statutoryHoliday, .leaveRequired, .adjustmentWorkday:
            return Color.white.opacity(0.96)
        case .bridgeRestDay:
            return .primary
        }
    }

    private var cardFillColor: Color {
        PopoverSurfaceMetrics.elevatedCardFillColor(for: colorScheme)
    }

    private var cardBorderColor: Color {
        PopoverSurfaceMetrics.elevatedCardBorderColor(for: colorScheme)
    }
}

private struct VacationShareCard: View {
    let region: String
    let holiday: String
    let summary: String
    let range: String
    let leaveDates: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Calendar Pro")
                    .fontWeight(.bold)
                Spacer()
                Text("\(region) · 周末双休")
            }
            .foregroundStyle(.secondary)

            Text(holiday)
                .font(.title2.bold())
            Text(summary)
                .font(.system(size: 38, weight: .bold, design: .rounded))
                .foregroundStyle(.blue)
            Text(range)
                .font(.title3.monospacedDigit())
            Divider()
            Text("需要请假")
                .font(.headline)
            Text(leaveDates)
                .font(.body.monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(28)
        .frame(width: 500, alignment: .leading)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }
}
