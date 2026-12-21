import Foundation

enum SmartEntryKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case event
    case reminder

    var id: String { rawValue }

    var title: String {
        switch self {
        case .event:
            return L("Event")
        case .reminder:
            return L("Reminder")
        }
    }

    var symbolName: String {
        switch self {
        case .event:
            return "calendar"
        case .reminder:
            return "checklist"
        }
    }
}

enum SmartEntryEditableField: String, Hashable, Sendable {
    case title
    case kind
    case date
    case time
    case duration
    case notes
    case source
}

enum SmartEntryHourChoice: Sendable {
    case first
    case second
}

struct SmartEntrySource: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let kind: SmartEntryKind
    let title: String
    let accountTitle: String

    var displayTitle: String {
        guard !accountTitle.isEmpty, accountTitle != title else { return title }
        return "\(title) · \(accountTitle)"
    }
}

enum SmartEntrySourceAccess: Equatable, Sendable {
    case ready
    case needsPermission
    case denied
    case noWritableSource
}

struct SmartEntrySourceCatalog: Equatable, Sendable {
    var eventSources: [SmartEntrySource]
    var reminderSources: [SmartEntrySource]
    var eventAccess: SmartEntrySourceAccess
    var reminderAccess: SmartEntrySourceAccess

    static let empty = SmartEntrySourceCatalog(
        eventSources: [],
        reminderSources: [],
        eventAccess: .needsPermission,
        reminderAccess: .needsPermission
    )

    func sources(for kind: SmartEntryKind) -> [SmartEntrySource] {
        switch kind {
        case .event:
            return eventSources
        case .reminder:
            return reminderSources
        }
    }

    func access(for kind: SmartEntryKind) -> SmartEntrySourceAccess {
        switch kind {
        case .event:
            return eventAccess
        case .reminder:
            return reminderAccess
        }
    }

    func source(withIdentifier identifier: String?) -> SmartEntrySource? {
        guard let identifier else { return nil }
        return (eventSources + reminderSources).first { $0.id == identifier }
    }

    func isWritableSource(_ source: SmartEntrySource?, for kind: SmartEntryKind) -> Bool {
        guard let source, source.kind == kind else { return false }
        return sources(for: kind).contains { $0.id == source.id }
    }
}

struct SmartEntryAmbiguousHour: Equatable, Sendable {
    let hour12: Int
    let minute: Int
    let durationMinutes: Int?

    var firstMinutes: Int? {
        guard (1...12).contains(hour12), (0...59).contains(minute) else { return nil }
        if hour12 == 12 {
            return minute
        }
        return (hour12 % 12) * 60 + minute
    }

    var secondMinutes: Int? {
        guard (1...12).contains(hour12), (0...59).contains(minute) else { return nil }
        if hour12 == 12 {
            return 12 * 60 + minute
        }
        return (hour12 + 12) * 60 + minute
    }

    func minutes(for choice: SmartEntryHourChoice) -> Int? {
        switch choice {
        case .first:
            return firstMinutes
        case .second:
            return secondMinutes
        }
    }
}

enum SmartEntryDSTChoice: String, Equatable, Sendable {
    case first
    case second
}

struct SmartEntryDraft: Identifiable, Equatable, Sendable {
    let id: UUID
    var sourceIndex: Int
    var kind: SmartEntryKind
    var title: String
    var notes: String
    var sourceExcerpt: String
    var originalZonedTime: String?
    var day: Date?
    var includesTime: Bool
    var startMinutes: Int?
    var durationMinutes: Int?
    var usesDefaultDuration: Bool
    var ambiguousHour: SmartEntryAmbiguousHour?
    var dstChoice: SmartEntryDSTChoice?
    var unresolvedMessageDate: Bool
    var requiresDateConfirmation: Bool
    var sourceIdentifier: String?
    var selected: Bool
    var protectedFields: Set<SmartEntryEditableField>

    init(
        id: UUID = UUID(),
        sourceIndex: Int,
        kind: SmartEntryKind,
        title: String,
        notes: String = "",
        sourceExcerpt: String = "",
        day: Date? = nil,
        includesTime: Bool = true,
        startMinutes: Int? = nil,
        durationMinutes: Int? = nil,
        usesDefaultDuration: Bool = false,
        ambiguousHour: SmartEntryAmbiguousHour? = nil,
        dstChoice: SmartEntryDSTChoice? = nil,
        unresolvedMessageDate: Bool = false,
        requiresDateConfirmation: Bool = false,
        sourceIdentifier: String? = nil,
        selected: Bool = true,
        protectedFields: Set<SmartEntryEditableField> = []
    ) {
        self.id = id
        self.sourceIndex = sourceIndex
        self.kind = kind
        self.title = title
        self.notes = notes
        self.sourceExcerpt = sourceExcerpt
        self.day = day
        self.includesTime = includesTime
        self.startMinutes = startMinutes
        self.durationMinutes = durationMinutes
        self.usesDefaultDuration = usesDefaultDuration
        self.ambiguousHour = ambiguousHour
        self.dstChoice = dstChoice
        self.unresolvedMessageDate = unresolvedMessageDate
        self.requiresDateConfirmation = requiresDateConfirmation
        self.sourceIdentifier = sourceIdentifier
        self.selected = selected
        self.protectedFields = protectedFields
    }

