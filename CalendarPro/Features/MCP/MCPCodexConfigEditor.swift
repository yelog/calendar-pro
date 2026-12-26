import CryptoKit
import Darwin
import Foundation
import TOML

struct MCPCodexConfigEditor: MCPClientConfigEditor {
    private typealias Table = [String: TOMLValue]
    private let source: String
    private let document: Table
    let entry: MCPClientEntry?

    init(_ data: Data, configURL: URL) throws {
        guard let text = String(data: data, encoding: .utf8) else { throw MCPClientConfigError.invalid }
        source = text
        document = try Self.parse(text)
        guard let value = document["mcp_servers"] else {
            entry = nil
            return
        }
        guard case .table(let servers) = value else { throw MCPClientConfigError.invalid }
        guard let server = servers["calendar-pro"] else {
            entry = nil
            return
        }
        guard case .table(let fields) = server, case .string(let command) = fields["command"], fields["url"] == nil else {
            throw MCPClientConfigError.conflict
        }
        guard case .boolean(let enabled) = fields["enabled"] ?? .boolean(true) else {
            throw MCPClientConfigError.invalid
        }
        let launcher = Self.launcher(command: command, args: fields["args"], configURL: configURL)
        let standardKeys: Set<String> = launcher == .direct ? ["command", "enabled"] : ["command", "enabled", "args"]
        entry = MCPClientEntry(command: command, disabled: !enabled,
                               custom: !Set(fields.keys).isSubset(of: standardKeys), launcher: launcher)
    }

    static func proxyURL(for configURL: URL) -> URL {
        configURL.deletingLastPathComponent().appending(path: "bin/calendar-pro-mcp.py")
    }

    private static func launcher(command: String, args: TOMLValue?, configURL: URL) -> MCPClientEntry.Launcher {
        guard ["python3", "python", "sh", "bash", "zsh", "node", "uv", "uvx", "npx"].contains((command as NSString).lastPathComponent),
              case .array(let arguments) = args, !arguments.isEmpty,
              arguments.allSatisfy({ if case .string = $0 { true } else { false } }) else { return .direct }
        let proxy = proxyURL(for: configURL)
        guard command == "/usr/bin/python3", arguments == [.string("-I"), .string("-B"), .string(proxy.path)],
              let revision = legacyProxyRevision(at: proxy) else { return .custom }
        return .codexProxy(revision: revision)
    }

