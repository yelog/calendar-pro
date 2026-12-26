import CryptoKit
import Darwin
import Foundation

struct MCPClientSnapshot: Equatable, Sendable {
    let client: MCPClientConfiguration
    let url: URL
    let status: MCPClientStatus
    let entry: MCPClientEntry?
    let bridgeAvailable: Bool
    fileprivate let revision: SHA256.Digest?
    var hasReadableFile: Bool { revision != nil }
}

/// Held only in memory by the settings view, cleared on timeout or navigation.
struct MCPClientChange: Sendable {
    let id = UUID()
    let client: MCPClientConfiguration
    fileprivate let url: URL
    fileprivate let original: Data?
    fileprivate let savedRevision: SHA256.Digest
    fileprivate let deadline = ContinuousClock.now + .seconds(10)
}

actor MCPClientConfigStore {
    nonisolated let bridge: URL
    private let files = FileManager.default
    private static let maximumSize = 4 * 1024 * 1024

    init(bridge: URL = Bundle.main.bundleURL.appending(path: MCPClientConfiguration.bridgeLocation)) {
        self.bridge = bridge
    }

    func inspect(_ client: MCPClientConfiguration, at url: URL) -> MCPClientSnapshot {
        let available = files.isExecutableFile(atPath: bridge.path)
        var revision: SHA256.Digest?
        func snapshot(_ status: MCPClientStatus, _ entry: MCPClientEntry? = nil) -> MCPClientSnapshot {
            MCPClientSnapshot(client: client, url: url, status: status, entry: entry,
                              bridgeAvailable: available, revision: revision)
        }
        do {
            let contents = try read(url)
            revision = contents.revision
            let editor = try editor(client, contents.data, at: url)
            guard let entry = editor.entry else { return snapshot(.notConfigured) }
            switch entry.launcher {
            case .codexProxy: return snapshot(entry.disabled ? .disabledByClient : .configuredCustom, entry)
            case .custom: return snapshot(.customLaunch, entry)
            case .direct: break
            }
            guard isBridgePath(entry.command) else { return snapshot(.conflict) }
            if entry.command != bridge.path {
                let exists = files.isExecutableFile(atPath: entry.command)
                return snapshot(exists ? .differentInstallation : .invalidPath, entry)
            }
            guard available else { return snapshot(.invalidPath, entry) }
            return snapshot(entry.disabled ? .disabledByClient : .configured, entry)
        } catch MCPClientConfigError.access {
            return snapshot(.permissionDenied)
        } catch MCPClientConfigError.conflict {
            return snapshot(.conflict)
        } catch MCPClientConfigError.unsupported {
            return snapshot(.unavailable)
        } catch {
            return snapshot(.invalidConfiguration)
        }
    }

    func apply(_ action: MCPClientAction, to snapshot: MCPClientSnapshot, confirmed: Bool = false) throws -> MCPClientChange? {
        let client = snapshot.client
        let url = snapshot.url
        let current = try read(url)
        guard current.revision == snapshot.revision else { throw MCPClientConfigError.changed }
        let config = try editor(client, current.data, at: url)
        var expected = config.entry
        if let entry = expected {
            if entry.launcher == .direct && !isBridgePath(entry.command) { throw MCPClientConfigError.conflict }
            // Include the recognized adapter's revision even when its TOML is unchanged.
            guard snapshot.entry == entry else { throw MCPClientConfigError.changed }
            if entry.launcher == .custom && action != .migrate { throw MCPClientConfigError.conflict }
        }
        guard action == .remove || files.isExecutableFile(atPath: bridge.path) else { throw MCPClientConfigError.bridgeMissing }
        switch action {
        case .enable:
            if let entry = expected {
                guard entry.command == bridge.path || entry.usesCodexProxy else { throw MCPClientConfigError.conflict }
                guard entry.disabled else { return nil }
                expected?.disabled = false
            } else {
                expected = MCPClientEntry(command: bridge.path, disabled: false, custom: false)
            }
        case .remove:
            guard let entry = expected else { return nil }
            guard !entry.requiresRemovalConfirmation || confirmed else { throw MCPClientConfigError.confirmationRequired }
            expected = nil
        case .repair, .migrate:
            guard let entry = expected else { throw MCPClientConfigError.conflict }
            if action == .migrate {
                guard client == .codex, entry.launcher != .direct else { throw MCPClientConfigError.conflict }
                guard confirmed else { throw MCPClientConfigError.confirmationRequired }
            } else {
                guard entry.launcher == .direct else { throw MCPClientConfigError.conflict }
                guard entry.command != bridge.path else { return nil }
            }
            expected = MCPClientEntry(command: bridge.path, disabled: entry.disabled, custom: entry.custom)
        }
        let candidate = try config.editing(action, path: bridge.path)
        guard candidate.count <= Self.maximumSize, try editor(client, candidate, at: url).entry == expected else {
            throw MCPClientConfigError.unsupported
        }
        try save(candidate, at: url, replacing: current)
        return MCPClientChange(client: client, url: url, original: current.data, savedRevision: SHA256.hash(data: candidate))
    }

    func undo(_ change: MCPClientChange) throws {
        let current = try read(change.url)
        guard .now < change.deadline, current.revision == change.savedRevision else { throw MCPClientConfigError.changed }
        if let original = change.original {
            try save(original, at: change.url, replacing: current)
        } else {
            // Only unlink a file we created, never its parent directory.
            guard try read(change.url) == current else { throw MCPClientConfigError.changed }
            guard unlink(change.url.path) == 0 else { throw MCPClientConfigError.saveFailed }
        }
    }

    private func isBridgePath(_ path: String) -> Bool {
        path == bridge.path || (path.hasPrefix("/") && !path.utf8.contains(0) &&
            path.hasSuffix(".app/" + MCPClientConfiguration.bridgeLocation))
    }

    private func editor(_ client: MCPClientConfiguration, _ data: Data?, at url: URL) throws -> any MCPClientConfigEditor {
        switch client {
        case .codex: return try MCPCodexConfigEditor(data ?? Data(), configURL: url)
        case .cursor, .claudeDesktop: return try MCPJSONConfigEditor(data ?? Data())
        case .stdio: throw MCPClientConfigError.unsupported
        }
    }

    private struct FileContents: Equatable {
        let data: Data?
        let mode: mode_t
        var revision: SHA256.Digest? { data.map { SHA256.hash(data: $0) } }
    }

    private func read(_ url: URL) throws -> FileContents {
        // Never follow a config-file symlink or read from pipes, devices or another user's files.
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if descriptor < 0 {
            guard errno == ENOENT else { throw MCPClientConfigError.access }
            let parent = MCPClientConfiguration.nearestExistingLocation(url.deletingLastPathComponent())
            guard files.isWritableFile(atPath: parent.path) else { throw MCPClientConfigError.access }
            return FileContents(data: nil, mode: 0o600)
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_uid == geteuid(), info.st_mode & 0o200 != 0,
              files.isWritableFile(atPath: url.path), files.isWritableFile(atPath: url.deletingLastPathComponent().path)
        else { throw MCPClientConfigError.access }
        guard info.st_size <= Self.maximumSize else { throw MCPClientConfigError.unsupported }
        let data: Data
        do { data = try handle.read(upToCount: Int(info.st_size) + 1) ?? Data() } catch { throw MCPClientConfigError.access }
        guard data.count == info.st_size else { throw MCPClientConfigError.changed }
        return FileContents(data: data, mode: info.st_mode & 0o777)
    }

    private func save(_ data: Data, at url: URL, replacing original: FileContents) throws {
        let directory = url.deletingLastPathComponent()
        do {
            if original.data == nil {
                try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
            let temporary = directory.appending(path: ".calendar-pro-\(UUID().uuidString).tmp")
            let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            guard descriptor >= 0 else { throw MCPClientConfigError.access }
            defer { _ = unlink(temporary.path) }
            let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            try file.write(contentsOf: data)
            guard fchmod(descriptor, original.mode) == 0 else { throw MCPClientConfigError.access }
            try file.close()
            guard try read(url) == original else { throw MCPClientConfigError.changed }
            let flags = original.data == nil ? UInt32(RENAME_EXCL) : 0
            guard renamex_np(temporary.path, url.path, flags) == 0 else {
                throw errno == EEXIST ? MCPClientConfigError.changed : MCPClientConfigError.saveFailed
            }
            guard try read(url).data == data else { throw MCPClientConfigError.changed }
        } catch let error as MCPClientConfigError {
            throw error
        } catch {
            throw MCPClientConfigError.saveFailed
        }
    }
}
