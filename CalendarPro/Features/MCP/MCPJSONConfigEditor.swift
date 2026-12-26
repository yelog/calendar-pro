import Foundation

/// Index the original UTF-8 so editing one member never normalizes another client's
/// numbers, escape sequences, indentation or key order. Reject duplicate decoded keys.
struct MCPJSONConfigEditor: MCPClientConfigEditor {
    private let source: Data
    private let root: Node
    private let servers: Node?
    private let server: Node?
    let entry: MCPClientEntry?

    init(_ data: Data) throws {
        let bytes = data.allSatisfy(Self.whitespace) ? Data("{}".utf8) : data
        guard String(data: bytes, encoding: .utf8) != nil,
              (try? JSONSerialization.jsonObject(with: bytes)) is [String: Any] else {
            throw MCPClientConfigError.invalid
        }
        var parser = Parser(data: bytes)
        source = bytes
        root = try parser.node(depth: 0)
        parser.skipSpaces()
        guard parser.offset == bytes.count, root.isObject else { throw MCPClientConfigError.invalid }
        servers = root["mcpServers"]
        guard servers?.isObject != false else { throw MCPClientConfigError.invalid }
        server = servers?["calendar-pro"]
        guard let server else {
            entry = nil
            return
        }
        guard let command = server["command"], server["url"] == nil,
              let path = try? JSONDecoder().decode(String.self, from: bytes[command.range]) else {
            throw MCPClientConfigError.conflict
        }
        guard server["disabled"] == nil || server["enabled"] == nil else { throw MCPClientConfigError.invalid }
        var disabled = false
        if let flag = server["disabled"] ?? server["enabled"] {
            guard let value = try? JSONDecoder().decode(Bool.self, from: bytes[flag.range]) else {
                throw MCPClientConfigError.invalid
            }
            disabled = server["disabled"] == nil ? !value : value
        }
        entry = MCPClientEntry(command: path, disabled: disabled, custom: server.members.contains {
            !["command", "enabled", "disabled"].contains($0.key)
        })
    }

    func editing(_ action: MCPClientAction, path: String) throws -> Data {
        let quoted = try MCPClientConfiguration.quotedPath(path)
        var result = source
        switch action {
        case .enable where server == nil:
            let parent = servers ?? root
            let item = "\"calendar-pro\": {\"command\": \(quoted)}"
            let member = servers == nil ? "\"mcpServers\": {\(item)}" : item
            let start = parent.range.lowerBound + 1
            let end = parent.members.first?.start ?? (parent.range.upperBound - 1)
            var insertion = String(decoding: source[start..<end], as: UTF8.self) + member
            if !parent.members.isEmpty { insertion += "," }
            result.insert(contentsOf: insertion.utf8, at: start)
        case .enable:
            guard let flag = server?["disabled"] ?? server?["enabled"] else { throw MCPClientConfigError.unsupported }
            let value = server?["disabled"] == nil ? "true" : "false"
            result.replaceSubrange(flag.range, with: value.utf8)
        case .migrate:
            throw MCPClientConfigError.unsupported
        case .repair:
            guard let command = server?["command"] else { throw MCPClientConfigError.unsupported }
            result.replaceSubrange(command.range, with: quoted.utf8)
        case .remove:
            guard let members = servers?.members, let index = members.firstIndex(where: { $0.key == "calendar-pro" }) else {
                throw MCPClientConfigError.unsupported
            }
            let lower = index == 0 ? members[index].start : members[index - 1].value.range.upperBound
            let upper = index == 0 && members.count > 1 ? members[1].start : members[index].value.range.upperBound
            result.removeSubrange(lower..<upper)
        }
        return result
    }

    private struct Node {
        let range: Range<Int>
        let isObject: Bool
        let members: [(key: String, start: Int, value: Node)]

        subscript(_ key: String) -> Node? { members.first { $0.key == key }?.value }
    }

    private static func whitespace(_ byte: UInt8) -> Bool {
        byte == 32 || byte == 9 || byte == 10 || byte == 13
    }

    /// Foundation validates syntax first. This cursor only records token boundaries.
    private struct Parser {
        let data: Data
        var offset = 0
        var byte: UInt8? { offset < data.count ? data[offset] : nil }

        mutating func skipSpaces() {
            while let byte, whitespace(byte) { offset += 1 }
        }

        mutating func string() throws -> Range<Int> {
            let start = offset
            guard byte == 34 else { throw MCPClientConfigError.invalid }
            offset += 1
            while let byte {
                offset += 1
                if byte == 34 { return start..<offset }
                if byte == 92 { offset += 1 }
            }
            throw MCPClientConfigError.invalid
        }

        mutating func node(depth: Int) throws -> Node {
            skipSpaces()
            guard depth < 128, let first = byte else { throw MCPClientConfigError.invalid }
            let start = offset
            var members: [(String, Int, Node)] = []
            if first == 123 || first == 91 { // object or array
                let close: UInt8 = first == 123 ? 125 : 93
                var keys = Set<String>()
                offset += 1
                skipSpaces()
                while byte != close {
                    if first == 123 {
                        let keyRange = try string()
                        let key = try JSONDecoder().decode(String.self, from: data[keyRange])
                        skipSpaces()
                        guard keys.insert(key).inserted, byte == 58 else { throw MCPClientConfigError.invalid }
                        offset += 1
                        members.append((key, keyRange.lowerBound, try node(depth: depth + 1)))
                    } else {
                        _ = try node(depth: depth + 1)
                    }
                    skipSpaces()
                    if byte == close { break }
                    guard byte == 44 else { throw MCPClientConfigError.invalid }
                    offset += 1
                    skipSpaces()
                    guard byte != close else { throw MCPClientConfigError.invalid }
                }
                offset += 1
            } else if first == 34 {
                _ = try string()
            } else {
                while let byte, !whitespace(byte), byte != 44, byte != 125, byte != 93 { offset += 1 }
                guard offset > start else { throw MCPClientConfigError.invalid }
            }
            return Node(range: start..<offset, isObject: first == 123, members: members)
        }
    }
}
