import EventKit
import SwiftUI

struct VacationGuideScrollTargetResolver {
    let calendar: Calendar
    let preferredMonth: Int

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

struct VacationGuideWindowView: View {
    private enum ContentState {
        case loading
        case list([VacationOptions], checkedIDs: [String])
        case message(title: String, detail: String)
    }

    private struct Input: Equatable {
        let year: Int
        let budget: Int
        let calendar: Calendar
        let workRegionID: String?
        let holidaySets: [String]
        let holidayRevision: Int
        let eventRevision: Int
        let calendarIDs: [String]?
    }

    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var eventService: EventService
    let cacheStore: HolidayCacheStore
    let registry: HolidayProviderRegistry
    let onLocateDate: (Date) -> Void
    let onClose: () -> Void

    @State private var displayedYear: Int
    @State private var budget: Int
    @State private var contentState = ContentState.loading
    @State private var showCalculator = false
    @State private var rangeStart: Date
    @State private var rangeEnd: Date
    @State private var offset = 5
    @State private var containerHeight: CGFloat = 0
    @State private var listViewportHeight: CGFloat = 0
    @State private var listContentHeight: CGFloat = 0
    @State private var lastReportedPreferredHeight: CGFloat = 0
    @Environment(\.colorScheme) private var colorScheme

    private let onPreferredHeightChange: ((CGFloat) -> Void)?
    private let preferredMonth: Int
    private var scrollTargetResolver: VacationGuideScrollTargetResolver {
        VacationGuideScrollTargetResolver(calendar: settingsStore.displayCalendar, preferredMonth: preferredMonth)
    }

