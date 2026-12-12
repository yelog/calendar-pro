import EventKit
import SwiftUI

struct VacationOpportunityCardView: View {
    @Environment(\.calendar) private var calendar
    let options: VacationOptions
    let workRegionName: String
    @ObservedObject var eventService: EventService
    let checkedIDs: [String]
    let onLocate: (Date) -> Void
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedID: DateInterval?
    @State private var previewing = false
    @State private var calendarID = ""
    @State private var checkedPreview: (request: VacationConflictCheck, busyDays: Set<Date>)?
    @State private var saveMessage: String?

    private var opportunity: VacationOpportunity {
        options.plan(selectedID: selectedID)
    }

    private var previewRequest: VacationConflictCheck? {
        guard previewing, eventService.authorizationStatus == .fullAccess, !calendarID.isEmpty else { return nil }
        return VacationConflictCheck(
            options: options, calendar: calendar, eventRevision: eventService.storeChangeRevision,
            sourceIDs: checkedIDs, targetID: calendarID,
            writableIDs: eventService.writableCalendars.map(\.calendarIdentifier)
        )
    }

    private var previewBusyDays: Set<Date>? {
        guard let checkedPreview, checkedPreview.request == previewRequest else { return nil }
        return checkedPreview.busyDays
    }

    private func conflicts(for plan: VacationOpportunity) -> [Date]? {
        guard eventService.authorizationStatus == .fullAccess else { return nil }
        if previewing && !calendarID.isEmpty {
            return previewBusyDays.map { busy in plan.leaveDates.filter(busy.contains) }
        }
        return checkedIDs.isEmpty ? nil : plan.conflictDates
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(opportunity.holidayName)
                    .font(.headline)
                Spacer()
                Text(opportunity.summary)
                    .font(.headline.monospacedDigit())
            }

            comparison

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 21, maximum: 32), spacing: 3)], alignment: .leading, spacing: 3) {
                ForEach(opportunity.segments) { segment in
                    segmentView(segment)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("请假日 · \(datesText(opportunity.leaveDates))")
                let adjusted = opportunity.segments.filter { $0.kind == .adjustmentWorkday }.map(\.date)
                if !adjusted.isEmpty {
                    Text("\(datesText(adjusted)) · \(L("Leave required on a make-up workday"))")
                        .foregroundStyle(PopoverSurfaceMetrics.workdayColor)
                }
                if let dates = conflicts(for: opportunity), !dates.isEmpty {
                    Label(LF("Busy on %@", datesText(dates)), systemImage: "calendar.badge.exclamationmark")
                        .foregroundStyle(.orange)
                }
            }
            .font(.callout.monospacedDigit())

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
        .onChange(of: options) { previous, current in
            let selected = previous.plan(selectedID: selectedID)
            if selectedID != nil || previewing,
               current.plans.contains(where: { $0.id == selected.id && $0.leaveDates == selected.leaveDates }) {
                selectedID = selected.id
                return
            }
            selectedID = nil
            clearPreview()
        }
        .onChange(of: eventService.authorizationStatus) { _, _ in clearPreview() }
        .onChange(of: previewRequest) { _, request in
            if previewing { saveMessage = nil }
            guard let request else {
                checkedPreview = nil
                calendarID = ""
                return
            }
            let days = eventService.fetchBusyDays(
                in: request.range, enabledCalendarIDs: request.calendarIDs, calendar: request.calendar
            )
            checkedPreview = (request, days)
        }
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

    private var comparison: some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                Text(L("Date")).padding(.leading, 20).frame(maxWidth: .infinity, alignment: .leading)
                Text(L("Leave")).frame(width: 48)
                Text(L("Days off")).frame(width: 48)
                Text(L("Conflicts")).frame(width: 68)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)

            ForEach(options.plans) { plan in
                planRow(plan)
            }
        }
    }

    private func planRow(_ plan: VacationOpportunity) -> some View {
        let selected = plan.id == opportunity.id
        let range = datesText([plan.startDate, plan.endDate], separator: " – ")
        let dates = conflicts(for: plan)
        let status = dates.map { $0.isEmpty ? L("No conflicts") : LF("%d days", $0.count) } ?? L("Not checked")
        let recommended = plan.id == options.recommended.id && calendarID.isEmpty
        return Button {
            selectedID = plan.id
            saveMessage = nil
        } label: {
            HStack(spacing: 6) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                Text(range)
                if recommended {
                    Text(L("Top pick"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text(LF("%d days", plan.leaveDaysRequired)).frame(width: 48)
                Text(LF("%d days", plan.continuousRestDays)).frame(width: 48)
                Text(status)
                    .foregroundStyle(dates?.isEmpty == false ? Color.orange : .secondary)
                    .frame(width: 68)
            }
            .font(.callout.monospacedDigit().weight(selected ? .semibold : .regular))
            .padding(.horizontal, 8)
            .frame(minHeight: 28)
            .background(Color.accentColor.opacity(selected ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([range, recommended ? L("Top pick") : "", plan.summary, L("Conflicts"), status].joined(separator: " "))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("vacation-plan-\(plan.holidayName)-\(range)")
    }

    private var reservationPreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Picker("写入日历", selection: $calendarID) {
                Text("请选择日历").tag("")
                ForEach(eventService.writableCalendars, id: \.calendarIdentifier) { target in
                    Text(VacationCalendarScopeView.name(for: target)).tag(target.calendarIdentifier)
                }
            }
            .accessibilityIdentifier("vacation-target-calendar")

            if let request = previewRequest, previewBusyDays != nil {
                VacationCalendarScopeView(
                    title: L("Timed events checked"),
                    calendars: eventService.calendars.filter { request.calendarIDs.contains($0.calendarIdentifier) }
                )
                Text("每天新增一个全天「\(VacationOpportunity.placeholderTitle)」，跳过已有同名占位。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(datesText(opportunity.leaveDates, includeYear: true))
                    .font(.caption.monospacedDigit())
            } else {
                Text(L("Select a calendar to check timed conflicts and preview leave dates."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("取消", action: clearPreview)
                Button("确认添加", action: reserve)
                    .disabled(previewBusyDays == nil)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("vacation-confirm")
            }
        }
        .controlSize(.small)
    }

    private func clearPreview() {
        previewing = false
        checkedPreview = nil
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
        guard previewBusyDays != nil else { return }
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

    private func segmentView(_ segment: VacationSegment) -> some View {
        VStack(spacing: 2) {
            Text(dayText(for: segment.date))
                .font(.system(size: 11, weight: .semibold, design: .rounded))

            Text(segment.label)
                .font(.system(size: 11, weight: .medium, design: .rounded))
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, minHeight: 33)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(segmentFillColor(for: segment.kind))
        }
        .help(segment.kind == .adjustmentWorkday ? L("Leave required on a make-up workday") : segment.label)
    }

    private func dayText(for date: Date) -> String {
        String(calendar.component(.day, from: date))
    }

    private func segmentFillColor(for kind: VacationSegmentKind) -> Color {
        switch kind {
        case .weekend, .bridgeRestDay: Color.primary.opacity(0.05)
        case .statutoryHoliday: Color.green.opacity(0.13)
        case .leaveRequired, .adjustmentWorkday: Color.accentColor.opacity(0.17)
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
