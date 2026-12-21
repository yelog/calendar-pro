import Foundation

@MainActor
final class MCPIdempotencyStore {
    enum LookupResult {
        case missing
        case replay(MCPToolOutput)
        case conflict
    }

    private struct Entry {
        let fingerprint: String
        let output: MCPToolOutput
        let createdAt: Date
    }

    private var entries: [String: Entry] = [:]
    private let lifetime: TimeInterval
    private let nowProvider: () -> Date

    init(lifetime: TimeInterval = 24 * 60 * 60, nowProvider: @escaping () -> Date = Date.init) {
        self.lifetime = lifetime
        self.nowProvider = nowProvider
    }

    func lookup(
        operation: String,
        clientRequestID: String,
        fingerprint: String
    ) -> LookupResult {
        purgeExpired()
        let key = storageKey(operation: operation, clientRequestID: clientRequestID)
        guard let entry = entries[key] else { return .missing }
        guard entry.fingerprint == fingerprint else { return .conflict }
        return .replay(entry.output)
    }

    func remember(
        operation: String,
        clientRequestID: String,
        fingerprint: String,
        output: MCPToolOutput
    ) {
        purgeExpired()
        let key = storageKey(operation: operation, clientRequestID: clientRequestID)
        entries[key] = Entry(fingerprint: fingerprint, output: output, createdAt: nowProvider())
    }

    private func storageKey(operation: String, clientRequestID: String) -> String {
        "(operation)\u{1F}(clientRequestID)"
    }

    private func purgeExpired() {
        let cutoff = nowProvider().addingTimeInterval(-lifetime)
        entries = entries.filter { $0.value.createdAt >= cutoff }
    }
}
