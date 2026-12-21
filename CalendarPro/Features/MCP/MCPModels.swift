import Foundation

enum MCPJSONValue: Codable, Equatable, Hashable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([MCPJSONValue])
    case object([String: MCPJSONValue])

    init<T: Encodable>(_ value: T) throws {
        let data = try JSONEncoder().encode(value)
        self = try JSONDecoder().decode(Self.self, from: data)
    }

    func decoded<T: Decodable>(_ type: T.Type) throws -> T {
        let data = try JSONEncoder().encode(self)
        return try JSONDecoder().decode(type, from: data)
    }

    var stringValue: String? {
        guard case let .string(value) = self else { return nil }
        return value
    }

    var boolValue: Bool? {
        guard case let .bool(value) = self else { return nil }
        return value
    }

    var intValue: Int? {
        switch self {
        case let .int(value): return value
        case let .double(value): return Int(exactly: value)
        default: return nil
        }
    }

    var objectValue: [String: MCPJSONValue]? {
        guard case let .object(value) = self else { return nil }
        return value
    }

    var arrayValue: [MCPJSONValue]? {
        guard case let .array(value) = self else { return nil }
        return value
    }

    static func object<T: Encodable>(_ value: T) throws -> MCPJSONValue {
        try MCPJSONValue(value)
    }

    static func from(data: Data) throws -> MCPJSONValue {
        try JSONDecoder().decode(MCPJSONValue.self, from: data)
    }

    func encodedData() throws -> Data {
        try JSONEncoder().encode(self)
    }

    private enum CodingKeys: String, CodingKey {
        case value
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([MCPJSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: MCPJSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported MCP JSON value"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case let .bool(value):
            try container.encode(value)
        case let .int(value):
            try container.encode(value)
        case let .double(value):
            try container.encode(value)
        case let .string(value):
            try container.encode(value)
        case let .array(value):
            try container.encode(value)
        case let .object(value):
            try container.encode(value)
        }
    }
}

enum MCPScheduleKind: String, Codable, Equatable, Hashable, Sendable {
    case event
    case reminder
}

struct MCPScheduleItemReference: Codable, Equatable, Hashable, Sendable {
    let kind: MCPScheduleKind
    let id: String
}

struct MCPSourceDTO: Codable, Equatable, Hashable, Sendable {
    let id: String
    let title: String
    let accountTitle: String?
    let kind: MCPScheduleKind
    let writable: Bool
    let allowed: Bool
}

struct MCPRecurrenceDTO: Codable, Equatable, Hashable, Sendable {
    let summary: String
}

struct MCPScheduleItemDTO: Codable, Equatable, Hashable, Sendable {
    let reference: MCPScheduleItemReference
    let title: String
    let startAt: Date?
    let endAt: Date?
    let dueAt: Date?
    let allDay: Bool
    let includesTime: Bool
    let timeZoneIdentifier: String?
    let source: MCPSourceDTO
    let notes: String?
    let location: String?
    let url: URL?
    let completed: Bool?
    let canceled: Bool?
    let recurrence: MCPRecurrenceDTO?
    let modifiedAt: Date?
    let version: String
}

struct MCPListSourcesResultDTO: Codable, Equatable, Sendable {
    let eventCalendars: [MCPSourceDTO]
    let reminderLists: [MCPSourceDTO]
    let eventAccess: String
    let reminderAccess: String
    let writeMode: String
    let deleteEnabled: Bool
}

struct MCPQueryResultDTO: Codable, Equatable, Sendable {
    let items: [MCPScheduleItemDTO]
    let searchedFrom: Date
    let searchedTo: Date
    let timeZoneIdentifier: String
    let truncated: Bool
    let nextCursor: String?
    let searchBasis: String
}

struct MCPDeletePreviewDTO: Codable, Equatable, Sendable {
    let operation: String
    let reference: MCPScheduleItemReference
    let title: String
    let source: MCPSourceDTO
    let expectedVersion: String
    let expiresAt: Date
    let confirmationToken: String
    let recurrenceScope: String?
}

struct MCPDeleteResultDTO: Codable, Equatable, Sendable {
    let reference: MCPScheduleItemReference
    let title: String
    let source: MCPSourceDTO
    let deletedAt: Date
    let recurrenceScope: String?
}

