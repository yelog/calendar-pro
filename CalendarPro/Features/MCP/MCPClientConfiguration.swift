import AppKit
import CryptoKit
import Foundation

enum MCPClientConfiguration: String, CaseIterable, Sendable {
    case codex
    case claudeDesktop
    case cursor
    case stdio

    static let managed = allCases.filter { $0 != .stdio }
    static let bridgeLocation = "Contents/Helpers/CalendarProMCPBridge"

    var title: String {
        switch self {
        case .codex: return "Codex"
        case .claudeDesktop: return "Claude Desktop"
        case .cursor: return "Cursor"
        case .stdio: return L("MCP Other Clients")
        }
    }

    func configurationURL(home: URL, codexHome: URL?) -> URL? {
        switch self {
        case .codex: return (codexHome ?? home.appending(path: ".codex")).appending(path: "config.toml")
        case .claudeDesktop: return home.appending(path: "Library/Application Support/Claude/claude_desktop_config.json")
        case .cursor: return home.appending(path: ".cursor/mcp.json")
        case .stdio: return nil
        }
    }

    static func nearestExistingLocation(_ url: URL) -> URL {
        var location = url
        while location.path != "/", !FileManager.default.fileExists(atPath: location.path) {
            let parent = location.deletingLastPathComponent()
            guard parent != location else { break }
            location = parent
        }
        return location
    }

    var copyTitle: String {
        self == .stdio ? L("MCP Copy Path") : L("Copy Configuration")
    }

    func instructions(file: URL?) -> String {
        guard let file else { return L("MCP STDIO Instructions") }
        let path = (file.path as NSString).abbreviatingWithTildeInPath
        switch self {
        case .codex: return LF("MCP Codex Instructions %@", path)
        case .claudeDesktop: return LF("MCP Claude Instructions %@", path)
        case .cursor: return LF("MCP Cursor Instructions %@", path)
        case .stdio: return L("MCP STDIO Instructions")
        }
    }

    func bundledSnippet(bundleURL: URL = Bundle.main.bundleURL) -> String? {
        let path = bundleURL.appending(path: Self.bridgeLocation).path
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        return try? snippet(bridgePath: path)
    }

    @MainActor
    static func copy(_ snippet: String, to pasteboard: NSPasteboard) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(snippet, forType: .string)
    }

    static func quotedPath(_ path: String) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return String(decoding: try encoder.encode(path), as: UTF8.self)
            .replacingOccurrences(of: "\u{7f}", with: "\\u007F")
    }

    func snippet(bridgePath: String) throws -> String {
        switch self {
        case .codex:
            return "[mcp_servers.calendar-pro]\ncommand = \(try Self.quotedPath(bridgePath))"
        case .claudeDesktop, .cursor:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            let config = ["mcpServers": ["calendar-pro": ["command": bridgePath]]]
            return String(decoding: try encoder.encode(config), as: UTF8.self)
        case .stdio:
            return bridgePath
        }
    }
}

struct MCPClientEntry: Equatable, Sendable {
    enum Launcher: Equatable, Sendable {
        case direct
        case codexProxy(revision: SHA256.Digest)
        case custom
    }

    let command: String
    var disabled: Bool
    let custom: Bool
    var launcher: Launcher = .direct

    var usesCodexProxy: Bool {
        if case .codexProxy = launcher { return true }
        return false
    }

    var requiresRemovalConfirmation: Bool { custom || launcher != .direct }
}

enum MCPClientStatus: Equatable, Sendable {
    case configured, configuredCustom, customLaunch, notConfigured, disabledByClient
    case invalidPath, differentInstallation, conflict
    case invalidConfiguration, permissionDenied, unavailable
}

enum MCPClientAction: Sendable {
    case enable, remove, repair, migrate
}

enum MCPClientConfigError: Error {
    case changed, bridgeMissing, confirmationRequired, invalid, conflict, unsupported, access, saveFailed
}

protocol MCPClientConfigEditor {
    var entry: MCPClientEntry? { get }
    func editing(_ action: MCPClientAction, path: String) throws -> Data
}
