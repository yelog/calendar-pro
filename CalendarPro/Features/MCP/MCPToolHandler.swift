import Foundation

@MainActor
final class MCPToolHandler {
    private let store: MCPScheduleStore
    private let policy: MCPAccessPolicy
    private let writeGuard: MCPWriteGuard
    private let idempotencyStore: MCPIdempotencyStore
    private let confirmationStore: MCPConfirmationStore
    private let auditLogger: MCPAuditLogger
    private let calendarProvider: () -> Calendar
    private let nowProvider: () -> Date

    init(
        store: MCPScheduleStore,
        policy: MCPAccessPolicy,
        calendarProvider: @escaping () -> Calendar,
        nowProvider: @escaping () -> Date = Date.init,
        idempotencyStore: MCPIdempotencyStore? = nil,
        confirmationStore: MCPConfirmationStore? = nil,
        auditLogger: MCPAuditLogger? = nil
    ) {
        self.store = store
        self.policy = policy
        self.writeGuard = MCPWriteGuard(policy: policy)
        self.idempotencyStore = idempotencyStore ?? MCPIdempotencyStore(nowProvider: nowProvider)
        self.confirmationStore = confirmationStore ?? MCPConfirmationStore(nowProvider: nowProvider)
        self.auditLogger = auditLogger ?? MCPAuditLogger(nowProvider: nowProvider)
        self.calendarProvider = calendarProvider
        self.nowProvider = nowProvider
    }

    func handle(
        toolName: String,
        arguments: [String: MCPJSONValue]?
    ) async -> MCPToolOutput {
        let output = await handleInner(toolName: toolName, arguments: arguments)
        if policy.preferences.auditLoggingEnabled {
            auditLogger.record(
                operation: toolName,
                outcome: auditOutcome(toolName: toolName, arguments: arguments, output: output),
                kind: auditKind(for: toolName),
                itemID: auditItemID(toolName: toolName, arguments: arguments),
                sourceID: auditSourceID(toolName: toolName, arguments: arguments)
            )
        }
        return output
    }

    private func handleInner(
        toolName: String,
        arguments: [String: MCPJSONValue]?
    ) async -> MCPToolOutput {
        guard MCPToolCatalog.definition(named: toolName) != nil else {
            return .failure(code: .invalidArguments, message: "Unknown MCP tool \(toolName).")
        }

        do {
            try policy.ensureEnabled()
            switch toolName {
            case "list_schedule_sources":
                let result = try await store.listSources()
                return try .success(text: sourceSummary(result), value: result)
            case "get_today_schedule":
                let values = try Arguments(arguments)
                let result = try await store.today(
                    now: nowProvider(),
                    includeEvents: values.bool("includeEvents", default: true),
                    includeReminders: values.bool("includeReminders", default: true),
                    includeCompletedReminders: values.bool("includeCompletedReminders", default: false),
                    sourceIDs: try values.stringArray("sourceIds"),
                    limit: values.limit()
                )
                return try .success(text: resultSummary(result), value: result)
            case "search_schedule":
                let values = try Arguments(arguments)
                let calendar = CalendarItemDateResolver.snapshot(calendarProvider())
                let defaults = CalendarSearchDefaults.around(nowProvider(), calendar: calendar)
                let from = try values.date("from", default: defaults.from, calendar: calendar, endOfDay: false)
                let to = try values.date("to", default: defaults.to, calendar: calendar, endOfDay: true)
                let kinds = try values.kinds("kinds")
                let result = try await store.search(
                    query: values.string("query"),
                    from: from,
                    to: to,
                    kinds: kinds,
                    includeCompletedReminders: values.bool("includeCompletedReminders", default: false),
                    sourceIDs: try values.stringArray("sourceIds"),
                    limit: values.limit()
                )
                return try .success(text: resultSummary(result), value: result)
            case "get_schedule_item":
                let values = try Arguments(arguments)
                let kind = try values.kind("kind")
                let id = try values.requiredString("id")
                let item = try await store.item(kind: kind, id: id)
                return try .success(text: itemSummary(item), value: item)
            case "create_event":
                return try await createEvent(arguments)
            case "update_event":
                return try await updateEvent(arguments)
            case "create_reminder":
                return try await createReminder(arguments)
            case "update_reminder":
                return try await updateReminder(arguments)
            case "set_reminder_completed":
                return try await setReminderCompleted(arguments)
            case "delete_event":
                return try await delete(kind: .event, arguments: arguments)
            case "delete_reminder":
                return try await delete(kind: .reminder, arguments: arguments)
            default:
                return .failure(code: .invalidArguments, message: "Tool \(toolName) is not available.")
            }
        } catch let error as MCPPolicyError {
            return .failure(code: error.code, message: error.message)
        } catch let error as MCPStoreError {
            return .failure(code: error.code, message: error.message)
        } catch let error as ArgumentsError {
            return .failure(code: .invalidArguments, message: error.message)
        } catch let error as CalendarEventScheduleError {
            return .failure(code: .invalidSchedule, message: error.errorDescription ?? "Invalid event schedule.")
        } catch {
            return .failure(code: .internalError, message: error.localizedDescription)
        }
    }