    mutating func markProtected(_ field: SmartEntryEditableField) {
        protectedFields.insert(field)
    }

    mutating func selectAmbiguousHour(_ choice: SmartEntryHourChoice) {
        guard let ambiguousHour, let minutes = ambiguousHour.minutes(for: choice) else { return }
        startMinutes = minutes
        self.ambiguousHour = nil
        includesTime = true
        dstChoice = nil
        if kind == .event {
            durationMinutes = Self.clampedDuration(ambiguousHour.durationMinutes ?? 60)
            usesDefaultDuration = ambiguousHour.durationMinutes == nil
        }
        markProtected(.time)
    }

    mutating func setStartMinutes(_ minutes: Int?, preserveDuration: Bool = true) {
        let previousDuration = durationMinutes
        startMinutes = minutes
        ambiguousHour = nil
        dstChoice = nil
        if kind == .event {
            if preserveDuration, let previousDuration {
                durationMinutes = previousDuration
            } else if minutes != nil, durationMinutes == nil {
                durationMinutes = 60
                usesDefaultDuration = true
            }
        }
        markProtected(.time)
    }

    mutating func setDurationMinutes(_ minutes: Int?) {
        durationMinutes = minutes.map(Self.clampedDuration)
        usesDefaultDuration = false
        markProtected(.duration)
    }

    mutating func setDay(_ day: Date?, calendar: Calendar) {
        self.day = day.map { calendar.startOfDay(for: $0) }
        unresolvedMessageDate = false
        requiresDateConfirmation = false
        dstChoice = nil
        markProtected(.date)
    }

    private static func clampedDuration(_ minutes: Int) -> Int {
        min(max(minutes, 1), 1440)
    }
}

enum SmartEntryValidationIssue: Equatable, Sendable {
    case missingTitle
    case missingMessageDate
    case missingDate
    case confirmDate
    case missingStartTime
    case ambiguousHour(SmartEntryAmbiguousHour)
    case ambiguousDaylightSaving(firstOffset: Int, secondOffset: Int)
    case invalidTime
    case invalidDuration
    case missingSource(SmartEntryKind)

}

struct SmartEntryResolvedItem: Equatable, Sendable {
    let draftID: UUID
    let kind: SmartEntryKind
    let title: String
    let notes: String?
    let calendarIdentifier: String
    let startDate: Date
    let endDate: Date?
    let includesTime: Bool
}

struct SmartEntryExistingItem: Equatable, Sendable {
    let id: String
    let kind: SmartEntryKind
    let title: String
    let calendarIdentifier: String
    let calendarTitle: String
    let startDate: Date
    let endDate: Date?
    let includesTime: Bool
}

enum SmartEntryConflictKind: Equatable, Sendable {
    case overlap
    case duplicate
}

struct SmartEntryConflict: Equatable, Sendable {
    let kind: SmartEntryConflictKind
    let existingTitle: String
    let existingCalendarTitle: String
    let existingStartDate: Date
    let existingEndDate: Date?
}

struct SmartEntryItemVersion: Equatable, Sendable {
    let created: Date?
    let modified: Date?
    let timeZone: String?
    let location: String?
    let url: URL?
    let hasAlarms: Bool
    let priority: Int?
}

struct SmartEntryCreatedRecord: Equatable, Identifiable, Sendable {
    let id: UUID
    let draftID: UUID
    let systemIdentifier: String
    let kind: SmartEntryKind
    let title: String
    let calendarIdentifier: String
    let startDate: Date
    let endDate: Date?
    let includesTime: Bool
    let notes: String?
    let version: SmartEntryItemVersion?

    init(
        id: UUID = UUID(),
        draftID: UUID,
        systemIdentifier: String,
        kind: SmartEntryKind,
        title: String,
        calendarIdentifier: String,
        startDate: Date,
        endDate: Date?,
        includesTime: Bool,
        notes: String?,
        version: SmartEntryItemVersion? = nil
    ) {
        self.id = id
        self.draftID = draftID
        self.systemIdentifier = systemIdentifier
        self.kind = kind
        self.title = title
        self.calendarIdentifier = calendarIdentifier
        self.startDate = startDate
        self.endDate = endDate
        self.includesTime = includesTime
        self.notes = notes
        self.version = version
    }
}

