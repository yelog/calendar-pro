import Foundation

struct MCPAuditRecord: Codable, Equatable, Sendable {
    let timestamp: Date
    let operation: String
    let outcome: String
    let kind: MCPScheduleKind?
    let itemID: String?
    let sourceID: String?
}

@MainActor
final class MCPAuditLogger {
    private let fileURL: URL
    private let fileManager: FileManager
    private let nowProvider: () -> Date

    init(
        fileURL: URL = MCPIPCPaths.directoryURL.appendingPathComponent("audit.jsonl"),
        fileManager: FileManager = .default,
        nowProvider: @escaping () -> Date = Date.init
    ) {
        self.fileURL = fileURL
        self.fileManager = fileManager
        self.nowProvider = nowProvider
    }

    func record(
        operation: String,
        outcome: String,
        kind: MCPScheduleKind?,
        itemID: String?,
        sourceID: String?
    ) {
        let record = MCPAuditRecord(
            timestamp: nowProvider(),
            operation: operation,
            outcome: outcome,
            kind: kind,
            itemID: itemID,
            sourceID: sourceID
        )
        do {
            try prepareFile()
            var data = try mcpISO8601Encoder().encode(record)
            data.append(0x0A)
            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch {
            // Auditing must not make an otherwise authorized schedule operation fail.
        }
    }

    private func prepareFile() throws {
        let directory = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        if !fileManager.fileExists(atPath: fileURL.path) {
            guard fileManager.createFile(
                atPath: fileURL.path,
                contents: nil,
                attributes: [.posixPermissions: 0o600]
            ) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
