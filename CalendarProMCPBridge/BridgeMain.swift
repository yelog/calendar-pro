import Foundation
import Logging
import MCP

@main
struct CalendarProMCPBridge {
    static func main() async throws {
        let ipcClient = MCPIPCClient()
        let server = Server(
            name: "calendar-pro",
            version: "0.3.5",
            title: "Calendar Pro",
            instructions: "Query sources before using IDs. Mutating tools require controlled writes and version checks in Calendar Pro settings.",
            capabilities: .init(tools: .init(listChanged: false)),
            configuration: .default
        )

        await server.withMethodHandler(ListTools.self) { _ in
            let tools = try MCPToolCatalog.definitions.map { definition in
                MCP.Tool(
                    name: definition.name,
                    title: definition.title,
                    description: definition.description,
                    inputSchema: try MCP.Value(definition.inputSchema),
                    annotations: .init(
                        title: definition.title,
                        readOnlyHint: definition.readOnly,
                        destructiveHint: definition.destructive,
                        idempotentHint: definition.idempotent,
                        openWorldHint: false
                    )
                )
            }
            return ListTools.Result(tools: tools)
        }

        await server.withMethodHandler(CallTool.self) { params in
            let arguments = try params.arguments.map { values in
                let data = try JSONEncoder().encode(values)
                return try JSONDecoder().decode([String: MCPJSONValue].self, from: data)
            }
            do {
                let response = try await ipcClient.call(toolName: params.name, arguments: arguments)
                if let error = response.error {
                    return try makeToolResult(
                        text: "\(error.code.rawValue): \(error.message)",
                        structuredContent: response.output?.structuredContent,
                        isError: true
                    )
                }
                guard let output = response.output else {
                    return try makeToolResult(
                    text: "internal_error: Calendar Pro returned an empty response.",
                        structuredContent: nil,
                        isError: true
                    )
                }
                return try makeToolResult(
                    text: output.text,
                    structuredContent: output.structuredContent,
                    isError: output.isError
                )
            } catch let error as MCPBridgeError {
                return try makeToolResult(
                    text: "\(error.code.rawValue): \(error.message)",
                    structuredContent: .object([
                        "error": .object([
                            "code": .string(error.code.rawValue),
                            "message": .string(error.message)
                        ])
                    ]),
                    isError: true
                )
            } catch {
                return try makeToolResult(
                    text: "internal_error: \(error.localizedDescription)",
                    structuredContent: nil,
                    isError: true
                )
            }
        }

        try await server.start(transport: CompatibleStdioTransport())
        await server.waitUntilCompleted()
    }

    private static func makeToolResult(
        text: String,
        structuredContent: MCPJSONValue?,
        isError: Bool
    ) throws -> CallTool.Result {
        let value = try structuredContent.map { try MCP.Value($0) }
        return CallTool.Result(
            content: [.text(text: text, annotations: nil, _meta: nil)],
            structuredContent: value,
            isError: isError
        )
    }
}

/// SDK 0.12.1 decodes experimental capabilities as [String: String] before any
/// initialize hook runs. Keep its STDIO framing and adapt only Codex's object flag.
private actor CompatibleStdioTransport: Transport {
    private let stdio = StdioTransport()
    nonisolated var logger: Logger { stdio.logger }

    func connect() async throws { try await stdio.connect() }
    func disconnect() async { await stdio.disconnect() }
    func send(_ data: Data) async throws { try await stdio.send(data) }

    func receive() -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await data in await stdio.receive() {
                        if case .terminated = continuation.yield(Self.adaptInitialize(data)) { break }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func adaptInitialize(_ data: Data) -> Data {
        guard data.range(of: Data("experimental".utf8)) != nil,
              var request = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              request["method"] as? String == "initialize",
              var params = request["params"] as? [String: Any],
              var capabilities = params["capabilities"] as? [String: Any],
              var experimental = capabilities["experimental"] as? [String: Any],
              experimental["codex/auth-change"] is [String: Any] else { return data }
        experimental.removeValue(forKey: "codex/auth-change")
        capabilities["experimental"] = experimental.isEmpty ? nil : experimental
        params["capabilities"] = capabilities
        request["params"] = params
        return (try? JSONSerialization.data(withJSONObject: request)) ?? data
    }
}
