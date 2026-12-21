import Foundation
import Network

final class MCPIPCClient: @unchecked Sendable {
    private let endpointURL: URL
    private let queue = DispatchQueue(label: "com.yelog.CalendarPro.mcp-bridge-ipc")

    init(endpointURL: URL = MCPIPCPaths.endpointURL) {
        self.endpointURL = endpointURL
    }

    func call(toolName: String, arguments: [String: MCPJSONValue]?) async throws -> MCPIPCResponse {
        let descriptor = try loadDescriptor()
        let connection = NWConnection(
            host: NWEndpoint.Host("127.0.0.1"),
            port: NWEndpoint.Port(rawValue: descriptor.port)!,
            using: .tcp
        )
        connection.start(queue: queue)
        defer { connection.cancel() }

        try await waitUntilReady(connection)
        let requestID = UUID()
        let request = MCPIPCRequest(
            requestID: requestID,
            protocolVersion: descriptor.protocolVersion,
            nonce: descriptor.nonce,
            method: "tools.call",
            toolName: toolName,
            arguments: arguments
        )
        var frame = try mcpISO8601Encoder().encode(request)
        frame.append(0x0A)
        try await send(frame, over: connection)
        let response = try await receiveResponse(over: connection, requestID: requestID)
        return response
    }

    private func loadDescriptor() throws -> MCPIPCEndpointDescriptor {
        guard FileManager.default.fileExists(atPath: endpointURL.path) else {
            throw MCPBridgeError(code: .appNotRunning, message: "Calendar Pro is not running or MCP is disabled.")
        }
        do {
            return try mcpISO8601Decoder().decode(
                MCPIPCEndpointDescriptor.self,
                from: Data(contentsOf: endpointURL)
            )
        } catch {
            throw MCPBridgeError(code: .appNotRunning, message: "Calendar Pro MCP endpoint is unavailable.")
        }
    }

    private func waitUntilReady(_ connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.stateUpdateHandler = nil
                    continuation.resume()
                case let .failed(error):
                    connection.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                case .cancelled:
                    connection.stateUpdateHandler = nil
                    continuation.resume(throwing: MCPBridgeError(code: .appNotRunning, message: "Calendar Pro disconnected."))
                default:
                    break
                }
            }
        }
    }

    private func send(_ data: Data, over connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }

    private func receiveResponse(
        over connection: NWConnection,
        requestID: UUID
    ) async throws -> MCPIPCResponse {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<MCPIPCResponse, Error>) in
            receiveResponseChunk(
                over: connection,
                requestID: requestID,
                buffer: Data(),
                continuation: continuation
            )
        }
    }

    private func receiveResponseChunk(
        over connection: NWConnection,
        requestID: UUID,
        buffer: Data,
        continuation: CheckedContinuation<MCPIPCResponse, Error>
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1_048_576) { [weak self, weak connection] data, _, isComplete, error in
            guard let self, let connection else {
                continuation.resume(throwing: MCPBridgeError(code: .appNotRunning, message: "Calendar Pro disconnected."))
                return
            }
            if let error {
                continuation.resume(throwing: error)
                return
            }

            var nextBuffer = buffer
            if let data, !data.isEmpty {
                nextBuffer.append(data)
            }
            if let newline = nextBuffer.firstIndex(of: 0x0A) {
                do {
                    let response = try mcpISO8601Decoder().decode(
                        MCPIPCResponse.self,
                        from: nextBuffer.prefix(upTo: newline)
                    )
                    guard response.requestID == requestID else {
                        throw MCPBridgeError(code: .internalError, message: "Mismatched IPC response.")
                    }
                    continuation.resume(returning: response)
                } catch {
                    continuation.resume(throwing: error)
                }
                return
            }

            if isComplete {
                continuation.resume(throwing: MCPBridgeError(code: .internalError, message: "Invalid IPC response."))
                return
            }
            self.receiveResponseChunk(
                over: connection,
                requestID: requestID,
                buffer: nextBuffer,
                continuation: continuation
            )
        }
    }
}

struct MCPBridgeError: Error, Equatable, Sendable {
    let code: MCPErrorCode
    let message: String
}