    private func createEvent(_ rawArguments: [String: MCPJSONValue]?) async throws -> MCPToolOutput {
        try writeGuard.ensureWriteEnabled()
        let writableStore = try writableStore()
        let values = try Arguments(rawArguments)
        let calendar = CalendarItemDateResolver.snapshot(calendarProvider())
        let allDay = try values.strictBool("allDay", default: false)
        let input = MCPCreateEventInput(
            title: try values.requiredString("title"),
            calendarID: try values.requiredString("calendarId"),
            startAt: try values.requiredDate("startAt", calendar: calendar),
            endAt: try values.requiredDate("endAt", calendar: calendar),
            allDay: allDay,
            timeZoneIdentifier: try values.timeZoneIdentifier("timeZone"),
            notes: try values.optionalString("notes"),
            location: try values.optionalString("location"),
            url: try values.optionalURL("url"),
            clientRequestID: try values.clientRequestID()
        )
        guard input.endAt > input.startAt else {
            throw MCPStoreError(code: .invalidSchedule, message: "The event end must be after its start.")
        }
        return try await withIdempotency(
            operation: "create_event",
            clientRequestID: input.clientRequestID,
            arguments: rawArguments
        ) {
            let item = try await writableStore.createEvent(input)
            return try .success(text: "Created event \(item.title).", value: item)
        }
    }

    private func updateEvent(_ rawArguments: [String: MCPJSONValue]?) async throws -> MCPToolOutput {
        try writeGuard.ensureWriteEnabled()
        let writableStore = try writableStore()
        let values = try Arguments(rawArguments)
        let calendar = CalendarItemDateResolver.snapshot(calendarProvider())
        let patch = try values.eventPatch(calendar: calendar)
        let input = MCPUpdateEventInput(
            id: try values.requiredString("id"),
            expectedVersion: try values.requiredString("expectedVersion"),
            patch: patch
        )
        return try await withIdempotency(
            operation: "update_event",
            clientRequestID: try values.clientRequestID(),
            arguments: rawArguments
        ) {
            let item = try await writableStore.updateEvent(input)
            return try .success(text: "Updated event \(item.title).", value: item)
        }
    }

    private func createReminder(_ rawArguments: [String: MCPJSONValue]?) async throws -> MCPToolOutput {
        try writeGuard.ensureWriteEnabled()
        let writableStore = try writableStore()
        let values = try Arguments(rawArguments)
        let calendar = CalendarItemDateResolver.snapshot(calendarProvider())
        let dueAt = try values.optionalDate("dueAt", calendar: calendar)
        let input = MCPCreateReminderInput(
            title: try values.requiredString("title"),
            reminderListID: try values.requiredString("reminderListId"),
            dueAt: dueAt,
            includesTime: try values.strictBool("includesTime", default: false),
            notes: try values.optionalString("notes"),
            clientRequestID: try values.clientRequestID()
        )
        return try await withIdempotency(
            operation: "create_reminder",
            clientRequestID: input.clientRequestID,
            arguments: rawArguments
        ) {
            let item = try await writableStore.createReminder(input)
            return try .success(text: "Created reminder \(item.title).", value: item)
        }
    }

