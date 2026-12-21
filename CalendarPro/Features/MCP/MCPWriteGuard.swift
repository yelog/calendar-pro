import Foundation

/// Centralizes the checks that must run before a mutating MCP operation.
/// EventKit still performs the final writable-source check in the store because
/// source capabilities can change while the app is running.
@MainActor
final class MCPWriteGuard {
    private let policy: MCPAccessPolicy

    init(policy: MCPAccessPolicy) {
        self.policy = policy
    }

    func ensureWriteEnabled() throws {
        try policy.ensureEnabled()
        guard policy.preferences.writeMode == .readWrite else {
            throw MCPPolicyError(
                code: .writeDisabled,
                message: "MCP is in read-only mode. Enable controlled writes in Calendar Pro settings first."
            )
        }
    }

    func ensureSourceWritable(
        kind: MCPScheduleKind,
        id: String,
        writable: Bool
    ) throws {
        guard policy.sourceAllowed(kind: kind, id: id) else {
            throw MCPPolicyError(
                code: .sourceNotAllowed,
                message: "The requested schedule source is not allowed for MCP."
            )
        }
        guard writable else {
            throw MCPPolicyError(
                code: .readOnlySource,
                message: "The requested schedule source does not allow changes."
            )
        }
    }

    func ensureExpectedVersion(expected: String, current: String) throws {
        guard expected == current else {
            throw MCPPolicyError(
                code: .conflict,
                message: "The schedule item changed since it was read. Refresh it and retry with the latest version."
            )
        }
    }
}
