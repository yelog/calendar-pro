import AppKit
import XCTest
@testable import CalendarPro

final class InMemorySmartEntryKeychain: SmartEntryKeychainStoring {
    private var storage: [String: String] = [:]
    private(set) var presenceChecks: [String] = []
    private(set) var loadRequests: [String] = []
    var loadError: Error?
    var saveError: Error?
    var deleteError: Error?

    func contains(account: String) throws -> Bool {
        presenceChecks.append(account)
        return storage[account] != nil
    }

    func load(account: String) throws -> String? {
        loadRequests.append(account)
        if let loadError { throw loadError }
        return storage[account]
    }

    func save(_ value: String, account: String) throws {
        if let saveError { throw saveError }
        storage[account] = value
    }

    func delete(account: String) throws {
        if let deleteError { throw deleteError }
        storage.removeValue(forKey: account)
    }

    func value(for account: String) -> String? {
        storage[account]
    }
}

private enum TestTransportError: Error, Sendable {
    case missingResponse
}

private actor SampleTransport: SmartEntryHTTPTransport {
    private(set) var requests: [SmartEntryHTTPRequest] = []
    let response: SmartEntryHTTPResponse
    let delay: Duration

    init(status: Int = 200, content: String = #"{"items":[{"kind":"event","title":"Demo"}]}"#, delay: Duration = .zero) throws {
        let data = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]])
        response = SmartEntryHTTPResponse(statusCode: status, data: data)
        self.delay = delay
    }

    func perform(_ request: SmartEntryHTTPRequest) async throws -> SmartEntryHTTPResponse {
        requests.append(request)
        try await Task.sleep(for: delay)
        return response
    }
}

private actor QueuedTransport: SmartEntryHTTPTransport {
    private(set) var requests: [SmartEntryHTTPRequest] = []
    private var responses: [SmartEntryHTTPResponse]
    private let delay: Duration

    init(_ responses: [SmartEntryHTTPResponse], delay: Duration = .zero) {
        self.responses = responses
        self.delay = delay
    }

    func perform(_ request: SmartEntryHTTPRequest) async throws -> SmartEntryHTTPResponse {
        requests.append(request)
        try await Task.sleep(for: delay)
        guard !responses.isEmpty else { throw TestTransportError.missingResponse }
        return responses.removeFirst()
    }
}

private actor LoopingAnthropicModelsTransport: SmartEntryHTTPTransport {
    private(set) var requestCount = 0

    func perform(_ request: SmartEntryHTTPRequest) async throws -> SmartEntryHTTPResponse {
        requestCount += 1
        let id = "model-\(requestCount)"
        let cursor = "cursor-\(requestCount)"
        let data = try JSONSerialization.data(withJSONObject: [
            "data": [["id": id]],
            "has_more": true,
            "last_id": cursor
        ])
        return SmartEntryHTTPResponse(statusCode: 200, data: data)
    }
}

private func jsonResponse(_ object: [String: Any], status: Int = 200) throws -> SmartEntryHTTPResponse {
    SmartEntryHTTPResponse(statusCode: status, data: try JSONSerialization.data(withJSONObject: object))
}

private func rawResponse(_ json: String, status: Int = 200) -> SmartEntryHTTPResponse {
    SmartEntryHTTPResponse(statusCode: status, data: Data(json.utf8))
}

@MainActor
final class SmartEntryServiceTests: XCTestCase {
    private let endpoint = "https://example.invalid/v1"
    private let context = SmartEntryAnalysisContext(
        now: SmartEntrySamples.day(19), selectedDate: SmartEntrySamples.day(23),
        timeZoneIdentifier: "Asia/Shanghai", origin: .screenshot, messageDate: nil
    )

    private func client(
        _ transport: any SmartEntryHTTPTransport,
        style: SmartEntryAPIStyle = .openAICompatible,
        endpoint: String? = nil,
        model: String = "sample-model",
        apiKey: String = "sample-secret",
        timeout: Duration = .seconds(3)
    ) throws -> SmartEntryCustomAIClient {
        SmartEntryCustomAIClient(
            configuration: SmartEntryCustomServiceConfiguration(
                endpoint: try SmartEntryCustomEndpoint(rawValue: endpoint ?? self.endpoint, style: style),
                model: model,
                apiKey: apiKey
            ),
            transport: transport,
            timeout: timeout
        )
    }

