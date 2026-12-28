import Foundation

@MainActor
final class CalendarPopoverViewModel: ObservableObject {
    enum Page {
        case calendar
        case search
    }

    enum SelectionMode {
        case calendar
        case year
        case month
    }

    @Published var page: Page = .calendar
    // The calendar and the list have separate hosting controllers but share selection and updates.
    @Published private(set) var isReminderListPresented = false
    @Published var reminderListData: RemindersBoardData?
    @Published private(set) var displayedMonth: Date
    @Published private(set) var selectedDate: Date?
    @Published private(set) var selectedEventIdentifier: String?
    @Published private(set) var selectionMode: SelectionMode = .calendar
    @Published var lastClosedTime: Date?
    @Published var pendingCreation: CalendarItemCreationKind?
    @Published var isComposerPresented = false
    @Published var suspendedDraft: CalendarItemDraftKind?
    @Published var isConfirmingDraftReplacement = false
    @Published var pendingPomodoroScroll = false
    // Bumped by PopoverController on every show: popover reopen resets are
    // driven by this explicit presentation channel because the popover
    // reuses its content view controller, so SwiftUI onAppear is not a
    // reliable reopen signal on real hardware.
    @Published private(set) var popoverPresentationGeneration = 0
    private let autoResetInterval: TimeInterval
    private let now: () -> Date
    private let calendarProvider: () -> Calendar
    private var followsCurrentDaySelection = false

    init(
        displayedMonth: Date? = nil,
        autoResetInterval: TimeInterval = 30,
        now: @escaping () -> Date = Date.init,
        calendarProvider: @escaping () -> Calendar = { .autoupdatingCurrent }
    ) {
        self.now = now
        self.calendarProvider = calendarProvider
        self.displayedMonth = displayedMonth ?? now()
        self.autoResetInterval = autoResetInterval
    }

    var displayedYear: Int {
        calendarProvider().component(.year, from: displayedMonth)
    }

    var displayedMonthNumber: Int {
        calendarProvider().component(.month, from: displayedMonth)
    }

    var currentYear: Int {
        calendarProvider().component(.year, from: now())
    }

    var currentMonthNumber: Int {
        calendarProvider().component(.month, from: now())
    }

    func enterYearSelection() {
        selectionMode = .year
    }

    func enterMonthSelection() {
        selectionMode = .month
    }

    func dismissPicker() {
        selectionMode = .calendar
    }

    func selectYear(_ year: Int, calendar: Calendar) {
        let components = calendar.dateComponents([.month, .day], from: displayedMonth)
        var newComponents = DateComponents()
        newComponents.year = year
        newComponents.month = components.month ?? 1
        newComponents.day = 1
        displayedMonth = calendar.date(from: newComponents) ?? displayedMonth
        selectionMode = .month
    }

    func selectMonth(_ month: Int, calendar: Calendar) {
        let year = calendar.component(.year, from: displayedMonth)
        var newComponents = DateComponents()
        newComponents.year = year
        newComponents.month = month
        newComponents.day = 1
        displayedMonth = calendar.date(from: newComponents) ?? displayedMonth
        selectionMode = .calendar
    }

    func showMonth(containing date: Date, calendar: Calendar) {
        let components = calendar.dateComponents([.year, .month], from: date)
        displayedMonth = calendar.date(from: components) ?? displayedMonth
        selectionMode = .calendar
    }

    func selectDate(_ date: Date, followsCurrentDay: Bool = false) {
        selectedDate = date
        selectedEventIdentifier = nil
        followsCurrentDaySelection = followsCurrentDay
    }

    func selectCurrentDate() {
        selectDate(now(), followsCurrentDay: true)
    }

    func clearSelectedDate() {
        selectedDate = nil
        selectedEventIdentifier = nil
        followsCurrentDaySelection = false
    }

    func selectEvent(identifier: String) {
        selectedEventIdentifier = identifier
    }

    func toggleEventSelection(identifier: String) -> Bool {
        if selectedEventIdentifier == identifier {
            selectedEventIdentifier = nil
            return false
        }

        selectedEventIdentifier = identifier
        return true
    }

