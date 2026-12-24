import Combine
import Foundation

@MainActor
final class MCPController: ObservableObject {
    enum Status: Equatable {
        case disabled
        case starting
        case listening(port: UInt16)
        case failed(String)

        var displayText: String {
            switch self {
            case .disabled:
                return L("MCP Service Off")
            case .starting:
                return L("MCP Service Starting")
            case .listening:
                return L("MCP Service Running")
            case let .failed(message):
                return LF("MCP Service Failed %@", message)
            }
        }
    }

    @Published private(set) var status: Status = .disabled

    private let settingsStore: SettingsStore
    private let eventService: EventService
    private let calendarProvider: () -> Calendar
    private var server: MCPIPCServer?

    init(
        settingsStore: SettingsStore,
        eventService: EventService,
        calendarProvider: @escaping () -> Calendar
    ) {
        self.settingsStore = settingsStore
        self.eventService = eventService
        self.calendarProvider = calendarProvider
    }

    func refresh() {
        guard settingsStore.mcpPreferences.isEnabled else {
            stop()
            return
        }
        if server == nil {
            start()
        }
    }

    func stop() {
        server?.stop()
        server = nil
        status = .disabled
    }

    private func start() {
        status = .starting
        let policy = MCPAccessPolicy { [weak settingsStore] in
            settingsStore?.mcpPreferences ?? .default
        }
        let store = MCPEventKitScheduleStore(
            eventService: eventService,
            policy: policy,
            calendarProvider: calendarProvider
        )
        let handler = MCPToolHandler(
            store: store,
            policy: policy,
            calendarProvider: calendarProvider
        )
        let server = MCPIPCServer { request in
            guard request.method == "tools.call", let toolName = request.toolName else {
                return MCPIPCResponse(
                    requestID: request.requestID,
                    ok: false,
                    output: nil,
                    error: MCPErrorPayload(code: .invalidArguments, message: "Unsupported IPC method.")
                )
            }
            let output = await handler.handle(toolName: toolName, arguments: request.arguments)
            return MCPIPCResponse(requestID: request.requestID, ok: true, output: output, error: nil)
        }
        do {
            try server.start()
            self.server = server
            Task { @MainActor [weak self, weak server] in
                try? await Task.sleep(for: .milliseconds(150))
                guard let self, let server else { return }
                if let port = server.descriptor?.port {
                    self.status = .listening(port: port)
                } else if case .starting = self.status {
                    self.status = .failed(L("MCP Port Unavailable"))
                }
            }
        } catch {
            status = .failed(error.localizedDescription)
        }
    }
}
