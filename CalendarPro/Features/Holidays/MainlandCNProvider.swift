import Foundation

struct MainlandCNProvider: HolidayProvider {
    static let statutoryHolidaySetID = "statutory-holidays"
    static let adjustmentWorkdaySetID = "adjustment-workdays"
    static let commemorativeFestivalSetID = "commemorative-festivals"

    private let loader: BundledHolidayDataLoader

    init(bundle: Bundle = .main, cacheStore: HolidayCacheStore? = nil) {
        loader = BundledHolidayDataLoader(bundle: bundle, cacheStore: cacheStore)
    }

    var descriptor: HolidayProviderDescriptor {
        HolidayProviderDescriptor(
            id: "mainland-cn",
            displayName: L("Mainland China"),
            supportsOfflineData: true,
            supportsRemoteRefresh: true,
            availableHolidaySets: [
                HolidaySet(
                    id: Self.statutoryHolidaySetID,
                    displayName: L("Statutory Holidays"),
                    supportedKinds: [.statutoryHoliday]
                ),
                HolidaySet(
                    id: Self.adjustmentWorkdaySetID,
                    displayName: L("Adjustment Workdays"),
                    supportedKinds: [.workingAdjustmentDay]
                ),
                HolidaySet(
                    id: Self.commemorativeFestivalSetID,
                    displayName: L("Commemorative Festivals"),
                    supportedKinds: [.festival]
                )
            ]
        )
    }

    func holidays(forYear year: Int) throws -> [HolidayOccurrence] {
        let loaded = try loader.load(
            regionID: descriptor.id,
            year: year,
            validate: Self.isValidHolidaySetMapping
        )
        let generated = Self.gregorianFestivalRules.compactMap {
            $0.makeOccurrence(year: year, regionID: descriptor.id)
        }

        let loadedFestivals = Dictionary(grouping: loaded.filter { $0.kind == .festival }, by: \.date)
        return loaded + generated.filter { festival in
            loadedFestivals[festival.date]?.contains { $0.name == festival.name } != true
        }
    }

    func datasetAvailability(forYear year: Int) -> HolidayDatasetAvailability {
        loader.datasetAvailability(
            regionID: descriptor.id,
            year: year,
            validate: Self.isValidHolidaySetMapping
        )
    }

    private static func isValidHolidaySetMapping(_ occurrence: HolidayOccurrence) -> Bool {
        switch occurrence.kind {
        case .statutoryHoliday:
            return occurrence.holidaySetID == statutoryHolidaySetID
        case .workingAdjustmentDay:
            return occurrence.holidaySetID == adjustmentWorkdaySetID
        case .festival:
            return occurrence.holidaySetID == commemorativeFestivalSetID
        case .publicHoliday:
            return false
        }
    }

    private static let gregorianFestivalRules: [GregorianFestivalRule] = [
        .init(id: "valentines-day", name: "情人节", dateRule: .fixed(month: 2, day: 14)),
        .init(id: "womens-day", name: "妇女节", dateRule: .fixed(month: 3, day: 8)),
        .init(id: "arbor-day", name: "植树节", dateRule: .fixed(month: 3, day: 12)),
        .init(id: "april-fools-day", name: "愚人节", dateRule: .fixed(month: 4, day: 1)),
        .init(id: "youth-day", name: "青年节", dateRule: .fixed(month: 5, day: 4)),
        .init(id: "mothers-day", name: "母亲节", dateRule: .nthWeekday(month: 5, weekday: 1, ordinal: 2)),
        .init(id: "childrens-day", name: "儿童节", dateRule: .fixed(month: 6, day: 1)),
        .init(id: "fathers-day", name: "父亲节", dateRule: .nthWeekday(month: 6, weekday: 1, ordinal: 3)),
        .init(id: "teachers-day", name: "教师节", dateRule: .fixed(month: 9, day: 10)),
        .init(id: "halloween", name: "万圣夜", dateRule: .fixed(month: 10, day: 31)),
        .init(id: "thanksgiving-us", name: "感恩节", dateRule: .nthWeekday(month: 11, weekday: 5, ordinal: 4)),
        .init(id: "christmas-eve", name: "平安夜", dateRule: .fixed(month: 12, day: 24)),
        .init(id: "christmas-day", name: "圣诞节", dateRule: .fixed(month: 12, day: 25))
    ]
}

private struct GregorianFestivalRule {
    enum DateRule {
        case fixed(month: Int, day: Int)
        case nthWeekday(month: Int, weekday: Int, ordinal: Int)
    }

    let id: String
    let name: String
    let dateRule: DateRule

    func makeOccurrence(year: Int, regionID: String) -> HolidayOccurrence? {
        let calendar = Self.calendar
        let components: DateComponents
        switch dateRule {
        case let .fixed(month, day):
            components = DateComponents(year: year, month: month, day: day)
        case let .nthWeekday(month, weekday, ordinal):
            components = DateComponents(year: year, month: month, weekday: weekday, weekdayOrdinal: ordinal)
        }

        guard let date = calendar.date(from: components) else { return nil }
        let dayComponents = calendar.dateComponents([.year, .month, .day], from: date)
        guard
            dayComponents.year == year,
            let month = dayComponents.month, month == components.month,
            let day = dayComponents.day,
            components.day.map({ $0 == day }) ?? true
        else {
            return nil
        }

        let dateID = String(format: "%04d-%02d-%02d", year, month, day)
        return HolidayOccurrence(
            id: "\(regionID)-\(dateID)-\(MainlandCNProvider.commemorativeFestivalSetID)-\(id)",
            regionID: regionID,
            date: date,
            scheduleYear: year,
            name: name,
            kind: .festival,
            holidaySetID: MainlandCNProvider.commemorativeFestivalSetID,
            isObserved: false,
            isAdjustmentWorkday: false,
            source: .calculatedGregorian
        )
    }

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
}
