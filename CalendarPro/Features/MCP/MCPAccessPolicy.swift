import Foundation

enum MCPWriteMode: String, Codable, Equatable, Sendable {
    case readOnly = "read_only"
    case readWrite = "read_write"
}

struct MCPPreferences: Codable, Equatable, Sendable {
    var isEnabled: Bool = false
    var writeMode: MCPWriteMode = .readOnly
    var allowsDelete: Bool = false
    var allowedEventCalendarIDs: [String] = []
    var allowedReminderCalendarIDs: [String] = []
    var includeSensitiveDetails: Bool = false
    var auditLoggingEnabled: Bool = true

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case writeMode
        case allowsDelete
        case allowedEventCalendarIDs
        case allowedReminderCalendarIDs
        case includeSensitiveDetails
        case auditLoggingEnabled
    }

    init(
        isEnabled: Bool = false,
        writeMode: MCPWriteMode = .readOnly,
        allowsDelete: Bool = false,
        allowedEventCalendarIDs: [String] = [],
        allowedReminderCalendarIDs: [String] = [],
        includeSensitiveDetails: Bool = false,
        auditLoggingEnabled: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.writeMode = writeMode
        self.allowsDelete = allowsDelete
        self.allowedEventCalendarIDs = allowedEventCalendarIDs
        self.allowedReminderCalendarIDs = allowedReminderCalendarIDs
        self.includeSensitiveDetails = includeSensitiveDetails
        self.auditLoggingEnabled = auditLoggingEnabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        writeMode = try container.decodeIfPresent(MCPWriteMode.self, forKey: .writeMode) ?? .readOnly
        allowsDelete = try container.decodeIfPresent(Bool.self, forKey: .allowsDelete) ?? false
        allowedEventCalendarIDs = try container.decodeIfPresent([String].self, forKey: .allowedEventCalendarIDs) ?? []
        allowedReminderCalendarIDs = try container.decodeIfPresent([String].self, forKey: .allowedReminderCalendarIDs) ?? []
        includeSensitiveDetails = try container.decodeIfPresent(Bool.self, forKey: .includeSensitiveDetails) ?? false
        auditLoggingEnabled = try container.decodeIfPresent(Bool.self, forKey: .auditLoggingEnabled) ?? true
    }

    static let `default` = MCPPreferences()
}

@MainActor
final class MCPAccessPolicy {
    private let preferencesProvider: () -> MCPPreferences

    init(preferencesProvider: @escaping () -> MCPPreferences) {
        self.preferencesProvider = preferencesProvider
    }

    var preferences: MCPPreferences { preferencesProvider() }

    func ensureEnabled() throws {
        guard preferences.isEnabled else {
            throw MCPPolicyError(code: .mcpDisabled, message: "Enable MCP in Calendar Pro settings first.")
        }
    }

    func ensureDeleteEnabled() throws {
        guard preferences.allowsDelete else {
            throw MCPPolicyError(code: .deleteDisabled, message: "Enable delete access in Calendar Pro settings first.")
        }
    }

    func sourceAllowed(kind: MCPScheduleKind, id: String) -> Bool {
        let ids = kind == .event
            ? preferences.allowedEventCalendarIDs
            : preferences.allowedReminderCalendarIDs
        return ids.isEmpty || ids.contains(id)
    }

    func accessValue(isAuthorized: Bool, status: String) -> String {
        if isAuthorized { return "ready" }
        return status
    }
}

struct MCPPolicyError: Error, Equatable, Sendable {
    let code: MCPErrorCode
    let message: String
}
