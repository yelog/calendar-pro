import EventKit
import SwiftUI

extension VacationOptions {
    func label(for plan: VacationOpportunity, canRecommend: Bool) -> String {
        let first = plan.id == recommended.id
        if first && canRecommend { return "推荐" }
        let others = plans.filter { $0.id != plan.id }
        if !others.isEmpty, others.allSatisfy({ $0.continuousRestDays < plan.continuousRestDays }) {
            return "最长"
        }
        if !others.isEmpty, others.allSatisfy({ $0.leaveDaysRequired > plan.leaveDaysRequired }) {
            return "少请假"
        }
        if !first {
            if plan.startDate < recommended.startDate { return "提前休" }
            if plan.startDate > recommended.startDate { return "延后休" }
            if plan.endDate > recommended.endDate { return "晚返岗" }
            return "早返岗"
        }
        let holidays = plan.segments.filter { $0.kind == .statutoryHoliday }
        if let last = plan.leaveDates.last, let start = holidays.first?.date, last < start { return "节前请" }
        if let first = plan.leaveDates.first, let end = holidays.last?.date, first > end { return "节后请" }
        return "方案一"
    }

    func comparison(for plan: VacationOpportunity, canRecommend: Bool) -> String? {
        guard plan.id != recommended.id else { return nil }
        let leave = plan.leaveDaysRequired - recommended.leaveDaysRequired
        let rest = plan.continuousRestDays - recommended.continuousRestDays
        let reference = canRecommend ? "推荐方案" : "第一项"
        if leave == 0, rest == 0 { return "与\(reference)天数相同，请假日期不同" }
        let cost = leave == 0 ? "请假天数不变" : "\(leave > 0 ? "多" : "少")请 \(abs(leave)) 天"
        let gain = rest == 0 ? "连休天数不变" : "\(rest > 0 ? "多" : "少")休 \(abs(rest)) 天"
        return "相比\(reference)，\(cost)，\(gain)"
    }
}