    private func updateReminder(_ rawArguments: [String: MCPJSONValue]?) async throws -> MCPToolOutput {
        try writeGuard.ensureWriteEnabled()
        let writableStore = try writableStore()
        let values = try Arguments(rawArguments)
        let calendar = CalendarItemDateResolver.snapshot(calendarProvider())
        let input = MCPUpdateReminderInput(
            id: try values.requiredString("id"),
            expectedVersion: try values.requiredString("expectedVersion"),
            patch: try values.reminderPatch(calendar: calendar)
        )
        return try await withIdempotency(
            operation: "update_reminder",
            clientRequestID: try values.clientRequestID(),
            arguments: rawArguments
        ) {
            let item = try await writableStore.updateReminder(input)
            return try .success(text: "Updated reminder \(item.title).", value: item)
        }
    }

    private func setReminderCompleted(_ rawArguments: [String: MCPJSONValue]?) async throws -> MCPToolOutput {
        try writeGuard.ensureWriteEnabled()
        let writableStore = try writableStore()
        let values = try Arguments(rawArguments)
        let id = try values.requiredString("id")
        let completed = try values.requiredBool("completed")
        let expectedVersion = try values.requiredString("expectedVersion")
        return try await withIdempotency(
            operation: "set_reminder_completed",
            clientRequestID: try values.clientRequestID(),
            arguments: rawArguments
        ) {
            let item = try await writableStore.setReminderCompleted(
                id: id,
                completed: completed,
                expectedVersion: expectedVersion
            )
            return try .success(text: "Updated reminder completion for \(item.title).", value: item)
        }
    }

    private func delete(
        kind: MCPScheduleKind,
        arguments rawArguments: [String: MCPJSONValue]?
    ) async throws -> MCPToolOutput {
        try writeGuard.ensureWriteEnabled()
        try policy.ensureDeleteEnabled()
        let writableStore = try writableStore()
        let values = try Arguments(rawArguments)
        let id = try values.requiredString("id")
        let expectedVersion = try values.requiredString("expectedVersion")
        let operation = kind == .event ? "delete_event" : "delete_reminder"
        let token = try values.optionalString("confirmationToken")?.trimmingCharacters(in: .whitespacesAndNewlines)

        if let token, !token.isEmpty {
            try confirmationStore.consume(
                token: token,
                operation: operation,
                kind: kind,
                id: id,
                expectedVersion: expectedVersion
            )
            let result = try await writableStore.delete(
                kind: kind,
                id: id,
                expectedVersion: expectedVersion
            )
            return try .success(text: "Deleted \(result.title).", value: result)
        }

        let item = try await writableStore.deletePreview(
            kind: kind,
            id: id,
            expectedVersion: expectedVersion
        )
        let challenge = confirmationStore.issue(
            operation: operation,
            kind: kind,
            id: id,
            expectedVersion: expectedVersion
        )
        let preview = MCPDeletePreviewDTO(
            operation: operation,
            reference: item.reference,
            title: item.title,
            source: item.source,
            expectedVersion: expectedVersion,
            expiresAt: challenge.expiresAt,
            confirmationToken: challenge.token,
            recurrenceScope: recurrenceScope(for: item)
        )
        return try .success(
            text: "Confirmation required to delete \(item.title).",
            value: preview
        )
    }

    private func writableStore() throws -> MCPWritableScheduleStore {
        guard let writableStore = store as? MCPWritableScheduleStore else {
            throw MCPStoreError(code: .internalError, message: "Controlled write support is unavailable.")
        }
        return writableStore
    }

    private func withIdempotency(
        operation: String,
        clientRequestID: String?,
        arguments: [String: MCPJSONValue]?,
        operationBody: () async throws -> MCPToolOutput
    ) async throws -> MCPToolOutput {
        guard let clientRequestID, !clientRequestID.isEmpty else {
            return try await operationBody()
        }
        let fingerprint = canonical(arguments ?? [:])
        switch idempotencyStore.lookup(
            operation: operation,
            clientRequestID: clientRequestID,
            fingerprint: fingerprint
        ) {
        case .missing:
            let output = try await operationBody()
            if !output.isError {
                idempotencyStore.remember(
                    operation: operation,
                    clientRequestID: clientRequestID,
                    fingerprint: fingerprint,
                    output: output
                )
            }
            return output
        case let .replay(output):
            return output
        case .conflict:
            return .failure(
                code: .idempotencyConflict,
                message: "The clientRequestId was already used with different arguments."
            )
        }
    }

