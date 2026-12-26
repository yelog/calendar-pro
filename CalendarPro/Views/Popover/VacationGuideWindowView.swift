import EventKit
import SwiftUI

struct VacationGuideScrollTargetResolver {
    let calendar: Calendar
    let preferredMonth: Int

    func initialGroup(in groups: [VacationOptions], year: Int, planningFrom: Date?) -> Date? {
        if let planningFrom {
            let day = calendar.startOfDay(for: planningFrom)
            return groups.first { $0.recommended.canPlan(from: day) }?.id
        }
        let target = targetOpportunity(in: groups.map(\.recommended), displayedYear: year)
        return groups.first { $0.recommended.id == target?.id }?.id
    }

    func targetOpportunity(in opportunities: [VacationOpportunity], displayedYear: Int) -> VacationOpportunity? {
        guard !opportunities.isEmpty else {
            return nil
        }

        guard let monthInterval = monthInterval(for: displayedYear) else {
            return opportunities.first
        }

        if let currentMonthMatch = opportunities.first(where: { opportunity in
            opportunity.endDate >= monthInterval.start && opportunity.startDate < monthInterval.end
        }) {
            return currentMonthMatch
        }

        if let nextOpportunity = opportunities.first(where: { $0.startDate >= monthInterval.end }) {
            return nextOpportunity
        }

        return opportunities.last
    }

    private func monthInterval(for year: Int) -> DateInterval? {
        guard let monthStart = calendar.date(from: DateComponents(year: year, month: preferredMonth, day: 1)) else {
            return nil
        }

        return calendar.dateInterval(of: .month, for: monthStart)
    }
}

/// Only value types cross the executor boundary. A budget change filters the same checked year.
struct VacationGuideRequest: Equatable, Sendable {
    static let budgets = 1...5
    let year: Int
    let calendar: Calendar
    let planningFrom: Date?
    let workRegionID: String?
    let holidaySets: [String]
    let holidayRevision: Int
    var eventRevision: Int
    let calendarIDs: [String]?

    /// Keep the scroll position, selection and any open preview on an EventKit notification.
    /// A different year, time zone, dataset or source scope must never reuse the old list.
    func hasSameScope(as other: Self) -> Bool {
        var previous = self
        previous.eventRevision = other.eventRevision
        return previous == other
    }

    enum Content: Sendable {
        case advanceYear
        case list(VacationPlanningService.CandidateYear, checkedIDs: [String], warning: String?)
        case message(title: String, detail: String)
    }

    @concurrent
    func load(
        allowAdvance: Bool,
        makeRegistry: @Sendable () -> HolidayProviderRegistry,
        checkBusy: @Sendable ([DateInterval], [String], Calendar) throws -> Set<Date>? = EventService.plannerBusyDays
    ) async -> Content {
        guard let region = workRegionID, ["mainland-cn", "hong-kong"].contains(region) else {
            return .message(title: "当前工作地区暂不支持拼假", detail: "请选择中国大陆或香港作为工作地区。")
        }
        let setID = region == "hong-kong" ? "public-holidays" : MainlandCNProvider.statutoryHolidaySetID
        guard holidaySets.isEmpty || holidaySets.contains(setID) else {
            return .message(title: "节假日未启用", detail: "请先在地区设置中启用工作地区的假日。")
        }
        let registry = makeRegistry()
        switch registry.provider(for: region)?.datasetAvailability(forYear: year) {
        case .cache, .bundled: break
        case .missing:
            return .message(
                title: "\(year)年法定节假日数据尚未同步",
                detail: "CalendarPro 尚未获取到该年份的法定节假日与调休数据。联网后可在“设置 > 地区与节假日”中手动刷新，或等待自动更新。"
            )
        case .invalid:
            return .message(
                title: "\(year)年法定节假日数据无法读取",
                detail: "节假日数据文件可能已损坏。请检查网络后重试，或在“设置 > 地区与节假日”中手动刷新。"
            )
        case nil: return .message(title: "未找到可用休假机会", detail: "当前工作地区没有可用的节假日数据。")
        }

        do {
            try Task.checkCancellation()
            let service = VacationPlanningService(registry: registry, calendar: calendar, maxLeaveDays: Self.budgets.upperBound)
            // Hiding make-up days on the main grid must not turn them into days off.
            let candidates = try service.candidates(forYear: year, activeRegionIDs: [region], enabledHolidaySetIDs: [])
            guard candidates.groups.contains(where: { !$0.plans.isEmpty }) else {
                return .message(title: "未找到可用休假机会", detail: "当前节假日数据未生成可用的拼假方案。")
            }
            if allowAdvance, let planningFrom, calendar.component(.year, from: planningFrom) == year {
                let today = calendar.startOfDay(for: planningFrom)
                // Conflicts affect ranking, not whether any trip can still be taken.
                if !candidates.groups.contains(where: { $0.plans.contains { $0.canPlan(from: today) } }) {
                    return .advanceYear
                }
            }
            try Task.checkCancellation()
            var busyDays: Set<Date>?
            if let calendarIDs, !calendarIDs.isEmpty {
                busyDays = try checkBusy(candidates.conflictRanges, calendarIDs, calendar)
            }
            try Task.checkCancellation()
            return .list(
                candidates.ranked(against: busyDays ?? []),
                checkedIDs: busyDays == nil ? [] : calendarIDs ?? [],
                warning: adjustmentWarning(for: candidates)
            )
        } catch {
            return .message(title: "休假建议暂时无法生成", detail: "请稍后重试，或检查当前节假日数据。")
        }
    }