enum SmartEntryUndoOutcome: Equatable, Sendable {
    case removed
    case alreadyRemoved
    case modifiedExternally
}

struct SmartEntryExtraction: Codable, Equatable, Sendable {
    var messageDate: String?
    var items: [SmartEntryExtractedItem]
    var overflowCount: Int?

    init(
        messageDate: String? = nil,
        items: [SmartEntryExtractedItem] = [],
        overflowCount: Int? = nil
    ) {
        self.messageDate = messageDate
        self.items = items
        self.overflowCount = overflowCount
    }

    private enum CodingKeys: String, CodingKey {
        case messageDate
        case items
        case overflowCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        messageDate = try container.decodeIfPresent(String.self, forKey: .messageDate)
        items = try container.decode([SmartEntryExtractedItem].self, forKey: .items)
        overflowCount = try? container.decodeIfPresent(Int.self, forKey: .overflowCount)
    }
}

struct SmartEntryExtractedItem: Codable, Equatable, Sendable {
    var kind: String?
    var title: String
    var date: String?
    var dateText: String?
    var startTime: String?
    var endTime: String?
    var timeText: String?
    var durationMinutes: Int?
    var includesTime: Bool?
    var ambiguousHour12: Int?
    var notes: String?
    var sourceText: String?
    var cancelled: Bool?

    init(
        kind: String? = nil,
        title: String,
        date: String? = nil,
        dateText: String? = nil,
        startTime: String? = nil,
        endTime: String? = nil,
        timeText: String? = nil,
        durationMinutes: Int? = nil,
        includesTime: Bool? = nil,
        ambiguousHour12: Int? = nil,
        notes: String? = nil,
        sourceText: String? = nil,
        cancelled: Bool? = nil
    ) {
        self.kind = kind
        self.title = title
        self.date = date
        self.dateText = dateText
        self.startTime = startTime
        self.endTime = endTime
        self.timeText = timeText
        self.durationMinutes = durationMinutes
        self.includesTime = includesTime
        self.ambiguousHour12 = ambiguousHour12
        self.notes = notes
        self.sourceText = sourceText
        self.cancelled = cancelled
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case title
        case date
        case dateText
        case startTime
        case endTime
        case timeText
        case durationMinutes
        case includesTime
        case ambiguousHour12
        case notes
        case sourceText
        case cancelled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decodeIfPresent(String.self, forKey: .kind)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        date = try container.decodeIfPresent(String.self, forKey: .date)
        dateText = try container.decodeIfPresent(String.self, forKey: .dateText)
        startTime = try container.decodeIfPresent(String.self, forKey: .startTime)
        endTime = try container.decodeIfPresent(String.self, forKey: .endTime)
        timeText = try container.decodeIfPresent(String.self, forKey: .timeText)
        durationMinutes = Self.decodeFlexibleInt(from: container, forKey: .durationMinutes)
        includesTime = Self.decodeFlexibleBool(from: container, forKey: .includesTime)
        ambiguousHour12 = Self.decodeFlexibleInt(from: container, forKey: .ambiguousHour12)
        notes = try container.decodeIfPresent(String.self, forKey: .notes)
        sourceText = try container.decodeIfPresent(String.self, forKey: .sourceText)
        cancelled = Self.decodeFlexibleBool(from: container, forKey: .cancelled)
    }

    private static func decodeFlexibleInt(
        from container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) -> Int? {
        if let value = try? container.decodeIfPresent(Int.self, forKey: key) { return value }
        if let value = try? container.decodeIfPresent(Double.self, forKey: key), value.isFinite {
            return Int(exactly: value)
        }
        if let value = try? container.decodeIfPresent(String.self, forKey: key) {
            return Int(value.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private static func decodeFlexibleBool(
        from container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) -> Bool? {
        if let value = try? container.decodeIfPresent(Bool.self, forKey: key) { return value }
        if let value = try? container.decodeIfPresent(Int.self, forKey: key) { return value != 0 }
        if let value = try? container.decodeIfPresent(String.self, forKey: key) {
            switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "yes", "1": return true
            case "false", "no", "0": return false
            default: return nil
            }
        }
        return nil
    }
}

enum SmartEntryInputOrigin: Equatable, Sendable {
    case typedText
    case screenshot
}

struct SmartEntryAnalysisContext: Equatable, Sendable {
    let now: Date
    let selectedDate: Date
    let timeZoneIdentifier: String
    let origin: SmartEntryInputOrigin
    let messageDate: Date?

    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZoneIdentifier) ?? .autoupdatingCurrent
        return calendar
    }
}

