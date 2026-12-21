import Foundation

enum MCPIPCPaths {
    static var directoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("CalendarPro", isDirectory: true)
            .appendingPathComponent("mcp", isDirectory: true)
    }

    static var endpointURL: URL {
        directoryURL.appendingPathComponent("endpoint.json")
    }
}

func mcpISO8601Encoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return encoder
}

func mcpISO8601Decoder() -> JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
}