    private func adjustmentWarning(for candidates: VacationPlanningService.CandidateYear) -> String? {
        guard workRegionID == "mainland-cn" else { return nil }
        if !holidaySets.isEmpty && !holidaySets.contains(MainlandCNProvider.adjustmentWorkdaySetID) {
            return "月历已隐藏补班标记，休假计算仍会计入补班。"
        }
        let hasAdjustments = candidates.holidays.contains { date, holidays in
            calendar.component(.year, from: date) == year && holidays.contains { $0.kind == .workingAdjustmentDay }
        }
        return hasAdjustments ? nil : "\(year) 年数据未包含调休上班日记录，推荐结果仅基于现有数据。"
    }
}

struct VacationGuideWindowView: View {

    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var eventService: EventService
    let cacheStore: HolidayCacheStore
    let makeRegistry: @Sendable () -> HolidayProviderRegistry
    let today: Date
    let onLocateDate: (Date) -> Void
    let onClose: () -> Void

    @State private var displayedYear: Int
    @State private var budget: Int
    @State private var loaded: (request: VacationGuideRequest, content: VacationGuideRequest.Content)?
    @State private var showCalculator = false
    @State private var rangeStart: Date
    @State private var rangeEnd: Date
    @State private var offset = 5
    @State private var planningFrom: Date?
    @State private var expandedID: Date?
    @State private var selections: [Date: DateInterval] = [:]
    @State private var showingRules = false
    @FocusState private var listFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let preferredMonth: Int
    private var scrollTargetResolver: VacationGuideScrollTargetResolver {
        VacationGuideScrollTargetResolver(calendar: settingsStore.displayCalendar, preferredMonth: preferredMonth)
    }

    init(
        settingsStore: SettingsStore,
        eventService: EventService,
        referenceMonth: Date,
        today: Date,
        planningFrom: Date?,
        cacheStore: HolidayCacheStore = .default,
        makeRegistry: @escaping @Sendable () -> HolidayProviderRegistry = { .live },
        onLocateDate: @escaping (Date) -> Void,
        onClose: @escaping () -> Void
    ) {
        let scrollCalendar = settingsStore.displayCalendar

        self.settingsStore = settingsStore
        self.cacheStore = cacheStore
        self.makeRegistry = makeRegistry
        self.today = today
        self.eventService = eventService
        let month = scrollCalendar.dateInterval(of: .month, for: referenceMonth)
        _rangeStart = State(initialValue: month?.start ?? referenceMonth)
        _rangeEnd = State(initialValue: month?.end.addingTimeInterval(-1) ?? referenceMonth)
        _budget = State(initialValue: VacationGuideRequest.budgets.upperBound)
        self.onLocateDate = onLocateDate
        self.onClose = onClose
        _planningFrom = State(initialValue: planningFrom)
        preferredMonth = scrollCalendar.component(.month, from: referenceMonth)
        _displayedYear = State(initialValue: scrollCalendar.component(.year, from: referenceMonth))
    }