struct SmartEntryBuildContext {
    let now: Date
    let selectedDate: Date
    let calendar: Calendar
    let origin: SmartEntryInputOrigin
    let userProvidedMessageDate: Date?
    let sourceText: String
    let catalog: SmartEntrySourceCatalog
}

struct SmartEntryBuildResult: Equatable, Sendable {
    var drafts: [SmartEntryDraft]
    var overflowCount: Int
    var messageDate: Date?
}

struct SmartEntryRevisionPatch: Equatable, Sendable {
    var day: Date?
    var startMinutes: Int?
    var durationMinutes: Int?
    var title: String?
    var kind: SmartEntryKind?
    var notes: String?
}

enum SmartEntryRevisionOutcome: Equatable, Sendable {
    case patch(targetID: UUID, patch: SmartEntryRevisionPatch)
    case needsTarget([UUID])
    case needsHourChoice(targetID: UUID, ambiguousHour: SmartEntryAmbiguousHour)
    case unsupported
    case unchanged
}

struct SmartEntryRevisionRecord: Equatable, Sendable {
    let targetID: UUID
    let before: SmartEntryDraft
    let after: SmartEntryDraft
    let summary: String
}

enum SmartEntryImageError: LocalizedError, Equatable {
    case tooLarge
    case unsupportedFormat
    case dimensionsTooLarge
    case noTextRecognized

    var errorDescription: String? {
        switch self {
        case .tooLarge:
            return L("The screenshot is too large. Choose an image smaller than 12 MB.")
        case .unsupportedFormat:
            return L("This image format is not supported. Paste or choose a PNG, JPEG, or TIFF screenshot.")
        case .dimensionsTooLarge:
            return L("The screenshot dimensions are too large to process safely.")
        case .noTextRecognized:
            return L("No readable text was found in the screenshot. You can add or edit the text manually.")
        }
    }
}

enum SmartEntryAIError: LocalizedError, Equatable {
    case inputTooLong
    case notConfigured(String)
    case invalidEndpoint
    case apiKeyForDifferentService
    case endpointOrModelRejected
    case missingAPIKey
    case authenticationFailed
    case rateLimited
    case serviceUnavailable(Int)
    case timedOut
    case networkFailure
    case invalidResponse
    case emptyResponse
    case onDeviceUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .inputTooLong:
            return L("This text is too long. Split it and process it in smaller parts.")
        case let .notConfigured(message):
            return message
        case .invalidEndpoint:
            return L("Enter a valid AI service address in Settings.")
        case .apiKeyForDifferentService:
            return L("Confirm the API key for this service before loading models or testing.")
        case .endpointOrModelRejected:
            return L("The AI service did not accept the endpoint or model name. Check both in Settings.")
        case .missingAPIKey:
            return L("Enter an API key for this service in Settings.")
        case .authenticationFailed:
            return L("The AI service rejected the API key. Check the configuration in Settings.")
        case .rateLimited:
            return L("The AI service is rate limiting requests. Try again later or fill in the draft manually.")
        case let .serviceUnavailable(statusCode):
            return LF("The AI service returned an error (HTTP %d). Try again or fill in the draft manually.", statusCode)
        case .timedOut:
            return L("The AI service did not respond in time. Your input is still here; try again or fill in the draft manually.")
        case .networkFailure:
            return L("Could not reach the AI service. Check your connection and try again.")
        case .invalidResponse:
            return L("The AI response was not a valid draft. Try again or fill in the draft manually.")
        case .emptyResponse:
            return L("The AI service returned an empty response. Try again or fill in the draft manually.")
        case let .onDeviceUnavailable(reason):
            return reason
        }
    }
}

enum SmartEntryOnDeviceAvailability: Equatable, Sendable {
    case available
    case requiresNewerSystem
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
    case languageUnsupported
    case frameworkUnavailable

    var isAvailable: Bool {
        self == .available
    }

    var explanation: String {
        switch self {
        case .available:
            return L("Apple Intelligence is ready on this Mac.")
        case .requiresNewerSystem:
            return L("On-device AI requires macOS 26 or later.")
        case .deviceNotEligible:
            return L("This Mac does not support Apple Intelligence. Use Basic or your own AI service.")
        case .appleIntelligenceNotEnabled:
            return L("Turn on Apple Intelligence in System Settings to use on-device AI.")
        case .modelNotReady:
            return L("The on-device model is not ready yet. Try again later or use Basic.")
        case .languageUnsupported:
            return L("The on-device model does not support the current language. Use Basic or your own AI service.")
        case .frameworkUnavailable:
            return L("On-device AI is unavailable in this build. Use Basic or your own AI service.")
        }
    }
}