    // Classify only the old local adapter. Never run the command or open arbitrary paths from args.
    private static func legacyProxyRevision(at proxy: URL) -> SHA256.Digest? {
        let fd = open(proxy.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(),
              info.st_nlink == 1, info.st_size > 0, info.st_size <= 32_768,
              let data = try? handle.read(upToCount: Int(info.st_size) + 1), data.count == info.st_size,
              let source = String(data: data, encoding: .utf8) else { return nil }
        let lines = source.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.contains("BRIDGE = \"/Applications/CalendarPro.app/\(MCPClientConfiguration.bridgeLocation)\""),
              lines.contains(#"if isinstance(experimental.get("codex/auth-change"), dict):"#),
              lines.contains(#"del experimental["codex/auth-change"]"#),
              lines.contains(where: { $0.hasPrefix("with subprocess.Popen([BRIDGE],") }) else { return nil }
        return SHA256.hash(data: data)
    }

    func editing(_ action: MCPClientAction, path: String) throws -> Data {
        var expected = document
        var servers: Table = [:]
        if case .table(let existing) = document["mcp_servers"] { servers = existing }
        var fields: Table = [:]
        if case .table(let existing) = servers["calendar-pro"] { fields = existing }
        let candidate: String
        if action == .enable && entry == nil {
            let newline = source.contains("\r\n") ? "\r\n" : "\n"
            let separator = source.isEmpty || source.last?.isNewline == true ? "" : newline
            let snippet = try MCPClientConfiguration.codex.snippet(bridgePath: path)
            candidate = source + separator + snippet.replacingOccurrences(of: "\n", with: newline) + newline
            fields["command"] = .string(path)
        } else {
            candidate = try editExisting(action, path: path)
            if action == .repair || action == .migrate { fields["command"] = .string(path) }
            if action == .migrate { fields.removeValue(forKey: "args") }
            if action == .enable { fields["enabled"] = .boolean(true) }
        }
        servers["calendar-pro"] = action == .remove ? nil : .table(fields)
        expected["mcp_servers"] = .table(servers)
        // Never commit an edit that moved a key to a different section or dropped custom fields.
        guard var parsed = try? Self.parse(candidate) else { throw MCPClientConfigError.unsupported }
        if parsed["mcp_servers"] == nil { parsed["mcp_servers"] = .table([:]) }
        guard parsed == expected else { throw MCPClientConfigError.unsupported }
        return Data(candidate.utf8)
    }

    private static func parse(_ text: String) throws -> Table {
        guard case .table(let table) = try TOMLDecoder().decode(TOMLValue.self, from: text) else {
            throw MCPClientConfigError.invalid
        }
        return table
    }

    /// Parse complete statements (not header-looking lines inside strings or arrays).
    /// Only standard server tables are edited. Other spellings remain readable, but
    /// require manual editing when we cannot prove the exact source span.
    private func editExisting(_ action: MCPClientAction, path: String) throws -> String {
        var output = ""
        var start = source.startIndex
        var insideServer = false
        var topLevel = false
        while start < source.endIndex {
            let (statement, parsed) = try statement(at: start)
            start = statement.endIndex
            let trimmed = statement.drop { $0 == " " || $0 == "\t" }
            if trimmed.first == "[" {
                insideServer = false
                topLevel = false
                if case .table(let servers) = parsed["mcp_servers"], case .table(let fields) = servers["calendar-pro"] {
                    insideServer = true
                    topLevel = fields.isEmpty
                }
            }
            guard insideServer, !parsed.isEmpty else {
                output += statement
                continue
            }
            if action == .remove { continue }
            if action == .migrate, topLevel, parsed["args"] != nil { continue }
            let field = action == .enable ? "enabled" : "command"
            guard topLevel, parsed[field] != nil else {
                output += statement
                continue
            }
            let replacement = action == .enable ? "true" : try MCPClientConfiguration.quotedPath(path)
            output += try replacingValue(in: statement, with: replacement)
        }
        return output
    }

    private func statement(at start: String.Index) throws -> (Substring, Table) {
        var end = start
        // Bound repeated parsing of an exceptionally long multiline statement.
        for _ in 0..<128 {
            let newline = source[end...].firstIndex { $0 == "\n" || $0 == "\r\n" }
            end = newline.map { source.index(after: $0) } ?? source.endIndex
            let slice = source[start..<end]
            if let parsed = try? Self.parse(String(slice)) { return (slice, parsed) }
            if end == source.endIndex { break }
        }
        throw MCPClientConfigError.unsupported
    }

    private func replacingValue(in statement: Substring, with replacement: String) throws -> String {
        guard let equals = statement.firstIndex(of: "=") else { throw MCPClientConfigError.unsupported }
        let value = statement[statement.index(after: equals)...].drop { $0 == " " || $0 == "\t" }
        let prefix = statement[..<value.startIndex]
        if value.hasPrefix("false") { return prefix + replacement + value.dropFirst(5) }
        guard let quote = value.first, quote == "\"" || quote == "'",
              !value.hasPrefix(String(repeating: quote, count: 3)) else { throw MCPClientConfigError.unsupported }
        var escaped = false
        for index in value.dropFirst().indices {
            let character = value[index]
            if !escaped && character == quote {
                return prefix + replacement + value[value.index(after: index)...]
            }
            escaped = !escaped && quote == "\"" && character == "\\"
        }
        throw MCPClientConfigError.unsupported
    }
}