    var body: some View {
        let request = input
        let current = loaded?.request.hasSameScope(as: request) == true ? loaded?.content : nil
        let refreshing = current != nil && loaded?.request.eventRevision != request.eventRevision
        return VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if showCalculator {
                calculator.padding(.vertical, 12)
            } else {
                content(current, refreshing: refreshing)
            }
            Divider()
            footer(current, refreshing: refreshing)
        }
        .calendarToolPanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vacation-guide-content")
        .appTimeContext(settingsStore)
        .calendarTheme(settingsStore)
        .task(id: request) {
            guard loaded?.request != request else { return }
            let next = await request.load(allowAdvance: loaded == nil, makeRegistry: makeRegistry)
            guard !Task.isCancelled, request == input else { return }
            if case .advanceYear = next {
                displayedYear += 1
                return
            }
            let keepSelection = loaded?.request.year == request.year && loaded?.request.workRegionID == request.workRegionID
            updateSelection(in: next, keepSelection: keepSelection)
            loaded = (request, next)
        }
        .onChange(of: budget) {
            if let current { updateSelection(in: current, keepSelection: true) }
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Text(L("Leave planner"))
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if !showCalculator {
                    YearNavigation(displayedYear: Binding(
                        get: { displayedYear },
                        set: { planningFrom = nil; displayedYear = $0 }
                    ))
                }
                PanelCloseButton(action: onClose)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("vacation-close")
            }
            .themeGlassGroup()
            HStack {
                Picker("查看", selection: $showCalculator) {
                    Text("拼假建议").tag(false)
                    Text("工作日计算").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 176)
                .accessibilityIdentifier("vacation-mode")
                Spacer()
                if !showCalculator {
                    Picker(selection: $budget) {
                        ForEach(VacationGuideRequest.budgets, id: \.self) { days in
                            Text("\(days) 天").tag(days)
                        }
                    } label: {
                        Text("最多请假").foregroundStyle(.secondary)
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                    .accessibilityIdentifier("vacation-budget")
                }
            }
        }
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private func content(_ current: VacationGuideRequest.Content?, refreshing: Bool) -> some View {
        switch current {
        case .advanceYear, nil:
            ProgressView("正在生成拼假建议…")
                .controlSize(.small)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("vacation-loading")
        case let .list(year, checkedIDs, warning):
            if let warning { warningBanner(warning).padding(.top, 8) }
            opportunityList(
                year.options(maxLeaveDays: budget, planningFrom: planningFrom),
                holidays: year.holidays, checkedIDs: checkedIDs, refreshing: refreshing
            )

        case let .message(title, detail):
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))

