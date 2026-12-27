import Combine
import Foundation

struct PomodoroDailyStats: Codable, Equatable, Identifiable {
    var dayKey: String
    var focusStartedCount: Int
    var focusCompletedCount: Int
    var focusSkippedCount: Int
    var focusInterruptedCount: Int
    private(set) var completedFocusMinutes: Int
    // Preserve the existing minute field and carry partial minutes across sessions.
    private(set) var leftoverSeconds: Int?

    var completedFocusSeconds: Int {
        get { completedFocusMinutes * 60 + (leftoverSeconds ?? 0) }
        set {
            completedFocusMinutes = newValue / 60
            leftoverSeconds = newValue % 60
        }
    }

    var id: String { dayKey }

    static func empty(dayKey: String) -> PomodoroDailyStats {
        PomodoroDailyStats(
            dayKey: dayKey,
            focusStartedCount: 0,
            focusCompletedCount: 0,
            focusSkippedCount: 0,
            focusInterruptedCount: 0,
            completedFocusMinutes: 0
        )
    }
}

struct PomodoroStatsSummary: Equatable {
    let days: [PomodoroDailyStats]

    var completedFocusCount: Int { days.reduce(0) { $0 + $1.focusCompletedCount } }
    var completedFocusSeconds: Int { days.reduce(0) { $0 + $1.completedFocusSeconds } }
    var completedFocusMinutes: Int { completedFocusSeconds / 60 }
    var focusStartedCount: Int { days.reduce(0) { $0 + $1.focusStartedCount } }
    var focusSkippedCount: Int { days.reduce(0) { $0 + $1.focusSkippedCount } }
    var focusInterruptedCount: Int { days.reduce(0) { $0 + $1.focusInterruptedCount } }

    var averageFocusMinutesPerDay: Double {
        guard !days.isEmpty else { return 0 }
        return Double(completedFocusSeconds) / 60 / Double(days.count)
    }

    // A start can precede the selected period, or still be running.
    private var settledCount: Int {
        completedFocusCount + focusSkippedCount + focusInterruptedCount
    }

    var completionRate: Double? {
        let settled = settledCount
        return settled > 0 ? Double(completedFocusCount) / Double(settled) : nil
    }

    var incompleteRate: Double? {
        let settled = settledCount
        return settled > 0 ? Double(focusSkippedCount + focusInterruptedCount) / Double(settled) : nil
    }

    var bestDay: PomodoroDailyStats? {
        days.max { $0.completedFocusSeconds < $1.completedFocusSeconds }
    }
}

@MainActor
final class PomodoroStatsStore: ObservableObject {
    @Published private(set) var dailyStats: [PomodoroDailyStats]

    private let userDefaults: UserDefaults
    private let key: String
    private let calendarProvider: () -> Calendar
    private var calendar: Calendar { calendarProvider() }
    private let now: () -> Date
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    nonisolated static let defaultKey = "pomodoroDailyStats"
    nonisolated static let retentionDays = 180

    init(
        userDefaults: UserDefaults = .standard,
        key: String = PomodoroStatsStore.defaultKey,
        calendar: Calendar = .autoupdatingCurrent,
        now: @escaping () -> Date = Date.init,
        calendarProvider: (() -> Calendar)? = nil
    ) {
        self.userDefaults = userDefaults
        self.key = key
        self.calendarProvider = calendarProvider ?? { calendar }
        self.now = now

        if let data = userDefaults.data(forKey: key),
           let decoded = try? decoder.decode([PomodoroDailyStats].self, from: data) {
            dailyStats = decoded.sorted { $0.dayKey < $1.dayKey }
        } else {
            dailyStats = []
        }

        pruneAndPersistIfNeeded()
    }

    func recordFocusStarted() {
        updateToday { $0.focusStartedCount += 1 }
    }

    func recordFocusCompleted(minutes: Int = PomodoroTimerController.focusDuration / 60) {
        recordFocusCompleted(seconds: minutes * 60)
    }

    func recordFocusCompleted(seconds: Int) {
        guard seconds > 0 else { return }
        updateToday {
            $0.focusCompletedCount += 1
            $0.completedFocusSeconds += seconds
        }
    }

    func recordFocusSkipped() {
        updateToday { $0.focusSkippedCount += 1 }
    }

    func recordFocusInterrupted() {
        updateToday { $0.focusInterruptedCount += 1 }
    }

    func stats(forRecentDays dayCount: Int) -> [PomodoroDailyStats] {
        guard dayCount > 0 else { return [] }
        let start = calendar.startOfDay(for: now())
        return stride(from: dayCount - 1, through: 0, by: -1).map { offset in
            let date = calendar.date(byAdding: .day, value: -offset, to: start) ?? start
            let key = dayKey(for: date)
            return dailyStats.first { $0.dayKey == key } ?? .empty(dayKey: key)
        }
    }

    func summary(forRecentDays dayCount: Int) -> PomodoroStatsSummary {
        PomodoroStatsSummary(days: stats(forRecentDays: dayCount))
    }

    func refreshTimeContext() {
        objectWillChange.send()
    }

    private func updateToday(_ mutate: (inout PomodoroDailyStats) -> Void) {
        let key = dayKey(for: now())
        var stats = dailyStats
        let index = stats.firstIndex { $0.dayKey == key }

        if let index {
            mutate(&stats[index])
        } else {
            var newStats = PomodoroDailyStats.empty(dayKey: key)
            mutate(&newStats)
            stats.append(newStats)
        }

        dailyStats = stats.sorted { $0.dayKey < $1.dayKey }
        pruneAndPersistIfNeeded()
    }

    private func pruneAndPersistIfNeeded() {
        let cutoffDate = calendar.date(
            byAdding: .day,
            value: -(Self.retentionDays - 1),
            to: calendar.startOfDay(for: now())
        ) ?? now()
        let cutoffKey = dayKey(for: cutoffDate)
        let pruned = dailyStats.filter { $0.dayKey >= cutoffKey }

        if pruned != dailyStats {
            dailyStats = pruned
        }

        persist()
    }

    private func persist() {
        guard let data = try? encoder.encode(dailyStats) else { return }
        userDefaults.set(data, forKey: key)
    }

    private func dayKey(for date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }
}