    init(
        settingsStore: SettingsStore,
        eventService: EventService,
        referenceMonth: Date,
        cacheStore: HolidayCacheStore = .default,
        registry: HolidayProviderRegistry = .live,
        onLocateDate: @escaping (Date) -> Void,
        onClose: @escaping () -> Void,
        onPreferredHeightChange: ((CGFloat) -> Void)? = nil
    ) {
        let scrollCalendar = settingsStore.displayCalendar

        self.settingsStore = settingsStore
        self.cacheStore = cacheStore
        self.registry = registry
        self.eventService = eventService
        let month = scrollCalendar.dateInterval(of: .month, for: referenceMonth)
        _rangeStart = State(initialValue: month?.start ?? referenceMonth)
        _rangeEnd = State(initialValue: month?.end.addingTimeInterval(-1) ?? referenceMonth)
        _budget = State(initialValue: 5)
        self.onLocateDate = onLocateDate
        self.onClose = onClose
        self.onPreferredHeightChange = onPreferredHeightChange
        preferredMonth = scrollCalendar.component(.month, from: referenceMonth)
        _displayedYear = State(initialValue: scrollCalendar.component(.year, from: referenceMonth))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            Picker("查看", selection: $showCalculator) {
                Text("拼假建议").tag(false)
                Text("工作日计算").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .accessibilityIdentifier("vacation-mode")

            if showCalculator {
                calculator
            } else {
                Picker("最多请假", selection: $budget) {
                    ForEach(1...5, id: \.self) { days in
                        Text("\(days) 天").tag(days)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("vacation-budget")

                if let adjustmentWarningText {
                    warningBanner(adjustmentWarningText)
                }
                content
                footer
            }
        }
        .padding(PopoverSurfaceMetrics.outerPadding)
        .frame(width: 460, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .themePanelBackground { surfaceBackground }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vacation-guide-content")
        .appTimeContext(settingsStore)
        .calendarTheme(settingsStore)
        .onChange(of: input, initial: true) { _, request in
            contentState = loadContent(for: request)
        }
        .background(
            HeightReporter { height in
                containerHeight = height
                reportPreferredHeightIfNeeded()
            }
        )
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Leave planner"))
                    .font(.system(size: 18, weight: .bold, design: .rounded))

                Text("\(workRegionName) · 按周六、周日双休计算")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if !showCalculator {
                YearNavigation(displayedYear: $displayedYear)
            }

            PanelCloseButton(action: onClose)
        }
        .themeGlassGroup()
    }

    @ViewBuilder
    private var content: some View {
        switch contentState {
        case .loading:
            ProgressView()
        case let .list(opportunities, checkedIDs):
            opportunityList(opportunities, checkedIDs: checkedIDs)

        case let .message(title, detail):
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))

                Text(detail)
                    .font(.system(size: 12, weight: .regular, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 220, maxHeight: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(PopoverSurfaceMetrics.elevatedCardFillColor(for: colorScheme))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(PopoverSurfaceMetrics.elevatedCardBorderColor(for: colorScheme), lineWidth: 0.8)
            }
        }
    }

    private func opportunityList(_ groups: [VacationOptions], checkedIDs: [String]) -> some View {
        let opportunities = groups.map(\.recommended)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(groups) { group in
                        VacationOpportunityCardView(
                            options: group,
                            workRegionName: workRegionName,
                            eventService: eventService,
                            checkedIDs: checkedIDs,
                            onLocate: onLocateDate
                        )
                        .id(group.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
                .background(
                    HeightReporter { height in
                        listContentHeight = height
                        reportPreferredHeightIfNeeded()
                    }
                )
            }
            .frame(maxWidth: .infinity, minHeight: 110, maxHeight: .infinity, alignment: .top)
            .task(id: scrollTaskKey(for: opportunities)) {
                await scrollToPreferredOpportunity(in: opportunities, proxy: proxy)
            }
            .background(
                HeightReporter { height in
                    listViewportHeight = height
                    reportPreferredHeightIfNeeded()
                }
            )
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(dataStatusText)
            if eventService.authorizationStatus != .fullAccess {
                Text("未接入日历，暂不检查冲突或写入占位。")
            } else if case let .list(_, checkedIDs) = contentState {
                if checkedIDs.isEmpty {
                    Text(L("No sources checked. Choosing a destination checks that calendar only."))
                } else {
                    VacationCalendarScopeView(
                        title: L("Plan conflicts"),
                        calendars: eventService.calendars.filter { checkedIDs.contains($0.calendarIdentifier) }
                    )
                }
            }
        }
        .font(.system(size: 11, weight: .medium, design: .rounded))
        .foregroundStyle(.secondary)
    }

    private struct YearNavigation: View {
        @Environment(\.usesLiquidGlass) private var usesLiquidGlass
        @Binding var displayedYear: Int

        var body: some View {
            HStack(spacing: 6) {
                yearButton(systemImage: "chevron.left", label: L("Previous Year")) { displayedYear -= 1 }

                Text(verbatim: "\(displayedYear)年")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .frame(minWidth: 56)

                yearButton(systemImage: "chevron.right", label: L("Next Year")) { displayedYear += 1 }
            }
            .themeControlGlass()
        }

        private func yearButton(systemImage: String, label: String, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                    .background {
                        if !usesLiquidGlass {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(0.07))
                        }
                    }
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

    private var input: Input {
        let preferences = settingsStore.menuBarPreferences
        return Input(
            year: displayedYear,
            budget: budget,
            calendar: CalendarItemDateResolver.snapshot(settingsStore.displayCalendar),
            workRegionID: preferences.workRegionID,
            holidaySets: preferences.enabledHolidayIDs,
            holidayRevision: settingsStore.holidayDataRevision,
            eventRevision: eventService.storeChangeRevision,
            calendarIDs: Self.conflictCalendarIDs(
                for: preferences,
                authorization: eventService.authorizationStatus,
                availableIDs: eventService.calendars.map(\.calendarIdentifier)
            )
        )
    }

    private func loadContent(for request: Input) -> ContentState {
        guard let region = request.workRegionID, ["mainland-cn", "hong-kong"].contains(region) else {
            return .message(title: "当前工作地区暂不支持拼假", detail: "请选择中国大陆或香港作为工作地区。")
        }
        let setID = region == "hong-kong" ? "public-holidays" : MainlandCNProvider.statutoryHolidaySetID
        guard request.holidaySets.isEmpty || request.holidaySets.contains(setID) else {
            return .message(title: "节假日未启用", detail: "请先在地区设置中启用工作地区的假日。")
        }
        guard workDatasetAvailability == .cache || workDatasetAvailability == .bundled else {
            return missingDataState
        }

        do {
            let calendar = request.calendar
            let service = VacationPlanningService(registry: registry, calendar: calendar, maxLeaveDays: request.budget)
            var busyDays = Set<Date>()
            var checkedIDs: [String] = []
            if let ids = request.calendarIDs,
               let start = calendar.date(from: DateComponents(year: request.year, month: 1, day: 1)),
               let year = calendar.dateInterval(of: .year, for: start),
               let lower = calendar.date(byAdding: .day, value: -service.searchPaddingDays, to: year.start),
               let upper = calendar.date(byAdding: .day, value: service.searchPaddingDays, to: year.end) {
                busyDays = eventService.fetchBusyDays(
                    in: DateInterval(start: lower, end: upper),
                    enabledCalendarIDs: ids,
                    calendar: calendar
                )
                checkedIDs = ids
            }

            // A calendar display preference should not turn a compensatory workday into a free day.
            let options = try service.options(
                forYear: request.year,
                activeRegionIDs: [region],
                enabledHolidaySetIDs: [],
                busyDays: busyDays
            )
            return options.isEmpty ? missingDataState : .list(options, checkedIDs: checkedIDs)
        } catch {
            return .message(title: "休假建议暂时无法生成", detail: "请稍后重试，或检查当前节假日数据。")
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
            try VacationPlanningService(registry: registry, calendar: settingsStore.displayCalendar)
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
            try VacationPlanningService(registry: registry, calendar: settingsStore.displayCalendar)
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

    private var adjustmentWarningText: String? {
        let preferences = settingsStore.menuBarPreferences
        guard preferences.workRegionID == "mainland-cn" else {
            return nil
        }

        if !isHolidaySetEnabled("adjustment-workdays", in: preferences) {
            return "月历已隐藏补班标记，休假计算仍会计入补班。"
        }

        guard
            let workProvider,
            let holidays = try? workProvider.holidays(forYear: displayedYear),
            holidays.contains(where: { $0.kind == .statutoryHoliday }),
            !holidays.contains(where: { $0.kind == .workingAdjustmentDay })
        else {
            return nil
        }

        return "\(displayedYear) 年数据未包含调休上班日记录，推荐结果仅基于现有数据。"
    }

    private var dataStatusText: String {
        switch workDatasetAvailability {
        case .cache:
            if let manifest = try? cacheStore.cachedManifest() {
                return "基于缓存节假日数据 v\(manifest.version) 生成"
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
        registry.provider(for: input.workRegionID ?? "")
    }

    private var workDatasetAvailability: HolidayDatasetAvailability? {
        workProvider?.datasetAvailability(forYear: displayedYear)
    }

    private var missingDataState: ContentState {
        switch workDatasetAvailability {
        case .missing:
            return .message(
                title: "\(displayedYear)年法定节假日数据尚未同步",
                detail: "CalendarPro 尚未获取到该年份的法定节假日与调休数据。联网后可在“设置 > 地区与节假日”中手动刷新，或等待自动更新。"
            )
        case .invalid:
            return .message(
                title: "\(displayedYear)年法定节假日数据无法读取",
                detail: "节假日数据文件可能已损坏。请检查网络后重试，或在“设置 > 地区与节假日”中手动刷新。"
            )
        case .cache, .bundled, nil:
            return .message(
                title: "未找到可用休假机会",
                detail: "当前节假日数据未生成可用的拼假方案。"
            )
        }
    }

    private func isHolidaySetEnabled(_ holidaySetID: String, in preferences: MenuBarPreferences) -> Bool {
        preferences.enabledHolidayIDs.isEmpty || preferences.enabledHolidayIDs.contains(holidaySetID)
    }

    private func scrollTaskKey(for opportunities: [VacationOpportunity]) -> String {
        let opportunityIDs = opportunities.map { String($0.startDate.timeIntervalSinceReferenceDate) }.joined(separator: "|")
        return "\(displayedYear)-\(opportunityIDs)"
    }

    @MainActor
    private func scrollToPreferredOpportunity(
        in opportunities: [VacationOpportunity],
        proxy: ScrollViewProxy
    ) async {
        guard let target = scrollTargetResolver.targetOpportunity(in: opportunities, displayedYear: displayedYear) else {
            return
        }

        try? await Task.sleep(nanoseconds: 50_000_000)
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            proxy.scrollTo(target.id, anchor: .top)
        }
    }

    private func reportPreferredHeightIfNeeded() {
        guard !showCalculator, case .list = contentState else { return }
        guard containerHeight > 0, listViewportHeight > 0, listContentHeight > 0 else { return }

        let preferredHeight = containerHeight - listViewportHeight + listContentHeight
        guard abs(preferredHeight - lastReportedPreferredHeight) > 1 else { return }

        lastReportedPreferredHeight = preferredHeight
        onPreferredHeightChange?(preferredHeight)
    }

    private var surfaceBackground: some View {
        RoundedRectangle(cornerRadius: PopoverSurfaceMetrics.cornerRadius, style: .continuous)
            .fill(PopoverSurfaceMetrics.floatingPanelBaseFill(for: colorScheme))
            .overlay(
                RoundedRectangle(cornerRadius: PopoverSurfaceMetrics.cornerRadius, style: .continuous)
                    .fill(PopoverSurfaceMetrics.floatingPanelTintOverlay(accent: .accentColor, for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: PopoverSurfaceMetrics.cornerRadius, style: .continuous)
                    .stroke(PopoverSurfaceMetrics.floatingPanelBorderColor(for: colorScheme), lineWidth: 1)
            )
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
        let names = calendars.map { Self.name(for: $0) }
        Button {
            showingSources.toggle()
        } label: {
            HStack(spacing: 4) {
                Text(title)
                Text(LF("%d calendars", calendars.count))
                    .foregroundStyle(Color.accentColor)
                Image(systemName: "chevron.down")
                    .imageScale(.small)
                Text(names.joined(separator: "、"))
                    .lineLimit(1)
                    .layoutPriority(-1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(.caption)
        .accessibilityValue(names.joined(separator: "、"))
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

private struct HeightReporter: View {
    let onChange: (CGFloat) -> Void

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear {
                    report(proxy.size.height)
                }
                .onChange(of: proxy.size.height) { _, newValue in
                    report(newValue)
                }
        }
        .allowsHitTesting(false)
    }

    private func report(_ height: CGFloat) {
        DispatchQueue.main.async {
            onChange(height)
        }
    }
}