    func clearSelectedEvent() {
        guard selectedEventIdentifier != nil else { return }
        selectedEventIdentifier = nil
    }

    func showPreviousMonth(using calendar: Calendar) {
        displayedMonth = calendar.date(byAdding: .month, value: -1, to: displayedMonth) ?? displayedMonth
    }

    func showNextMonth(using calendar: Calendar) {
        displayedMonth = calendar.date(byAdding: .month, value: 1, to: displayedMonth) ?? displayedMonth
    }

    func resetToToday() {
        displayedMonth = now()
        selectionMode = .calendar
    }

    func presentReminderList() {
        guard !isReminderListPresented else { return }
        clearSelectedEvent()
        isReminderListPresented = true
    }

    func dismissReminderList() {
        guard isReminderListPresented else { return }
        isReminderListPresented = false
        reminderListData = nil
        clearSelectedEvent()
    }

    func markPopoverPresented() {
        page = .calendar
        popoverPresentationGeneration += 1
    }

    func revealPomodoro() {
        page = .calendar
        dismissPicker()
        pendingPomodoroScroll = true
    }

    func popoverDidClose() {
        dismissReminderList()
        pendingPomodoroScroll = false
        page = .calendar
        lastClosedTime = now()
    }

    func checkAndResetIfNeeded() {
        guard let closedTime = lastClosedTime else { return }
        let currentDate = now()
        let interval = currentDate.timeIntervalSince(closedTime)
        if interval > autoResetInterval {
            resetToToday()
            selectDate(currentDate, followsCurrentDay: true)
            lastClosedTime = nil
        }
    }

    func syncCurrentDaySelectionIfNeeded(calendar: Calendar) {
        let currentDate = now()

        guard let selectedDate else {
            showMonth(containing: currentDate, calendar: calendar)
            selectDate(currentDate, followsCurrentDay: true)
            return
        }

        guard followsCurrentDaySelection,
              !calendar.isDate(selectedDate, inSameDayAs: currentDate) else {
            return
        }

        showMonth(containing: currentDate, calendar: calendar)
        selectDate(currentDate, followsCurrentDay: true)
    }

    func changeTimeZone(from oldCalendar: Calendar, to calendar: Calendar) {
        if followsCurrentDaySelection || selectedDate == nil {
            let currentDate = now()
            showMonth(containing: currentDate, calendar: calendar)
            selectDate(currentDate, followsCurrentDay: true)
            return
        }

        let month = oldCalendar.dateComponents([.year, .month], from: displayedMonth)
        displayedMonth = calendar.date(from: month) ?? displayedMonth
        if let selectedDate {
            let day = oldCalendar.dateComponents([.year, .month, .day], from: selectedDate)
            self.selectedDate = calendar.date(from: day) ?? selectedDate
        }
    }

    func weekdaySymbols(using calendar: Calendar) -> [String] {
        let formatter = DateFormatter()
        formatter.locale = AppLocalization.locale
        let localized = LocaleFeatureAvailability.isChineseLocale
            ? formatter.veryShortStandaloneWeekdaySymbols
            : formatter.shortStandaloneWeekdaySymbols
        let symbols = localized ?? makeFallbackWeekdaySymbols()

        let firstWeekdayIndex = max(0, calendar.firstWeekday - 1)
        return Array(symbols[firstWeekdayIndex...] + symbols[..<firstWeekdayIndex])
    }

    private func makeFallbackWeekdaySymbols() -> [String] {
        let calendar = Calendar(identifier: .gregorian)
        let symbols = (1...7).map { weekday -> String in
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.locale = Locale(identifier: "en_US_POSIX")
            switch weekday {
            case 1: return "Sun"
            case 2: return "Mon"
            case 3: return "Tue"
            case 4: return "Wed"
            case 5: return "Thu"
            case 6: return "Fri"
            case 7: return "Sat"
            default: return ""
            }
        }
        return symbols
    }
}