/// A value in a write patch can be omitted, set to a value, or explicitly
/// cleared. The distinction is important for notes, locations, and links.
struct MCPPatchValue<Value: Equatable & Sendable>: Equatable, Sendable {
    let value: Value?

    init(_ value: Value?) {
        self.value = value
    }
}

struct MCPCreateEventInput: Equatable, Sendable {
    let title: String
    let calendarID: String
    let startAt: Date
    let endAt: Date
    let allDay: Bool
    let timeZoneIdentifier: String?
    let notes: String?
    let location: String?
    let url: URL?
    let clientRequestID: String?
}

struct MCPEventPatch: Equatable, Sendable {
    var title: String?
    var calendarID: String?
    var startAt: Date?
    var endAt: Date?
    var allDay: Bool?
    var notes: MCPPatchValue<String>?
    var location: MCPPatchValue<String>?
    var url: MCPPatchValue<URL>?

    var changesDates: Bool {
        startAt != nil || endAt != nil || allDay != nil
    }
}

struct MCPUpdateEventInput: Equatable, Sendable {
    let id: String
    let expectedVersion: String
    let patch: MCPEventPatch
}

struct MCPCreateReminderInput: Equatable, Sendable {
    let title: String
    let reminderListID: String
    let dueAt: Date?
    let includesTime: Bool
    let notes: String?
    let clientRequestID: String?
}

struct MCPReminderPatch: Equatable, Sendable {
    var title: String?
    var reminderListID: String?
    var dueAt: MCPPatchValue<Date>?
    var includesTime: Bool?
    var notes: MCPPatchValue<String>?
}

struct MCPUpdateReminderInput: Equatable, Sendable {
    let id: String
    let expectedVersion: String
    let patch: MCPReminderPatch
}

struct MCPToolOutput: Codable, Equatable, Sendable {
    let text: String
    let structuredContent: MCPJSONValue?
    let isError: Bool

    static func success<T: Encodable>(text: String, value: T) throws -> MCPToolOutput {
        MCPToolOutput(text: text, structuredContent: try MCPJSONValue(value), isError: false)
    }

    static func failure(code: MCPErrorCode, message: String) -> MCPToolOutput {
        let payload: MCPJSONValue = .object([
            "error": .object([
                "code": .string(code.rawValue),
                "message": .string(message)
            ])
        ])
        return MCPToolOutput(
            text: "\(code.rawValue): \(message)",
            structuredContent: payload,
            isError: true
        )
    }
}

struct MCPIPCRequest: Codable, Equatable, Sendable {
    let requestID: UUID
    let protocolVersion: Int
    let nonce: String
    let method: String
    let toolName: String?
    let arguments: [String: MCPJSONValue]?
}

struct MCPIPCResponse: Codable, Equatable, Sendable {
    let requestID: UUID
    let ok: Bool
    let output: MCPToolOutput?
    let error: MCPErrorPayload?
}

struct MCPErrorPayload: Codable, Equatable, Sendable {
    let code: MCPErrorCode
    let message: String
}

enum MCPErrorCode: String, Codable, Equatable, Sendable {
    case mcpDisabled = "mcp_disabled"
    case permissionRequired = "permission_required"
    case sourceNotAllowed = "source_not_allowed"
    case sourceNotFound = "source_not_found"
    case readOnlySource = "read_only_source"
    case writeDisabled = "write_disabled"
    case deleteDisabled = "delete_disabled"
    case itemNotFound = "item_not_found"
    case invalidArguments = "invalid_arguments"
    case invalidSchedule = "invalid_schedule"
    case conflict = "conflict"
    case idempotencyConflict = "idempotency_conflict"
    case confirmationRequired = "confirmation_required"
    case confirmationExpired = "confirmation_expired"
    case noSearchableSources = "no_searchable_sources"
    case appNotRunning = "app_not_running"
    case internalError = "internal_error"
}

struct MCPIPCEndpointDescriptor: Codable, Equatable, Sendable {
    let port: UInt16
    let processID: Int32
    let nonce: String
    let protocolVersion: Int
}
