import Foundation
import Network

@MainActor
final class MCPIPCServer {
    private let requestHandler: @MainActor (MCPIPCRequest) async -> MCPIPCResponse
    private let endpointURL: URL
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var buffers: [ObjectIdentifier: Data] = [:]
    private(set) var descriptor: MCPIPCEndpointDescriptor?

    init(
        endpointURL: URL = MCPIPCPaths.endpointURL,
        requestHandler: @escaping @MainActor (MCPIPCRequest) async -> MCPIPCResponse
    ) {
        self.endpointURL = endpointURL
        self.requestHandler = requestHandler
    }

    func start() throws {
        guard listener == nil else { return }

        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host("127.0.0.1"),
            port: .any
        )
        let listener = try NWListener(using: parameters)
        let nonce = UUID().uuidString
        self.listener = listener
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            Task { @MainActor in
                guard let self, let listener else { return }
                switch state {
                case .ready:
                    guard let port = listener.port else { return }
                    let descriptor = MCPIPCEndpointDescriptor(
                        port: port.rawValue,
                        processID: ProcessInfo.processInfo.processIdentifier,
                        nonce: nonce,
                        protocolVersion: 1
                    )
                    self.descriptor = descriptor
                    try? self.publish(descriptor)
                case .failed, .cancelled:
                    self.descriptor = nil
                default:
                    break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                self?.accept(connection)
            }
        }
        listener.start(queue: .main)
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for connection in connections.values {
            connection.cancel()
        }
        connections.removeAll()
        buffers.removeAll()
        descriptor = nil
        try? FileManager.default.removeItem(at: endpointURL)
    }

    private func publish(_ descriptor: MCPIPCEndpointDescriptor) throws {
        let directory = endpointURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let data = try mcpISO8601Encoder().encode(descriptor)
        try data.write(to: endpointURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: endpointURL.path)
    }

    private func accept(_ connection: NWConnection) {
        let identifier = ObjectIdentifier(connection)
        connections[identifier] = connection
        buffers[identifier] = Data()
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            Task { @MainActor in
                guard let self, let connection else { return }
                switch state {
                case .ready:
                    self.receive(on: connection)
                case .failed, .cancelled:
                    self.remove(connection)
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)
    }

    private func remove(_ connection: NWConnection) {
        let identifier = ObjectIdentifier(connection)
        connections.removeValue(forKey: identifier)
        buffers.removeValue(forKey: identifier)
        connection.cancel()
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1_048_576) { [weak self, weak connection] data, _, isComplete, error in
            Task { @MainActor in
                guard let self, let connection else { return }
                if let data, !data.isEmpty {
                    let identifier = ObjectIdentifier(connection)
                    self.buffers[identifier, default: Data()].append(data)
                    await self.processFrames(on: connection)
                }
                if isComplete || error != nil {
                    self.remove(connection)
                } else {
                    self.receive(on: connection)
                }
            }
        }
    }

    private func processFrames(on connection: NWConnection) async {
        let identifier = ObjectIdentifier(connection)
        var buffer = buffers[identifier, default: Data()]
        while let newline = buffer.firstIndex(of: 0x0A) {
            let frame = buffer.prefix(upTo: newline)
            buffer.removeSubrange(...newline)
            guard !frame.isEmpty else { continue }
            let response = await handle(frame)
            send(response, on: connection)
        }
        buffers[identifier] = buffer
    }

    private func handle(_ frame: Data) async -> MCPIPCResponse {
        do {
            let request = try mcpISO8601Decoder().decode(MCPIPCRequest.self, from: frame)
            guard request.protocolVersion == 1 else {
                return MCPIPCResponse(
                    requestID: request.requestID,
                    ok: false,
                    output: nil,
                    error: MCPErrorPayload(code: .internalError, message: "Unsupported IPC protocol version.")
                )
            }
            guard request.nonce == descriptor?.nonce else {
                return MCPIPCResponse(
                    requestID: request.requestID,
                    ok: false,
                    output: nil,
                    error: MCPErrorPayload(code: .internalError, message: "Invalid IPC nonce.")
                )
            }
            return await requestHandler(request)
        } catch {
            return MCPIPCResponse(
                requestID: UUID(),
                ok: false,
                output: nil,
                error: MCPErrorPayload(code: .invalidArguments, message: "Invalid IPC request.")
            )
        }
    }

    private func send(_ response: MCPIPCResponse, on connection: NWConnection) {
        guard let data = try? mcpISO8601Encoder().encode(response) else { return }
        var frame = data
        frame.append(0x0A)
        connection.send(content: frame, completion: .contentProcessed { [weak self, weak connection] error in
            guard let error, let connection else { return }
            Task { @MainActor in
                self?.remove(connection)
                _ = error
            }
        })
    }
}