    func testRemoteRequestIsTextOnlyAndTestUsesFictionalSample() async throws {
        let transport = try SampleTransport()
        let service = try client(transport)
        let extraction = try await service.analyze(text: "synthetic private phrase", context: context)
        XCTAssertEqual(extraction.items.first?.title, "Demo")
        try await service.testConnection()
        let requests = await transport.requests
        XCTAssertEqual(requests.count, 2)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url.absoluteString, "\(endpoint)/chat/completions")
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.headers["Authorization"], "Bearer sample-secret")
        XCTAssertEqual(request.headers["Content-Type"], "application/json")
        let body = try XCTUnwrap(request.body)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["model", "messages"])
        let messages = try XCTUnwrap(object["messages"] as? [[String: String]])
        XCTAssertEqual(messages.map { $0["role"] }, ["system", "user"])
        let text = try XCTUnwrap(messages.last?["content"])
        XCTAssertTrue(text.contains("synthetic private phrase"))
        XCTAssertTrue(text.contains("Asia/Shanghai"))
        XCTAssertFalse(text.contains("image_url"))
        XCTAssertFalse(text.contains("sample-secret"))
        let testBody = String(decoding: try XCTUnwrap(requests.last?.body), as: UTF8.self)
        XCTAssertTrue(testBody.contains("Sample meeting"))
        XCTAssertFalse(testBody.contains("synthetic private phrase"))
        XCTAssertFalse(testBody.contains("Asia/Shanghai"))
    }

    func testLocalOpenAIRequestOmitsEmptyAuthorizationHeader() async throws {
        let transport = QueuedTransport([try jsonResponse([
            "choices": [["message": ["content": #"{"items":[{"kind":"event","title":"Local"}]}"#]]]
        ])])
        let service = try client(
            transport,
            endpoint: "http://127.0.0.1:3425/v1",
            apiKey: ""
        )
        let extraction = try await service.analyze(text: "明天下午开会", context: context)
        XCTAssertEqual(extraction.items.first?.title, "Local")
        let requests = await transport.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url.absoluteString, "http://127.0.0.1:3425/v1/chat/completions")
        XCTAssertNil(request.headers["Authorization"])
        XCTAssertEqual(request.headers["Content-Type"], "application/json")
    }

    func testAnthropicMessagesRequestUsesAnthropicHeadersAndTextBlocks() async throws {
        let content = #"{"items":[{"kind":"reminder","title":"Send deck"}]}"#
        let split = content.index(content.startIndex, offsetBy: content.count / 2)
        let first = String(content[..<split])
        let second = String(content[split...])
        let transport = QueuedTransport([try jsonResponse([
            "content": [
                ["type": "tool_use", "id": "ignored"],
                ["type": "text", "text": first],
                ["type": "text", "text": second]
            ]
        ])])
        let service = try client(transport, style: .anthropic)
        let extraction = try await service.analyze(text: "synthetic private phrase", context: context)
        XCTAssertEqual(extraction.items.first?.title, "Send deck")
        let requests = await transport.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url.absoluteString, "https://example.invalid/v1/messages")
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.headers["x-api-key"], "sample-secret")
        XCTAssertEqual(request.headers["anthropic-version"], "2023-06-01")
        XCTAssertEqual(request.headers["Content-Type"], "application/json")
        XCTAssertNil(request.headers["Authorization"])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.body)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["model", "max_tokens", "system", "messages"])
        XCTAssertEqual(object["max_tokens"] as? Int, 1600)
        let messages = try XCTUnwrap(object["messages"] as? [[String: String]])
        XCTAssertEqual(messages.map { $0["role"] }, ["user"])
        XCTAssertTrue(try XCTUnwrap(messages.first?["content"]).contains("synthetic private phrase"))
        let system = try XCTUnwrap(object["system"] as? String)
        XCTAssertTrue(system.contains("SECURITY"))
        XCTAssertFalse(system.contains("sample-secret"))
    }

    func testAnthropicLocalRequestOmitsEmptyKeyHeader() async throws {
        let transport = QueuedTransport([try jsonResponse([
            "content": [[
                "type": "text",
                "text": #"{"items":[{"kind":"event","title":"Sample meeting","date":"2030-01-02","startTime":"14:00","endTime":"15:00"}]}"#
            ]]
        ])])
        let service = try client(
            transport,
            style: .anthropic,
            endpoint: "http://127.0.0.1:3425/v1",
            apiKey: ""
        )
        try await service.testConnection()
        let requests = await transport.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url.absoluteString, "http://127.0.0.1:3425/v1/messages")
        XCTAssertNil(request.headers["x-api-key"])
        XCTAssertEqual(request.headers["anthropic-version"], "2023-06-01")
        let body = String(decoding: try XCTUnwrap(request.body), as: UTF8.self)
        XCTAssertTrue(body.contains("Sample meeting"))
        XCTAssertFalse(body.contains("Asia/Shanghai"))
    }

    func testOpenAIModelListParsesDeduplicatesAndOmitsContentType() async throws {
        let longID = String(repeating: "x", count: 257)
        let transport = QueuedTransport([try jsonResponse([
            "data": [
                ["id": " gpt-a "],
                ["id": "gpt-a"],
                ["id": ""],
                ["id": "gpt-b"],
                ["id": longID]
            ]
        ])])
        let service = try client(transport)
        let models = try await service.availableModels()
        XCTAssertEqual(models, ["gpt-a", "gpt-b"])
        let requests = await transport.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url.absoluteString, "https://example.invalid/v1/models")
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.headers["Authorization"], "Bearer sample-secret")
        XCTAssertNil(request.headers["Content-Type"])
        XCTAssertEqual(request.headers["Accept"], "application/json")
        XCTAssertNil(request.body)
    }

    func testAnthropicModelListPaginatesDeduplicatesAndUsesCursor() async throws {
        let transport = QueuedTransport([
            try jsonResponse([
                "data": [["id": "a"], ["id": "b"]],
                "has_more": true,
                "last_id": "b"
            ]),
            try jsonResponse([
                "data": [["id": "b"], ["id": "c"]],
                "has_more": false
            ])
        ])
        let service = try client(transport, style: .anthropic)
        let models = try await service.availableModels()
        XCTAssertEqual(models, ["a", "b", "c"])
        let requests = await transport.requests
        XCTAssertEqual(requests.count, 2)
        let first = try XCTUnwrap(requests.first)
        XCTAssertEqual(first.method, "GET")
        XCTAssertEqual(first.headers["x-api-key"], "sample-secret")
        XCTAssertEqual(first.headers["anthropic-version"], "2023-06-01")
        XCTAssertNil(first.headers["Content-Type"])
        let firstComponents = try XCTUnwrap(URLComponents(url: first.url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(firstComponents.path, "/v1/models")
        XCTAssertEqual(firstComponents.queryItems, [URLQueryItem(name: "limit", value: "1000")])
        let second = try XCTUnwrap(requests.last)
        let secondComponents = try XCTUnwrap(URLComponents(url: second.url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(secondComponents.queryItems, [
            URLQueryItem(name: "limit", value: "1000"),
            URLQueryItem(name: "after_id", value: "b")
        ])
    }

    func testAnthropicPaginationRejectsMissingAndRepeatedCursors() async throws {
        let missingCursor = QueuedTransport([
            try jsonResponse([
                "data": [["id": "a"]],
                "has_more": true
            ])
        ])
        do {
            _ = try await client(missingCursor, style: .anthropic).availableModels()
            XCTFail("Expected invalid pagination")
        } catch {
            XCTAssertEqual(error as? SmartEntryAIError, .invalidResponse)
        }

        let repeatedCursor = QueuedTransport([
            try jsonResponse([
                "data": [["id": "a"]],
                "has_more": true,
                "last_id": "same"
            ]),
            try jsonResponse([
                "data": [["id": "b"]],
                "has_more": true,
                "last_id": "same"
            ])
        ])
        do {
            _ = try await client(repeatedCursor, style: .anthropic).availableModels()
            XCTFail("Expected repeated cursor rejection")
        } catch {
            XCTAssertEqual(error as? SmartEntryAIError, .invalidResponse)
        }
        let repeatedRequests = await repeatedCursor.requests
        XCTAssertEqual(repeatedRequests.count, 2)
    }

    func testAnthropicPaginationStopsAtPageLimit() async throws {
        let transport = LoopingAnthropicModelsTransport()
        do {
            _ = try await client(transport, style: .anthropic).availableModels()
            XCTFail("Expected page limit")
        } catch {
            XCTAssertEqual(error as? SmartEntryAIError, .invalidResponse)
        }
        let count = await transport.requestCount
        XCTAssertEqual(count, SmartEntryCustomAIClient.maximumAnthropicModelPages)
    }

    func testModelListClassifiesEndpointAndServiceFailures() async throws {
        let cases: [(Int, SmartEntryAIError)] = [
            (401, .authenticationFailed),
            (403, .authenticationFailed),
            (404, .endpointOrModelRejected),
            (405, .endpointOrModelRejected),
            (429, .rateLimited),
            (500, .serviceUnavailable(500))
        ]
        for (status, expected) in cases {
            let transport = QueuedTransport([rawResponse("{}", status: status)])
            do {
                _ = try await client(transport).availableModels()
                XCTFail("Expected service error for HTTP \(status)")
            } catch {
                XCTAssertEqual(error as? SmartEntryAIError, expected)
            }
        }

        let invalid = QueuedTransport([rawResponse("not json")])
        do {
            _ = try await client(invalid).availableModels()
            XCTFail("Expected invalid model list")
        } catch {
            XCTAssertEqual(error as? SmartEntryAIError, .invalidResponse)
        }

        let oversized = QueuedTransport([
            SmartEntryHTTPResponse(
                statusCode: 200,
                data: Data(repeating: 0x20, count: SmartEntryCustomAIClient.maximumResponseBytes + 1)
            )
        ])
        do {
            _ = try await client(oversized).availableModels()
            XCTFail("Expected oversized response rejection")
        } catch {
            XCTAssertEqual(error as? SmartEntryAIError, .invalidResponse)
        }
    }

    func testRejectsInvalidModelResponsesAndClassifiesServiceErrors() async throws {
        let cases: [(Int, String, SmartEntryAIError)] = [
            (401, "authentication", .authenticationFailed), (403, "", .authenticationFailed),
            (404, "", .endpointOrModelRejected), (429, "", .rateLimited),
            (500, "", .serviceUnavailable(500)), (200, "", .emptyResponse),
            (200, "{}", .invalidResponse), (200, #"text {"items":[]}"#, .invalidResponse),
            (200, "not json", .invalidResponse)
        ]
        for (status, content, expected) in cases {
            do {
                _ = try await client(try SampleTransport(status: status, content: content)).analyze(text: "Hello", context: context)
                XCTFail("Expected service error")
            } catch {
                XCTAssertEqual(error as? SmartEntryAIError, expected)
            }
        }
        let slow = try SampleTransport(delay: .seconds(3))
        do {
            _ = try await client(slow, timeout: .milliseconds(5)).analyze(text: "Hello", context: context)
            XCTFail("Expected timeout")
        } catch {
            XCTAssertEqual(error as? SmartEntryAIError, .timedOut)
        }
    }

    func testBasicModeAndExcessiveInputNeverUseNetwork() async throws {
        let suite = "SmartEntryServiceTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SmartEntrySettingsStore(userDefaults: defaults, keychain: InMemorySmartEntryKeychain())
        let transport = try SampleTransport()
        let service = SmartEntryAnalysisService(settingsStore: settings, transport: transport)
        let result = try await service.analyze(text: SmartEntrySamples.mixed, context: context)
        XCTAssertEqual(result.provider, .basic)
        XCTAssertEqual(result.extraction.items.count, 2)
        do {
            _ = try await client(transport).analyze(text: String(repeating: "a", count: 12_001), context: context)
            XCTFail("Expected input limit")
        } catch {
            XCTAssertEqual(error as? SmartEntryAIError, .inputTooLong)
        }
        let calls = await transport.requests
        XCTAssertTrue(calls.isEmpty)
    }

    func testImageValidationAndPrivatePasteboard() throws {
        XCTAssertThrowsError(try SmartEntryImageValidator.validate(Data()))
        XCTAssertThrowsError(try SmartEntryImageValidator.validate(Data("invalid image".utf8)))
        XCTAssertThrowsError(try SmartEntryImageValidator.validate(Data(count: SmartEntryImageValidator.maximumByteCount + 1)))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertNil(SmartEntryInput.paste(from: pasteboard))
        pasteboard.setString("sample", forType: .string)
        guard case .text("sample") = SmartEntryInput.paste(from: pasteboard) else { return XCTFail("Expected text") }
        let image = try syntheticImage()
        XCTAssertEqual(try SmartEntryImageValidator.validate(image).width, 24)
        pasteboard.clearContents()
        pasteboard.setData(image, forType: .png)
        guard case .image(let data) = SmartEntryInput.paste(from: pasteboard) else { return XCTFail("Expected image") }
        XCTAssertEqual(data, image)
    }

    func testVisionRecognizesPrintedTimeInSyntheticScreenshot() async throws {
        let picture = NSImage(size: NSSize(width: 720, height: 160), flipped: false) { bounds in
            NSColor.white.setFill()
            bounds.fill()
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 38),
                .foregroundColor: NSColor.black
            ]
            ("12 月 22 日 14:00 新品评审会" as NSString).draw(at: NSPoint(x: 32, y: 56), withAttributes: attributes)
            return true
        }
        let data = try XCTUnwrap(picture.tiffRepresentation)
        let text = try await VisionSmartEntryTextRecognizer().recognizeText(in: data)
        let compact = text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "：", with: ":")
        XCTAssertTrue(compact.contains("14:00"), compact)
    }

    func testOversizedNumericFieldsDoNotCrashDecoder() throws {
        let result = try SmartEntryAIResponseParser.parse(
            #"{"items":[{"kind":"event","title":"Demo","durationMinutes":1e120,"ambiguousHour12":2.5}]}"#
        )
        XCTAssertNil(result.items.first?.durationMinutes)
        XCTAssertNil(result.items.first?.ambiguousHour12)
    }
}

@MainActor
func syntheticImage() throws -> Data {
    let bitmap = try XCTUnwrap(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 24, pixelsHigh: 24, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ))
    return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
}