struct VacationOpportunityCardView: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let options: VacationOptions
    let workRegionName: String
    let today: Date
    let preferences: MenuBarPreferences
    let holidays: [Date: [HolidayOccurrence]]
    @ObservedObject var eventService: EventService
    let checkedIDs: [String]
    let refreshing: Bool
    let isExpanded: Bool
    @Binding var selectedID: DateInterval?
    let onToggle: () -> Void
    let onLocate: (Date) -> Void

    @State private var previewing = false
    @State private var calendarID = ""
    @State private var checkedPreview: (request: VacationConflictCheck, busyDays: Set<Date>)?
    @State private var saveMessage: String?
    @State private var connecting = false

    private var opportunity: VacationOpportunity {
        options.plan(selectedID: selectedID)
    }

    private var previewRequest: VacationConflictCheck? {
        guard previewing, eventService.authorizationStatus == .fullAccess, !calendarID.isEmpty else { return nil }
        return VacationConflictCheck(
            options: options, calendar: calendar, eventRevision: eventService.storeChangeRevision,
            sourceIDs: checkedIDs, targetID: calendarID, writableIDs: eventService.writableCalendars.map(\.calendarIdentifier)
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
        return refreshing || checkedIDs.isEmpty ? nil : plan.conflictDates
    }

    private var canRecommend: Bool {
        calendarID.isEmpty && conflicts(for: options.recommended)?.isEmpty == true
    }

    var body: some View {
        VStack(spacing: 0) {
            disclosure
            if isExpanded {
                details.transition(.opacity)
            }
        }
        .padding(.horizontal, isExpanded ? 12 : 6)
        .background {
            if isExpanded {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(colorScheme == .dark ? 0.065 : 0.56))
            }
        }
        .padding(.vertical, isExpanded ? 5 : 0)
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
        .onChange(of: selectedID) { saveMessage = nil }
        .onChange(of: isExpanded) { clearPreview() }
        .onChange(of: eventService.authorizationStatus) { _, _ in clearPreview() }
        .onChange(of: previewRequest) { _, request in
            if previewing { saveMessage = nil }
            guard let request else {
                checkedPreview = nil
                calendarID = ""
                return
            }
            let days = eventService.fetchBusyDays(
                in: request.range, enabledCalendarIDs: request.calendarIDs, calendar: calendar
            )
            checkedPreview = (request, days)
        }
    }

    private var disclosure: some View {
        let plan = opportunity
        let range = rangeText(plan)
        return Button(action: onToggle) {
            HStack(spacing: 8) {
                Text(plan.holidayName)
                    .font(.system(size: isExpanded ? 17 : 14, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isExpanded {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("请")
                        Text("\(plan.leaveDaysRequired)")
                            .foregroundStyle(CalendarGridPalette.today)
                            .font(.system(size: 23, weight: .semibold, design: .rounded))
                        Text("天  连休")
                        Text("\(plan.continuousRestDays)")
                            .font(.system(size: 23, weight: .semibold, design: .rounded))
                        Text("天")
                    }
                    .monospacedDigit()
                    .fixedSize()
                } else {
                    Text(range)
                        .font(.system(size: 12.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 106, alignment: .leading)
                    compactSummary(plan)
                    conflictStatus(plan)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 13)
            }
            .padding(.horizontal, 3)
            .frame(minHeight: isExpanded ? 50 : 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlannerRowStyle())
        .accessibilityIdentifier("vacation-group-\(options.recommended.holidayName)")
        .accessibilityLabel("\(plan.holidayName)，\(range)，\(plan.summary)，\(conflictText(plan))")
        .accessibilityValue(isExpanded ? "已展开" : "已折叠")
        .help(isExpanded ? "收起方案" : "展开方案")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            VacationCalendarView(
                plan: opportunity, conflicts: conflicts(for: opportunity) ?? [],
                today: today, preferences: preferences, holidays: holidays
            )
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("请假日").foregroundStyle(.secondary).fixedSize()
                    Text(leaveText).fontWeight(.medium).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("vacation-leave-dates")
                }
                if let difference = options.comparison(for: opportunity, canRecommend: canRecommend) {
                    Text(difference)
                        .font(.callout).foregroundStyle(.secondary)
                        .accessibilityIdentifier("vacation-comparison")
                }
                conflictDetail
            }
            .padding(.horizontal, 3)
            .padding(.vertical, 11)
            VStack(spacing: 1) {
                ForEach(options.plans) { plan in planRow(plan) }
            }
            actions.padding(.vertical, 12)
            if let saveMessage {
                Text(saveMessage)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 10)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: opportunity.id)
    }

    private var leaveText: String {
        let plan = opportunity
        let crossYear = !calendar.isDate(plan.startDate, equalTo: plan.endDate, toGranularity: .year)
        var previous: Date?
        return plan.segments.compactMap { segment -> String? in
            guard segment.kind == .leaveRequired || segment.kind == .adjustmentWorkday else { return nil }
            let date = segment.date
            var text = ""
            if crossYear, previous.map({ !calendar.isDate($0, equalTo: date, toGranularity: .year) }) ?? true {
                text += "\(calendar.component(.year, from: date))年"
            }
            if previous.map({ !calendar.isDate($0, equalTo: date, toGranularity: .month) }) ?? true {
                text += "\(calendar.component(.month, from: date))月"
            }
            text += "\(calendar.component(.day, from: date))日"
            if segment.kind == .adjustmentWorkday {
                text += "（周\(VacationCalendarLayout.weekday(date, calendar: calendar))补班）"
            }
            previous = date
            return text
        }.joined(separator: "、")
    }

    @ViewBuilder
    private var conflictDetail: some View {
        if let dates = conflicts(for: opportunity), !dates.isEmpty {
            Label(LF("Busy on %@", datesText(dates)), systemImage: "exclamationmark.circle")
                .font(.callout.monospacedDigit())
                .foregroundStyle(CalendarGridPalette.workday)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actions: some View {
        HStack(spacing: 14) {
            Button { onLocate(opportunity.focusDate) } label: {
                Label("查看月历", systemImage: "calendar")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("vacation-locate")
            Button(action: copyPlanImage) {
                Label("复制方案图", systemImage: "doc.on.doc")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("vacation-copy-image")
            .help("仅复制日期与假期安排，不包含日程或冲突信息")
            Spacer(minLength: 0)
            if eventService.authorizationStatus != .fullAccess {
                Button(L("Connect Calendar")) {
                    connecting = true
                    Task {
                        _ = await CalendarItemCreationKind.event.connect(to: eventService)
                        connecting = false
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(CalendarGridPalette.today)
                .disabled(connecting)
                .help("允许读取日历后，才能检查冲突和添加请假占位。")
                .accessibilityIdentifier("vacation-connect")
            } else if eventService.writableCalendars.isEmpty {
                Text("没有可写日历")
            } else {
                Button("预览日历占位…") {
                    saveMessage = nil
                    previewing = true
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("vacation-preview")
                .popover(isPresented: $previewing, arrowEdge: .bottom) { reservationPreview }
            }
        }
        .font(.system(size: 12))
        .frame(minHeight: 30)
    }

    private func rangeText(_ plan: VacationOpportunity) -> String {
        datesText([plan.startDate, plan.endDate], separator: " – ")
    }

    private func compactSummary(_ plan: VacationOpportunity) -> some View {
        Text("请 \(plan.leaveDaysRequired) 休 \(plan.continuousRestDays)")
            .monospacedDigit()
            .frame(width: 74, alignment: .leading)
    }

    private func conflictText(_ plan: VacationOpportunity) -> String {
        guard let dates = conflicts(for: plan) else { return refreshing ? "复查中" : L("Not checked") }
        return dates.isEmpty ? L("No conflicts") : "\(dates.count) 天冲突"
    }

    private func conflictStatus(_ plan: VacationOpportunity) -> some View {
        let warning = conflicts(for: plan)?.isEmpty == false
        return HStack(spacing: 4) {
            if warning { Image(systemName: "exclamationmark.circle") }
            Text(conflictText(plan))
        }
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(warning ? CalendarGridPalette.workday : Color.secondary)
        .frame(width: 78, alignment: .trailing)
    }

    private func planRow(_ plan: VacationOpportunity) -> some View {
        let selected = plan.id == opportunity.id
        let range = rangeText(plan)
        let label = options.label(for: plan, canRecommend: canRecommend)
        return Button {
            selectedID = plan.id
        } label: {
            HStack(spacing: 6) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? CalendarGridPalette.today : Color.secondary)
                    .frame(width: 17)
                Text(label)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? CalendarGridPalette.today : Color.secondary)
                    .frame(width: 46, alignment: .leading)
                Text(range).frame(maxWidth: .infinity, alignment: .leading)
                compactSummary(plan)
                conflictStatus(plan)
            }
            .font(.system(size: 13, weight: selected ? .semibold : .regular).monospacedDigit())
            .padding(.horizontal, 9)
            .frame(minHeight: 33)
            .background(Color.accentColor.opacity(selected ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(PlannerRowStyle())
        .accessibilityLabel([label, range, plan.summary, conflictText(plan)].joined(separator: "，"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("vacation-plan-\(plan.holidayName)-\(range)")
    }

    private var reservationPreview: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("预览日历占位").font(.headline)
            Text(datesText(opportunity.leaveDates, includeYear: true))
                .font(.body.monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
            Picker("写入日历", selection: $calendarID) {
                Text("请选择日历").tag("")
                ForEach(eventService.writableCalendars, id: \.calendarIdentifier) { target in
                    Text(VacationCalendarScopeView.name(for: target)).tag(target.calendarIdentifier)
                }
            }
            .accessibilityIdentifier("vacation-target-calendar")

            if let request = previewRequest, previewBusyDays != nil {
                VacationCalendarScopeView(
                    title: "已复查",
                    calendars: eventService.calendars.filter { request.calendarIDs.contains($0.calendarIdentifier) }
                )
                conflictDetail
                Text("每天新增一个全天「\(VacationOpportunity.placeholderTitle)」，跳过已有同名占位。不会提交请假申请。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Text(L("Select a calendar to check timed conflicts and preview leave dates."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let saveMessage { Text(saveMessage).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("取消", action: clearPreview).keyboardShortcut(.cancelAction)
                Button("确认添加", action: reserve)
                    .disabled(previewBusyDays == nil)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("vacation-confirm")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(width: 348)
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
        dates.map { date in
            let year = includeYear ? "\(calendar.component(.year, from: date))/" : ""
            return "\(year)\(calendar.component(.month, from: date))/\(calendar.component(.day, from: date))"
        }.joined(separator: separator)
    }
}

private struct PlannerRowStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.09 : (hovering ? 0.045 : 0)), in: RoundedRectangle(cornerRadius: 8))
            .onHover { hovering = $0 }
    }
}

struct VacationCalendarLayout {
    struct Day: Identifiable {
        let date: Date
        let kind: VacationSegmentKind?
        let joinsPrevious: Bool
        let joinsNext: Bool
        var id: Date { date }

        func calendarDay(
            using factory: CalendarDayFactory, preferences: MenuBarPreferences, holidays: [HolidayOccurrence]
        ) -> CalendarDay {
            let enabled = preferences.enabledHolidayIDs
            let visible = enabled.isEmpty ? holidays : holidays.filter { enabled.contains($0.holidaySetID) }
            return factory.makeDay(for: date, preferences: preferences, holidays: visible)
        }

        func subtitle(for day: CalendarDay, showLunar: Bool) -> String? {
            if kind == .adjustmentWorkday { return "补班" }
            return CalendarDayDisplayMetadata.gridSubtitle(for: day, showsLunar: showLunar)
        }
    }

    private static let symbols = ["日", "一", "二", "三", "四", "五", "六"]
    let weekdays: [String]
    let days: [Day]

    static func weekday(_ date: Date, calendar: Calendar) -> String {
        symbols[calendar.component(.weekday, from: date) - 1]
    }

    init(plan: VacationOpportunity, calendar: Calendar) {
        let first = calendar.firstWeekday - 1
        weekdays = (0..<7).map { Self.symbols[(first + $0) % 7] }
        let leading = (calendar.component(.weekday, from: plan.startDate) - calendar.firstWeekday + 7) % 7
        let count = (leading + plan.segments.count + 6) / 7 * 7
        func kind(at index: Int) -> VacationSegmentKind? {
            guard plan.segments.indices.contains(index) else { return nil }
            return plan.segments[index].kind
        }
        func band(at index: Int) -> VacationSegmentKind? {
            switch kind(at: index) {
            case .adjustmentWorkday: .leaveRequired
            case .bridgeRestDay: .weekend
            case let other: other
            }
        }
        days = (0..<count).compactMap { position in
            let index = position - leading
            guard let date = calendar.date(byAdding: .day, value: index, to: plan.startDate) else { return nil }
            let bandKind = band(at: index)
            return Day(
                date: calendar.startOfDay(for: date), kind: kind(at: index),
                joinsPrevious: bandKind != nil && position % 7 != 0 && bandKind == band(at: index - 1),
                joinsNext: bandKind != nil && position % 7 != 6 && bandKind == band(at: index + 1)
            )
        }
    }
}

private struct VacationCalendarView: View {
    @Environment(\.calendar) private var calendar
    let plan: VacationOpportunity
    let conflicts: [Date]
    let today: Date
    let preferences: MenuBarPreferences
    let holidays: [Date: [HolidayOccurrence]]

    var body: some View {
        let layout = VacationCalendarLayout(plan: plan, calendar: calendar)
        let factory = CalendarDayFactory(calendar: calendar, now: { today })
        let crossesMonth = !calendar.isDate(plan.startDate, equalTo: plan.endDate, toGranularity: .month)
        let showLunar = preferences.showGridLunar && LocaleFeatureAvailability.showLunarFeatures
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 4) {
            ForEach(layout.weekdays, id: \.self) { weekday in
                CalendarGridWeekday(
                    symbol: weekday, highlighted: preferences.highlightWeekends && (weekday == "六" || weekday == "日")
                )
                .accessibilityHidden(true)
            }
            ForEach(layout.days) { slot in
                let day = slot.calendarDay(using: factory, preferences: preferences, holidays: holidays[slot.date] ?? [])
                cell(slot, day: day, crossesMonth: crossesMonth, showLunar: showLunar)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vacation-calendar")
    }

    private func cell(
        _ slot: VacationCalendarLayout.Day, day: CalendarDay, crossesMonth: Bool, showLunar: Bool
    ) -> some View {
        let style = style(for: slot.kind)
        let busy = conflicts.contains(day.date)
        let dimmed = slot.kind == nil && !day.isToday
        let month = calendar.component(.month, from: day.date)
        let showMonth = crossesMonth && day.solarText == "1" && slot.kind != nil
        let weekday = VacationCalendarLayout.weekday(day.date, calendar: calendar)
        let subtitle = slot.subtitle(for: day, showLunar: showLunar)
        let label = ["\(month)月\(day.solarText)日 周\(weekday)", day.isToday ? "今天" : nil,
                     subtitle, style.description, busy ? "有定时日程冲突" : nil].compactMap { $0 }.joined(separator: "，")
        return VStack(spacing: 0) {
            CalendarGridDayNumber(day: day, badge: style.badge, badgeColor: style.color, month: showMonth ? month : nil)
                .opacity(dimmed ? 0.55 : 1)
            Group {
                if slot.kind == .adjustmentWorkday {
                    Text(subtitle ?? "").font(.system(size: 11, weight: .medium))
                        .foregroundStyle(CalendarGridPalette.workdayLabel)
                } else {
                    CalendarGridDaySubtitle(day: day, subtitle: subtitle, isDimmed: dimmed)
                }
            }
            .padding(.horizontal, 2.5)
            .frame(maxWidth: .infinity)
            .frame(height: 13)
            Circle().fill(busy ? CalendarGridPalette.workday : Color.clear)
                .frame(width: 4, height: 4).frame(height: 7)
        }
        .frame(height: 44, alignment: .top)
        .background {
            CalendarDayHighlight.shape(joinsPrevious: slot.joinsPrevious, joinsNext: slot.joinsNext).fill(style.fill)
            if day.isToday {
                RoundedRectangle(cornerRadius: CalendarDayHighlight.cornerRadius)
                    .strokeBorder(CalendarGridPalette.selectionBorder, lineWidth: 1.5)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityHidden(slot.kind == nil && !day.isToday)
        .help(label)
    }

    private func style(for kind: VacationSegmentKind?) -> (badge: String?, description: String?, color: Color, fill: Color) {
        switch kind {
        case .statutoryHoliday:
            ("休", "节假日", CalendarGridPalette.holidayLabel, CalendarGridPalette.holidayFill)
        case .leaveRequired, .adjustmentWorkday:
            ("请", "需要请假", CalendarGridPalette.today, CalendarGridPalette.selectionFill)
        case .weekend, .bridgeRestDay:
            (nil, "周末休息", .primary, .primary.opacity(0.045))
        case nil:
            (nil, nil, .secondary, .clear)
        }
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
