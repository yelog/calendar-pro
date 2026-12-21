import Foundation
import Network
import XCTest
@testable import CalendarPro

@MainActor
final class MCPIPCServerTests: XCTestCase {
    func testServerRejectsInvalidNonceBeforeCallingHandler() async throws {
        let endpointURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("CalendarPro-MCPIPC-\(UUID().uuidString)")
            .appendingPathExtension("json")
        var handlerCallCount = 0
        let server = MCPIPCServer(endpointURL: endpointURL) { request in
            handlerCallCount += 1
            return MCPIPCResponse(
                requestID: request.requestID,
                ok: true,
                output: MCPToolOutput.failure(code: .internalError, message: "handler should not run"),
                error: nil
            )
        }
        defer { server.stop() }

        try server.start()
        let descriptor = try await waitForDescriptor(server)
        let connection = NWConnection(
            host: NWEndpoint.Host("127.0.0.1"),
            port: NWEndpoint.Port(rawValue: descriptor.port)!,
            using: .tcp
        )
        connection.start(queue: .main)
        defer { connection.cancel() }
        try await waitUntilReady(connection)

        let request = MCPIPCRequest(
            requestID: UUID(),
            protocolVersion: descriptor.protocolVersion,
            nonce: "wrong-nonce",
            method: "tools.call",
            toolName: "get_today_schedule",
            arguments: nil
        )
        var frame = try mcpISO8601Encoder().encode(request)
        frame.append(0x0A)
        try await send(frame, over: connection)

        let response = try await receiveResponse(over: connection)
        XCTAssertEqual(response.requestID, request.requestID)
        XCTAssertFalse(response.ok)
        XCTAssertEqual(response.error?.code, .internalError)
        XCTAssertEqual(handlerCallCount, 0)
    }

    private func waitForDescriptor(_ server: MCPIPCServer) async throws -> MCPIPCEndpointDescriptor {
        for _ in 0..<100 {
            if let descriptor = server.descriptor {
                return descriptor
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw NSError(domain: "MCPIPCServerTests", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "MCP IPC server did not publish an endpoint."
        ])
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
                    continuation.resume(throwing: NSError(domain: "MCPIPCServerTests", code: 2))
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

    private func receiveResponse(over connection: NWConnection) async throws -> MCPIPCResponse {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<MCPIPCResponse, Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1_048_576) { data, _, _, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let data, let newline = data.firstIndex(of: 0x0A) else {
                    continuation.resume(throwing: NSError(domain: "MCPIPCServerTests", code: 3))
                    return
                }
                do {
                    continuation.resume(returning: try mcpISO8601Decoder().decode(
                        MCPIPCResponse.self,
                        from: data.prefix(upTo: newline)
                    ))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