    private func canonical(_ values: [String: MCPJSONValue]) -> String {
        func encode(_ value: MCPJSONValue) -> String {
            switch value {
            case .null: return "null"
            case let .bool(value): return value ? "true" : "false"
            case let .int(value): return String(value)
            case let .double(value): return String(value)
            case let .string(value):
                return "\"\(value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\""
            case let .array(values):
                return "[\(values.map(encode).joined(separator: ","))]"
            case let .object(values):
                let pairs = values.keys.sorted().map { key in
                    "\"\(key)\":\(encode(values[key]!))"
                }.joined(separator: ",")
                return "{\(pairs)}"
            }
        }
        return encode(.object(values))
    }

    private func sourceSummary(_ result: MCPListSourcesResultDTO) -> String {
        "Found \(result.eventCalendars.count) calendars and \(result.reminderLists.count) reminder lists."
    }

    private func resultSummary(_ result: MCPQueryResultDTO) -> String {
        let suffix = result.truncated ? " More results are available." : ""
        return "Found \(result.items.count) schedule items between \(result.searchedFrom) and \(result.searchedTo).\(suffix)"
    }

    private func itemSummary(_ item: MCPScheduleItemDTO) -> String {
        let date = item.startAt ?? item.dueAt
        if let date {
            return "\(item.title) at \(date) in \(item.source.title)."
        }
        return "\(item.title) in \(item.source.title)."
    }

    private func auditKind(for toolName: String) -> MCPScheduleKind? {
        if toolName.contains("event") { return .event }
        if toolName.contains("reminder") { return .reminder }
        return nil
    }

    private func auditItemID(toolName: String, arguments: [String: MCPJSONValue]?) -> String? {
        guard let arguments else { return nil }
        switch toolName {
        case "get_schedule_item", "update_event", "update_reminder", "set_reminder_completed", "delete_event", "delete_reminder":
            return arguments["id"]?.stringValue
        default:
            return nil
        }
    }

    private func auditSourceID(toolName: String, arguments: [String: MCPJSONValue]?) -> String? {
        guard let arguments else { return nil }
        switch toolName {
        case "create_event":
            return arguments["calendarId"]?.stringValue
        case "create_reminder":
            return arguments["reminderListId"]?.stringValue
        default:
            return nil
        }
    }

    private func auditOutcome(
        toolName: String,
        arguments: [String: MCPJSONValue]?,
        output: MCPToolOutput
    ) -> String {
        if output.isError { return "error" }
        if toolName == "delete_event" || toolName == "delete_reminder",
           arguments?["confirmationToken"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
            return "preview"
        }
        return "success"
    }

    private func recurrenceScope(for item: MCPScheduleItemDTO) -> String? {
        item.reference.kind == .event && item.recurrence != nil ? "this_event" : nil
    }
}

private struct CalendarSearchDefaults {
    let from: Date
    let to: Date

    static func around(_ date: Date, calendar: Calendar) -> CalendarSearchDefaults {
        let day = calendar.startOfDay(for: date)
        return CalendarSearchDefaults(
            from: calendar.date(byAdding: .day, value: -30, to: day) ?? day,
            to: calendar.date(byAdding: .day, value: 30, to: day) ?? day
        )
    }
}

private struct Arguments {
    private let values: [String: MCPJSONValue]

    init(_ values: [String: MCPJSONValue]?) throws {
        self.values = values ?? [:]
    }

    func string(_ key: String) -> String? {
        values[key]?.stringValue
    }

