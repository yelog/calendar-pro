import Foundation

@MainActor
final class MCPConfirmationStore {
    struct Challenge: Equatable, Sendable {
        let token: String
        let expiresAt: Date
    }

    private struct Entry: Sendable {
        let operation: String
        let kind: MCPScheduleKind
        let id: String
        let expectedVersion: String
        let expiresAt: Date
    }

    private let lifetime: TimeInterval
    private let nowProvider: () -> Date
    private var entries: [String: Entry] = [:]

    init(
        lifetime: TimeInterval = 5 * 60,
        nowProvider: @escaping () -> Date = Date.init
    ) {
        self.lifetime = lifetime
        self.nowProvider = nowProvider
    }

    func issue(
        operation: String,
        kind: MCPScheduleKind,
        id: String,
        expectedVersion: String
    ) -> Challenge {
        let now = nowProvider()
        pruneExpired(now: now)
        let token = UUID().uuidString
        let expiresAt = now.addingTimeInterval(lifetime)
        entries[token] = Entry(
            operation: operation,
            kind: kind,
            id: id,
            expectedVersion: expectedVersion,
            expiresAt: expiresAt
        )
        return Challenge(token: token, expiresAt: expiresAt)
    }

    func consume(
        token: String,
        operation: String,
        kind: MCPScheduleKind,
        id: String,
        expectedVersion: String
    ) throws {
        let now = nowProvider()
        guard let entry = entries[token] else {
            throw MCPStoreError(
                code: .confirmationExpired,
                message: "The confirmation token is missing, expired, or already used."
            )
        }
        guard entry.expiresAt > now else {
            entries.removeValue(forKey: token)
            throw MCPStoreError(
                code: .confirmationExpired,
                message: "The confirmation token has expired. Request a new deletion preview."
            )
        }
        guard entry.operation == operation,
              entry.kind == kind,
              entry.id == id,
              entry.expectedVersion == expectedVersion else {
            throw MCPStoreError(
                code: .confirmationRequired,
                message: "The confirmation token does not match this item, version, or operation."
            )
        }
        entries.removeValue(forKey: token)
    }

    private func pruneExpired(now: Date) {
        entries = entries.filter { $0.value.expiresAt > now }
    }
}