                Text(detail)
                    .font(.system(size: 12, weight: .regular, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func opportunityList(
        _ groups: [VacationOptions], holidays: [Date: [HolidayOccurrence]], checkedIDs: [String], refreshing: Bool
    ) -> some View {
        let regionName = workRegionName
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(groups) { group in
                        VacationOpportunityCardView(
                            options: group,
                            workRegionName: regionName,
                            today: today,
                            preferences: settingsStore.menuBarPreferences,
                            holidays: holidays,
                            eventService: eventService,
                            checkedIDs: checkedIDs,
                            refreshing: refreshing,
                            isExpanded: group.id == expandedID,
                            selectedID: $selections[group.id],
                            onToggle: { expand(expandedID == group.id ? nil : group.id) },
                            onLocate: onLocateDate
                        )
                        .id(group.id)
                        .overlay(alignment: .bottom) {
                            if group.id != expandedID, group.id != groups.last?.id {
                                Divider().padding(.horizontal, 8)
                            }
                        }
                    }
                }
            }
            .mask {
                // Fade clipped rows before they meet the fixed toolbar and status line.
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 14)
                }
            }
            .padding(.horizontal, -6)
            .focusable()
            .focusEffectDisabled()
            .focused($listFocused)
            .onAppear { listFocused = true }
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
                guard press.modifiers.isDisjoint(with: [.command, .control, .option, .shift]) else { return .ignored }
                return navigate(press.key, groups: groups)
            }
            .task(id: expandedID) {
                guard let expandedID else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                proxy.scrollTo(expandedID, anchor: .top)
            }
        }
    }

    private func expand(_ id: Date?) {
        listFocused = true
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.17)) { expandedID = id }
    }

    private func navigate(_ key: KeyEquivalent, groups: [VacationOptions]) -> KeyPress.Result {
        let index = groups.firstIndex { $0.id == expandedID }
        if key == .upArrow || key == .downArrow {
            let next = key == .upArrow ? (index ?? groups.count) - 1 : (index ?? -1) + 1
            if groups.indices.contains(next) { expand(groups[next].id) }
        } else if let index {
            let group = groups[index]
            let plans = group.plans
            let selected = plans.firstIndex { $0.id == selections[group.id] } ?? 0
            let next = selected + (key == .leftArrow ? -1 : 1)
            if plans.indices.contains(next) { selections[group.id] = plans[next].id }
        }
        return .handled
    }

    private func footer(_ current: VacationGuideRequest.Content?, refreshing: Bool) -> some View {
        HStack(spacing: 6) {
            Button { showingRules.toggle() } label: {
                HStack(spacing: 4) {
                    Text(workRegionName + (settingsStore.menuBarPreferences.workRegionID == "mainland-cn" ? " · 双休，含补班" : " · 周末双休"))
                    Image(systemName: "info.circle")
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("vacation-rules")
            .popover(isPresented: $showingRules, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("计算依据").font(.headline)
                    Text("按工作地区的节假日和周六、周日双休计算，补班日视为工作日。")
                    if !showCalculator {
                        Text("优先选择日程冲突天数少的方案，再考虑连休天数、请假成本和补班。")
                        Divider()
                        Text(dataStatusText).foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .padding(14)
                .frame(width: 278)
            }
            Spacer(minLength: 0)
            if !showCalculator, case let .list(_, checkedIDs, _) = current {
                if eventService.authorizationStatus != .fullAccess {
                    Text("未授权 · 未检查冲突")
                } else if refreshing {
                    Text("正在复查冲突…")
                } else if checkedIDs.isEmpty {
                    Text("未检查冲突").help(L("No sources checked. Choosing a destination checks that calendar only."))
                } else {
                    VacationCalendarScopeView(
                        title: "已检查",
                        calendars: eventService.calendars.filter { checkedIDs.contains($0.calendarIdentifier) }
                    )
                }
            }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
        .padding(.top, 10)
    }

    private struct YearNavigation: View {
        @Environment(\.usesLiquidGlass) private var usesLiquidGlass
        @Binding var displayedYear: Int

        var body: some View {
            HStack(spacing: 6) {
                yearButton(systemImage: "chevron.left", label: L("Previous Year")) { displayedYear -= 1 }
                    .accessibilityIdentifier("vacation-previous-year")

                Text(verbatim: "\(displayedYear)年")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .frame(minWidth: 56)

                yearButton(systemImage: "chevron.right", label: L("Next Year")) { displayedYear += 1 }
                    .accessibilityIdentifier("vacation-next-year")
            }
            .background(usesLiquidGlass ? Color.clear : Color.primary.opacity(0.06), in: Capsule())
            .themeControlGlass()
        }

        private func yearButton(systemImage: String, label: String, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
        }
    }

    private func warningBanner(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(Color.orange)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.orange.opacity(0.12))
            }
    }

    private var workRegionName: String {
        workProvider?.descriptor.displayName ?? "未设置工作地区"
    }

    static func conflictCalendarIDs(
        for preferences: MenuBarPreferences, authorization: EKAuthorizationStatus, availableIDs: [String]
    ) -> [String]? {
        guard authorization == .fullAccess, let selected = CalendarSearchScope(preferences).calendars else {
            return nil
        }
        // An empty saved filter means all calendars. A stale selection matching
        // no available calendars must never broaden the query or imply a check.
        let ids = selected.isEmpty ? availableIDs : availableIDs.filter { selected.contains($0) }
        return ids.isEmpty ? nil : ids
    }

    private var input: VacationGuideRequest {
        let preferences = settingsStore.menuBarPreferences
        let ids = Self.conflictCalendarIDs(
            for: preferences, authorization: eventService.authorizationStatus,
            availableIDs: eventService.calendars.map(\.calendarIdentifier)
        )
        return VacationGuideRequest(
            year: displayedYear,
            calendar: CalendarItemDateResolver.snapshot(settingsStore.displayCalendar),
            planningFrom: planningFrom,
            workRegionID: preferences.workRegionID,
            holidaySets: preferences.enabledHolidayIDs,
            holidayRevision: settingsStore.holidayDataRevision,
            eventRevision: ids == nil ? 0 : eventService.storeChangeRevision,
            calendarIDs: ids
        )
    }

    private func updateSelection(in content: VacationGuideRequest.Content, keepSelection: Bool) {
        guard case let .list(year, _, _) = content else { return }
        let groups = year.options(maxLeaveDays: budget, planningFrom: planningFrom)
        let target = scrollTargetResolver.initialGroup(in: groups, year: displayedYear, planningFrom: planningFrom)
        guard keepSelection, case .list = loaded?.content else {
            expandedID = target
            selections.removeAll()
            return
        }
        // A broader budget can merge adjacent holidays into one trip.
        if let id = expandedID, !groups.contains(where: { $0.id == id }) {
            expandedID = groups.first { $0.recommended.id.contains(id) }?.id ?? target
        }
        selections = selections.filter { id, interval in
            groups.first { $0.id == id }?.plans.contains { $0.id == interval } == true
        }
    }

    private var calculator: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DatePicker("开始日期", selection: $rangeStart, displayedComponents: .date)
                    .accessibilityIdentifier("workday-start")
                DatePicker("结束日期", selection: $rangeEnd, displayedComponents: .date)
                    .accessibilityIdentifier("workday-end")
                Divider()
                workdayResult
                Text("含起止两天。补班计入工作日，节假日与周末重合时只计算一次。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Divider()
                HStack {
                    Text("开始日期之后的第")
                    TextField("天数", value: $offset, format: .number.grouping(.never))
                        .frame(width: 66)
                        .accessibilityIdentifier("workday-offset")
                    Text("个工作日")
                }
                offsetResult
            }
            .datePickerStyle(.stepperField)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var workdayResult: some View {
        let result = Result {
            try VacationPlanningService(registry: makeRegistry(), calendar: settingsStore.displayCalendar)
                .workdaySummary(from: rangeStart, through: rangeEnd, regionID: input.workRegionID ?? "")
        }
        switch result {
        case .success(let summary):
            Text("\(summary.workdays) 个工作日")
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .accessibilityIdentifier("workday-result")
            Text("共 \(summary.totalDays) 天 · 休息 \(summary.totalDays - summary.workdays) 天")
            Text("合计 \(summary.totalDays / 7) 周零 \(summary.totalDays % 7) 天")
                .foregroundStyle(.secondary)
            Text("节假日 \(summary.holidays) 天 · 补班 \(summary.adjustmentWorkdays) 天")
                .foregroundStyle(.secondary)
        case .failure(let error):
            warningBanner(error.localizedDescription)
        }
    }

    @ViewBuilder
    private var offsetResult: some View {
        let result = Result {
            try VacationPlanningService(registry: makeRegistry(), calendar: settingsStore.displayCalendar)
                .workday(offset, after: rangeStart, regionID: input.workRegionID ?? "")
        }
        switch result {
        case .success(let date):
            Text(date, format: .dateTime.year().month().day().weekday())
                .font(.title2.bold())
                .accessibilityIdentifier("workday-offset-result")
        case .failure(let error):
            warningBanner(error.localizedDescription)
        }
    }

    private var dataStatusText: String {
        switch workDatasetAvailability {
        case .cache:
            if let manifest = try? cacheStore.cachedManifest() {
                let formatter = DateFormatter()
                formatter.calendar = settingsStore.displayCalendar
                formatter.timeZone = settingsStore.effectiveTimeZone
                formatter.dateFormat = "yyyy/M/d HH:mm"
                let date = formatter.string(from: manifest.generatedAt)
                return "节假日缓存 v\(manifest.version)\n数据生成于 \(date)"
            }
            return "基于缓存节假日数据生成"
        case .bundled:
            return "基于内置节假日数据生成"
        case .missing:
            return "未找到 \(displayedYear) 年法定节假日数据"
        case .invalid:
            return "\(displayedYear) 年法定节假日数据无法读取"
        case nil:
            return "节假日数据来源不可用"
        }
    }

    private var workProvider: (any HolidayProvider)? {
        makeRegistry().provider(for: settingsStore.menuBarPreferences.workRegionID ?? "")
    }

    private var workDatasetAvailability: HolidayDatasetAvailability? {
        workProvider?.datasetAvailability(forYear: displayedYear)
    }
}

struct VacationCalendarScopeView: View {
    let title: String
    let calendars: [EKCalendar]
    @State private var showingSources = false

    static func name(for calendar: EKCalendar) -> String {
        [calendar.source?.title, calendar.title].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        Button {
            showingSources.toggle()
        } label: {
            HStack(spacing: 4) {
                Text(title)
                Text(LF("%d calendars", calendars.count))
                Image(systemName: "chevron.right").imageScale(.small)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(.system(size: 11.5))
        .accessibilityIdentifier("vacation-calendar-scope")
        .popover(isPresented: $showingSources, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Only timed busy events on leave dates are checked."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(calendars, id: \.calendarIdentifier) { calendar in
                            Text(Self.name(for: calendar))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 180)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(width: 268)
        }
    }
}