    func requiredString(_ key: String) throws -> String {
        guard let value = string(key), !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ArgumentsError("Missing required string argument \(key).")
        }
        return value
    }

    func optionalString(_ key: String) throws -> String? {
        guard let raw = values[key] else { return nil }
        guard case let .string(value) = raw else {
            throw ArgumentsError("\(key) must be a string.")
        }
        return value
    }

    func bool(_ key: String, default defaultValue: Bool) -> Bool {
        values[key]?.boolValue ?? defaultValue
    }

    func strictBool(_ key: String, default defaultValue: Bool) throws -> Bool {
        guard let raw = values[key] else { return defaultValue }
        guard let value = raw.boolValue else {
            throw ArgumentsError("\(key) must be a boolean.")
        }
        return value
    }

    func requiredBool(_ key: String) throws -> Bool {
        guard let raw = values[key], let value = raw.boolValue else {
            throw ArgumentsError("Missing required boolean argument \(key).")
        }
        return value
    }

    func stringArray(_ key: String) throws -> [String]? {
        guard let rawValue = values[key] else { return nil }
        guard let values = rawValue.arrayValue else {
            throw ArgumentsError("\(key) must be an array of strings.")
        }
        let strings = values.compactMap(\.stringValue)
        guard strings.count == values.count else {
            throw ArgumentsError("\(key) must be an array of strings.")
        }
        return strings.isEmpty ? nil : strings
    }

    func limit() throws -> Int {
        guard let raw = values["limit"]?.intValue else { return 50 }
        guard (1...100).contains(raw) else {
            throw ArgumentsError("limit must be between 1 and 100.")
        }
        return raw
    }

    func kinds(_ key: String) throws -> Set<MCPScheduleKind> {
        guard let values = values[key]?.arrayValue else { return [] }
        var result = Set<MCPScheduleKind>()
        for value in values {
            guard let raw = value.stringValue, let kind = MCPScheduleKind(rawValue: raw) else {
                throw ArgumentsError("kinds must contain only event or reminder.")
            }
            result.insert(kind)
        }
        return result
    }

    func kind(_ key: String) throws -> MCPScheduleKind {
        guard let raw = string(key), let kind = MCPScheduleKind(rawValue: raw) else {
            throw ArgumentsError("\(key) must be event or reminder.")
        }
        return kind
    }

    func clientRequestID() throws -> String? {
        guard let value = values["clientRequestId"] else { return nil }
        guard case let .string(raw) = value else {
            throw ArgumentsError("clientRequestId must be a string.")
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func timeZoneIdentifier(_ key: String) throws -> String? {
        guard let value = try optionalString(key) else { return nil }
        guard TimeZone(identifier: value) != nil else {
            throw ArgumentsError("\(key) must be a valid IANA time zone identifier.")
        }
        return value
    }

    func optionalURL(_ key: String) throws -> URL? {
        guard let value = try optionalString(key) else { return nil }
        guard let url = URL(string: value) else {
            throw ArgumentsError("\(key) must be a valid URL.")
        }
        return url
    }

    func optionalDate(_ key: String, calendar: Calendar) throws -> Date? {
        guard values[key] != nil else { return nil }
        return try date(key, default: .distantPast, calendar: calendar, endOfDay: false)
    }

    func requiredDate(_ key: String, calendar: Calendar) throws -> Date {
        guard values[key] != nil else {
            throw ArgumentsError("Missing required date argument \(key).")
        }
        return try date(key, default: .distantPast, calendar: calendar, endOfDay: false)
    }

    func date(
        _ key: String,
        default defaultValue: Date,
        calendar: Calendar,
        endOfDay: Bool
    ) throws -> Date {
        guard let rawValue = values[key] else { return defaultValue }
        guard case let .string(raw) = rawValue else {
            throw ArgumentsError("\(key) must be an ISO 8601 date or date-time.")
        }
        guard !raw.isEmpty else { return defaultValue }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: raw) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: raw) {
            return date
        }
        let components = raw.split(separator: "-").compactMap { Int($0) }
        guard components.count == 3 else {
            throw ArgumentsError("\(key) must be an ISO 8601 date or date-time.")
        }
        let dateComponents = DateComponents(year: components[0], month: components[1], day: components[2])
        guard let date = calendar.date(from: dateComponents) else {
            throw ArgumentsError("\(key) is not a valid calendar date.")
        }
        if endOfDay {
            return calendar.dateInterval(of: .day, for: date)?.end ?? date
        }
        return date
    }

    func eventPatch(calendar: Calendar) throws -> MCPEventPatch {
        let rawPatch = try patchObject()
        try rejectUnknownKeys(rawPatch, allowed: ["title", "calendarId", "startAt", "endAt", "allDay", "notes", "location", "url"])
        return MCPEventPatch(
            title: try patchString(rawPatch["title"], key: "patch.title"),
            calendarID: try patchString(rawPatch["calendarId"], key: "patch.calendarId"),
            startAt: try patchDate(rawPatch["startAt"], key: "patch.startAt", calendar: calendar),
            endAt: try patchDate(rawPatch["endAt"], key: "patch.endAt", calendar: calendar),
            allDay: try patchBool(rawPatch["allDay"], key: "patch.allDay"),
            notes: try patchNullableString(rawPatch["notes"], key: "patch.notes"),
            location: try patchNullableString(rawPatch["location"], key: "patch.location"),
            url: try patchNullableURL(rawPatch["url"], key: "patch.url")
        )
    }

    func reminderPatch(calendar: Calendar) throws -> MCPReminderPatch {
        let rawPatch = try patchObject()
        try rejectUnknownKeys(rawPatch, allowed: ["title", "reminderListId", "dueAt", "includesTime", "notes"])
        return MCPReminderPatch(
            title: try patchString(rawPatch["title"], key: "patch.title"),
            reminderListID: try patchString(rawPatch["reminderListId"], key: "patch.reminderListId"),
            dueAt: try patchNullableDate(rawPatch["dueAt"], key: "patch.dueAt", calendar: calendar),
            includesTime: try patchBool(rawPatch["includesTime"], key: "patch.includesTime"),
            notes: try patchNullableString(rawPatch["notes"], key: "patch.notes")
        )
    }

    private func patchObject() throws -> [String: MCPJSONValue] {
        guard let patch = values["patch"]?.objectValue else {
            throw ArgumentsError("patch must be an object.")
        }
        return patch
    }

    private func rejectUnknownKeys(_ values: [String: MCPJSONValue], allowed: Set<String>) throws {
        if let unknown = values.keys.first(where: { !allowed.contains($0) }) {
            throw ArgumentsError("Unsupported patch field \(unknown).")
        }
    }

    private func patchString(_ raw: MCPJSONValue?, key: String) throws -> String? {
        guard let raw else { return nil }
        guard case let .string(value) = raw, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ArgumentsError("\(key) must be a non-empty string.")
        }
        return value
    }

    private func patchBool(_ raw: MCPJSONValue?, key: String) throws -> Bool? {
        guard let raw else { return nil }
        guard let value = raw.boolValue else { throw ArgumentsError("\(key) must be a boolean.") }
        return value
    }

    private func patchDate(_ raw: MCPJSONValue?, key: String, calendar: Calendar) throws -> Date? {
        guard let raw else { return nil }
        guard case let .string(value) = raw else { throw ArgumentsError("\(key) must be an ISO 8601 date.") }
        let values = try Arguments([key: .string(value)])
        return try values.date(key, default: .distantPast, calendar: calendar, endOfDay: false)
    }

    private func patchNullableDate(
        _ raw: MCPJSONValue?,
        key: String,
        calendar: Calendar
    ) throws -> MCPPatchValue<Date>? {
        guard let raw else { return nil }
        if case .null = raw { return MCPPatchValue(nil) }
        return MCPPatchValue(try patchDate(raw, key: key, calendar: calendar))
    }

    private func patchNullableString(_ raw: MCPJSONValue?, key: String) throws -> MCPPatchValue<String>? {
        guard let raw else { return nil }
        if case .null = raw { return MCPPatchValue(nil) }
        guard case let .string(value) = raw else { throw ArgumentsError("\(key) must be a string or null.") }
        return MCPPatchValue(value)
    }

    private func patchNullableURL(_ raw: MCPJSONValue?, key: String) throws -> MCPPatchValue<URL>? {
        guard let raw else { return nil }
        if case .null = raw { return MCPPatchValue(nil) }
        guard case let .string(value) = raw, let url = URL(string: value) else {
            throw ArgumentsError("\(key) must be a valid URL or null.")
        }
        return MCPPatchValue(url)
    }
}

private struct ArgumentsError: Error {
    let message: String

    init(_ message: String) {
        self.message = message
    }
}
