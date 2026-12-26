import XCTest
@testable import CalendarPro

private struct SampleKeychainError: Error {}

private enum SettingsTransportError: Error, Sendable {
    case missingResponse
}

private actor ScriptedTransport: SmartEntryHTTPTransport {
    private(set) var requests: [SmartEntryHTTPRequest] = []
    private var responses: [SmartEntryHTTPResponse]
    private let delay: Duration

    init(_ responses: [SmartEntryHTTPResponse] = [], delay: Duration = .zero) {
        self.responses = responses
        self.delay = delay
    }

    func perform(_ request: SmartEntryHTTPRequest) async throws -> SmartEntryHTTPResponse {
        requests.append(request)
        try await Task.sleep(for: delay)
        guard !responses.isEmpty else { throw SettingsTransportError.missingResponse }
        return responses.removeFirst()
    }
}

private func settingsJSONResponse(_ object: [String: Any], status: Int = 200) throws -> SmartEntryHTTPResponse {
    SmartEntryHTTPResponse(statusCode: status, data: try JSONSerialization.data(withJSONObject: object))
}

private func settingsOpenAIDraftResponse() throws -> SmartEntryHTTPResponse {
    try settingsJSONResponse([
        "choices": [["message": ["content": #"{"items":[{"kind":"event","title":"Demo"}]}"#]]]
    ])
}

@MainActor
private func waitUntil(
    timeout: Duration = .seconds(2),
    file: StaticString = #filePath,
    line: UInt = #line,
    _ predicate: @escaping @MainActor () -> Bool
) async {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !predicate() {
        if clock.now >= deadline {
            XCTFail("Timed out waiting for state change", file: file, line: line)
            return
        }
        try? await Task.sleep(for: .milliseconds(10))
    }
}

@MainActor
final class SmartEntrySettingsTests: XCTestCase {
    private func assertEndpointError(
        _ rawValue: String,
        style: SmartEntryAPIStyle = .openAICompatible,
        equals expected: SmartEntryEndpointError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        do {
            _ = try SmartEntryCustomEndpoint(rawValue: rawValue, style: style)
            XCTFail("Expected endpoint error for \(rawValue)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? SmartEntryEndpointError, expected, file: file, line: line)
        }
    }

    func testEndpointNormalizesPrefixesAndBuildsProtocolURLs() throws {
        let local = try SmartEntryCustomEndpoint(rawValue: "http://127.0.0.1:3425/v1/")
        XCTAssertEqual(local.prefix, "http://127.0.0.1:3425/v1")
        XCTAssertEqual(local.origin, "http://127.0.0.1:3425")
        XCTAssertEqual(local.host, "127.0.0.1")
        XCTAssertTrue(local.isLoopback)
        XCTAssertTrue(local.usesHTTP)
        XCTAssertEqual(local.generationURL.absoluteString, "http://127.0.0.1:3425/v1/chat/completions")
        XCTAssertEqual(local.modelsURL.absoluteString, "http://127.0.0.1:3425/v1/models")
        XCTAssertEqual(local.credentialScope, "openai|http://127.0.0.1:3425/v1")

        let completeEndpoint = try SmartEntryCustomEndpoint(
            rawValue: "http://127.0.0.1:3425/v1/chat/completions"
        )
        XCTAssertEqual(completeEndpoint.prefix, local.prefix)
        XCTAssertEqual(completeEndpoint.credentialScope, local.credentialScope)

        let root = try SmartEntryCustomEndpoint(rawValue: "https://api.example.com")
        XCTAssertEqual(root.prefix, "https://api.example.com/v1")
        XCTAssertEqual(root.generationURL.absoluteString, "https://api.example.com/v1/chat/completions")
        XCTAssertEqual(root.modelsURL.absoluteString, "https://api.example.com/v1/models")
        XCTAssertFalse(root.usesHTTP)

        let explicitDefaultPort = try SmartEntryCustomEndpoint(rawValue: "https://api.example.com:443/v1/")
        XCTAssertEqual(explicitDefaultPort.prefix, "https://api.example.com/v1")
        XCTAssertEqual(explicitDefaultPort.origin, "https://api.example.com")

        let gateway = try SmartEntryCustomEndpoint(rawValue: "https://gw.example.com/proxy/openai")
        XCTAssertEqual(gateway.prefix, "https://gw.example.com/proxy/openai")
        XCTAssertEqual(gateway.generationURL.absoluteString, "https://gw.example.com/proxy/openai/chat/completions")
        let anthropicGateway = try SmartEntryCustomEndpoint(
            rawValue: "https://gw.example.com/proxy/anthropic/messages",
            style: .anthropic
        )
        XCTAssertEqual(anthropicGateway.prefix, "https://gw.example.com/proxy/anthropic")
        XCTAssertEqual(anthropicGateway.generationURL.absoluteString, "https://gw.example.com/proxy/anthropic/messages")
        XCTAssertEqual(anthropicGateway.modelsURL.absoluteString, "https://gw.example.com/proxy/anthropic/models")
        XCTAssertEqual(anthropicGateway.credentialScope, "anthropic|https://gw.example.com/proxy/anthropic")

        let modelsEndpoint = try SmartEntryCustomEndpoint(rawValue: "https://api.example.com/v1/models")
        XCTAssertEqual(modelsEndpoint.prefix, "https://api.example.com/v1")

        let localhost = try SmartEntryCustomEndpoint(rawValue: "http://localhost:3425")
        XCTAssertEqual(localhost.prefix, "http://localhost:3425/v1")
        XCTAssertTrue(localhost.isLoopback)

        let ipv6 = try SmartEntryCustomEndpoint(rawValue: "http://[::1]:3425/v1")
        XCTAssertEqual(ipv6.prefix, "http://[::1]:3425/v1")
        XCTAssertEqual(ipv6.generationURL.absoluteString, "http://[::1]:3425/v1/chat/completions")
        XCTAssertTrue(ipv6.isLoopback)
    }

    func testEndpointRejectsUnsafeOrMismatchedAddresses() {
        assertEndpointError("", equals: .emptyAddress)
        assertEndpointError("   ", equals: .emptyAddress)

        for value in [
            "example.com/v1",
            "ftp://example.com/v1",
            "https://",
            "https://example.com:0/v1",
            "https://example.com:65536/v1",
            "https://example.com:/v1",
            "https://example.com:abc/v1",
            "https://example.com\\v1",
            "https://example.com/v1 with space"
        ] {
            assertEndpointError(value, equals: .invalidAddress)
        }

        assertEndpointError("http://api.example.com/v1", equals: .insecureRemoteAddress)
        assertEndpointError("http://127.0.0.1.evil.example/v1", equals: .insecureRemoteAddress)
        assertEndpointError("http://169.254.169.254/v1", equals: .insecureRemoteAddress)
        assertEndpointError("http://[::2]/v1", equals: .insecureRemoteAddress)

        for value in [
            "https://user:password@example.com/v1",
            "https://user@example.com/v1",
            "https://example.com/v1?key=value",
            "https://example.com/v1?"
        ] {
            assertEndpointError(value, equals: .credentialsOrQueryNotAllowed)
        }
        assertEndpointError("https://example.com/v1#fragment", equals: .credentialsOrQueryNotAllowed)

        assertEndpointError(
            "https://example.com/v1/messages",
            style: .openAICompatible,
            equals: .apiFormatMismatch
        )
        assertEndpointError(
            "https://example.com/v1/chat/completions",
            style: .anthropic,
            equals: .apiFormatMismatch
        )
        assertEndpointError(
            "https://example.com/v1/responses",
            equals: .unsupportedEndpointFormat
        )
    }

    func testSessionKeepsInvalidDraftAcrossPagesWithoutReplacingSavedService() throws {
        let suite = "SmartEntrySettingsTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SmartEntrySettingsStore(userDefaults: defaults, keychain: InMemorySmartEntryKeychain())
        try store.saveCustomConfiguration(
            SmartEntryCustomAIDraft(endpoint: "http://localhost:3425/v1", model: "current")
        )
        store.setProvider(.customAI)
        let session = SmartEntrySettingsSession(store: store)
        XCTAssertFalse(session.hasDraft)

        session.model.setEndpoint("https://")
        session.model.setModel("pending")
        XCTAssertTrue(session.hasDraft)
        XCTAssertFalse(session.model.canSaveConfiguration)
        session.tryLeave { store.setProvider(.basic) }
        XCTAssertEqual(store.provider, .basic)
        XCTAssertEqual(session.model.draft.endpoint, "https://")
        XCTAssertEqual(session.model.draft.model, "pending")
        XCTAssertTrue(session.hasDraft)
        XCTAssertEqual(store.customEndpoint, "http://localhost:3425/v1")
        XCTAssertEqual(store.customModel, "current")
        XCTAssertFalse(SmartEntrySettingsSession(store: store).hasDraft)

        session.model.setEndpoint(store.customEndpoint)
        session.model.setModel(store.customModel)
        XCTAssertFalse(session.hasDraft)
    }

    func testSessionPreventsLeavingWithAnUnconfirmedKeyEvenIfSavingFails() throws {
        let suite = "SmartEntrySettingsTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keychain = InMemorySmartEntryKeychain()
        let store = SmartEntrySettingsStore(userDefaults: defaults, keychain: keychain)
        let session = SmartEntrySettingsSession(store: store)
        session.model.setAPIKey("draft-key")
        XCTAssertTrue(session.hasDraft)
        XCTAssertFalse(session.model.canSaveConfiguration)
        session.model.setEndpoint("https://service.example/v1")
        session.model.setModel("sample")
        keychain.saveError = SampleKeychainError()
        session.model.saveConfiguration()
        XCTAssertTrue(session.hasDraft)
        XCTAssertEqual(session.model.result?.kind, .error)
        XCTAssertEqual(store.customEndpoint, "")

        // No window is available to grant consent in this test.
        var left = false
        session.tryLeave { left = true }
        XCTAssertFalse(left)
        keychain.saveError = nil
        session.model.saveConfiguration()
        XCTAssertFalse(session.hasDraft)
        XCTAssertTrue(session.model.draft.apiKey.isEmpty)
        session.tryLeave { left = true }
        XCTAssertTrue(left)
        XCTAssertEqual(store.customModel, "sample")
    }

    func testDraftCredentialsStayUnsavedAndAreIsolatedByStyleAndPrefix() throws {
        let suite = "SmartEntrySettingsTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keychain = InMemorySmartEntryKeychain()
        let settings = SmartEntrySettingsStore(userDefaults: defaults, keychain: keychain)
        settings.setProvider(.customAI)

        let localPrefix = "http://127.0.0.1:3425/v1"
        let draft = SmartEntryCustomAIDraft(
            style: .openAICompatible,
            endpoint: localPrefix,
            model: " group/smart-split ",
            apiKey: " draft-secret "
        )
        let tested = try settings.serviceConfiguration(for: draft)
        XCTAssertEqual(tested.model, "group/smart-split")
        XCTAssertEqual(tested.apiKey, "draft-secret")
        XCTAssertEqual(settings.customEndpoint, "")
        XCTAssertNil(defaults.string(forKey: "smartEntryCustomEndpoint"))
        XCTAssertNil(keychain.value(for: "openai|\(localPrefix)"))

        let saved = try settings.saveCustomConfiguration(draft)
        XCTAssertEqual(saved.model, "group/smart-split")
        XCTAssertEqual(settings.customAPIStyle, .openAICompatible)
        XCTAssertEqual(settings.customEndpoint, localPrefix)
        XCTAssertEqual(settings.customModel, "group/smart-split")
        XCTAssertEqual(keychain.value(for: "openai|\(localPrefix)"), "draft-secret")
        XCTAssertFalse(defaults.dictionaryRepresentation().values.contains {
            ($0 as? String)?.contains("draft-secret") == true
        })

        let restored = SmartEntrySettingsStore(userDefaults: defaults, keychain: keychain)
        XCTAssertEqual(try restored.customServiceConfiguration().apiKey, "draft-secret")
        XCTAssertEqual(try restored.customServiceConfiguration().model, "group/smart-split")

        let anthropicDraft = SmartEntryCustomAIDraft(
            style: .anthropic,
            endpoint: localPrefix,
            model: "claude-sample",
            apiKey: "anthropic-secret"
        )
        try restored.saveCustomConfiguration(anthropicDraft)
        XCTAssertEqual(try restored.apiKey(for: localPrefix, style: .openAICompatible), "draft-secret")
        XCTAssertEqual(try restored.apiKey(for: localPrefix, style: .anthropic), "anthropic-secret")

        let differentPath = try SmartEntryCustomEndpoint(
            rawValue: "http://127.0.0.1:3425/v2",
            style: .openAICompatible
        )
        XCTAssertFalse(restored.hasAPIKey(for: differentPath))

        let remotePrefix = "https://api.example.com/v1"
        try restored.saveCustomConfiguration(SmartEntryCustomAIDraft(
            style: .openAICompatible,
            endpoint: remotePrefix,
            model: "remote-model",
            apiKey: "remote-secret"
        ))
        let remoteAnthropic = try SmartEntryCustomEndpoint(rawValue: remotePrefix, style: .anthropic)
        XCTAssertFalse(restored.hasAPIKey(for: remoteAnthropic))
        XCTAssertThrowsError(try restored.serviceConfiguration(for: SmartEntryCustomAIDraft(
            style: .anthropic,
            endpoint: remotePrefix,
            model: "remote-model"
        ))) { error in
            XCTAssertEqual(error as? SmartEntryAIError, .missingAPIKey)
        }
        let remoteOpenAI = try SmartEntryCustomEndpoint(rawValue: remotePrefix, style: .openAICompatible)
        try restored.removeAPIKey(for: remoteOpenAI)
        XCTAssertFalse(restored.hasAPIKey(for: remoteOpenAI))
        XCTAssertEqual(try restored.apiKey(for: localPrefix, style: .openAICompatible), "draft-secret")
    }

    func testSettingsChecksSavedKeyWithoutReadingItsContents() throws {
        let suite = "SmartEntryKeyPresence-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let endpoint = try SmartEntryCustomEndpoint(rawValue: "https://example.com/v1")
        defaults.set(SmartEntryProvider.customAI.rawValue, forKey: "smartEntryProvider")
        defaults.set(endpoint.style.rawValue, forKey: "smartEntryCustomAPIStyle")
        defaults.set(endpoint.prefix, forKey: "smartEntryCustomEndpoint")
        defaults.set("test-model", forKey: "smartEntryCustomModel")

        let keychain = InMemorySmartEntryKeychain()
        try keychain.save("saved-key", account: endpoint.credentialScope)
        keychain.loadError = SampleKeychainError()
        let store = SmartEntrySettingsStore(userDefaults: defaults, keychain: keychain)
        let model = SmartEntryCustomAISettingsModel(store: store)

        model.reloadFromStore()
        XCTAssertTrue(model.hasStoredKey)
        XCTAssertTrue(model.canContactService)
        XCTAssertTrue(model.canTestConnection)
        model.setModel("different-model")
        XCTAssertTrue(model.canSaveConfiguration)
        XCTAssertTrue(store.isCustomServiceConfigured)
        XCTAssertEqual(keychain.presenceChecks, [endpoint.credentialScope])
        XCTAssertTrue(keychain.loadRequests.isEmpty)

        XCTAssertThrowsError(try store.serviceCredentials(for: model.draft)) { error in
            XCTAssertTrue(error is SampleKeychainError)
        }
        XCTAssertTrue(model.hasStoredKey)
        XCTAssertTrue(model.canContactService)
        XCTAssertEqual(keychain.loadRequests, [endpoint.credentialScope])

        try store.removeAPIKey(for: endpoint)
        XCTAssertFalse(model.hasStoredKey)
        XCTAssertEqual(keychain.presenceChecks, [endpoint.credentialScope])
        model.setAPIKey("replacement-key")
        model.saveConfiguration()
        XCTAssertTrue(model.hasStoredKey)
        XCTAssertEqual(keychain.presenceChecks, [endpoint.credentialScope])
        XCTAssertEqual(keychain.loadRequests, [endpoint.credentialScope])

        try keychain.delete(account: endpoint.credentialScope)
        model.reloadFromStore()
        XCTAssertFalse(model.hasStoredKey)
        XCTAssertFalse(model.canContactService)
        XCTAssertEqual(keychain.presenceChecks, [endpoint.credentialScope, endpoint.credentialScope])
    }

    func testLoopbackAllowsNoKeyWhileRemoteSaveRequiresOne() throws {
        let suite = "SmartEntrySettingsTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keychain = InMemorySmartEntryKeychain()
        let settings = SmartEntrySettingsStore(userDefaults: defaults, keychain: keychain)
        XCTAssertFalse(settings.isCustomServiceConfigured)

        let localDraft = SmartEntryCustomAIDraft(
            style: .openAICompatible,
            endpoint: "http://localhost:3425/v1",
            model: "local-model"
        )
        let localConfiguration = try settings.saveCustomConfiguration(localDraft)
        XCTAssertEqual(localConfiguration.apiKey, "")
        XCTAssertEqual(settings.customEndpoint, "http://localhost:3425/v1")
        XCTAssertTrue(settings.isCustomServiceConfigured)

        let remoteDraft = SmartEntryCustomAIDraft(
            style: .openAICompatible,
            endpoint: "https://remote.example.com/v1",
            model: "remote-model"
        )
        XCTAssertThrowsError(try settings.saveCustomConfiguration(remoteDraft)) { error in
            XCTAssertEqual(error as? SmartEntryAIError, .missingAPIKey)
        }
        XCTAssertEqual(settings.customEndpoint, "http://localhost:3425/v1")
        XCTAssertNotNil(defaults.string(forKey: "smartEntryCustomEndpoint"))

        let configuredRemote = SmartEntryCustomAIDraft(
            style: .openAICompatible,
            endpoint: "https://remote.example.com/v1",
            model: "remote-model",
            apiKey: "remote-secret"
        )
        try settings.saveCustomConfiguration(configuredRemote)
        XCTAssertTrue(settings.isCustomServiceConfigured)
        try settings.removeAPIKey()
        XCTAssertFalse(settings.isCustomServiceConfigured)
    }

    func testKeyEnteredBeforeValidPrefixIsPreservedAndOnlyRequiresConfirmationAfterServiceChanges() throws {
        let suite = "SmartEntrySettingsTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keychain = InMemorySmartEntryKeychain()
        let settings = SmartEntrySettingsStore(userDefaults: defaults, keychain: keychain)
        let model = SmartEntryCustomAISettingsModel(store: settings)

        model.setAPIKey("draft-secret")
        XCTAssertEqual(model.draft.apiKey, "draft-secret")
        XCTAssertNil(model.draft.apiKeyScope)
        XCTAssertEqual(model.endpointError, .emptyAddress)
        XCTAssertFalse(model.canContactService)

        model.setEndpoint("https://first.example.com")
        model.setEndpoint("https://first.example.com/proxy")
        XCTAssertEqual(model.draft.apiKey, "draft-secret")
        XCTAssertNil(model.draft.apiKeyScope)
        XCTAssertFalse(model.keyIsBoundToOtherService)
        model.commitEndpoint()
        XCTAssertEqual(model.draft.apiKeyScope, "openai|https://first.example.com/proxy")
        XCTAssertEqual(model.draft.endpoint, "https://first.example.com/proxy")
        XCTAssertTrue(model.canContactService)

        model.setEndpoint("https://second.example.com/v1")
        model.setStyle(.anthropic)
        XCTAssertEqual(model.draft.apiKey, "draft-secret")
        XCTAssertTrue(model.keyIsBoundToOtherService)
        XCTAssertFalse(model.canContactService)
        XCTAssertThrowsError(try settings.serviceCredentials(for: model.draft)) { error in
            XCTAssertEqual(error as? SmartEntryAIError, .apiKeyForDifferentService)
        }

        model.confirmPendingKeyForCurrentService()
        XCTAssertFalse(model.keyIsBoundToOtherService)
        XCTAssertTrue(model.canContactService)
        XCTAssertEqual(
            try settings.serviceCredentials(for: model.draft).endpoint.credentialScope,
            "anthropic|https://second.example.com/v1"
        )
        XCTAssertNil(keychain.value(for: "anthropic|https://second.example.com/v1"))
    }

    func testPendingKeyForOldServiceRequiresConfirmationBeforeSaving() throws {
        let suite = "SmartEntrySettingsTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keychain = InMemorySmartEntryKeychain()
        let settings = SmartEntrySettingsStore(userDefaults: defaults, keychain: keychain)
        let model = SmartEntryCustomAISettingsModel(store: settings)

        model.setEndpoint("https://old.example.com/v1")
        model.setModel("sample-model")
        model.setAPIKey("typed-secret")
        model.setEndpoint("https://new.example.com/v1")

        model.loadOrCancelModels()
        XCTAssertFalse(model.isModelListLoading)
        model.testOrCancelConnection()
        XCTAssertFalse(model.isTesting)
        XCTAssertFalse(model.canSaveConfiguration)

        model.confirmPendingKeyForCurrentService()
        model.saveConfiguration()
        XCTAssertEqual(keychain.value(for: "openai|https://new.example.com/v1"), "typed-secret")
        XCTAssertNil(keychain.value(for: "openai|https://old.example.com/v1"))
        XCTAssertEqual(settings.customEndpoint, "https://new.example.com/v1")
        XCTAssertEqual(model.draft.apiKey, "")
    }

    func testSavedKeyReuseRequiresExplicitActionAndDoesNotActivateDraft() throws {
        let suite = "SmartEntrySettingsTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keychain = InMemorySmartEntryKeychain()
        let settings = SmartEntrySettingsStore(userDefaults: defaults, keychain: keychain)
        try settings.saveCustomConfiguration(SmartEntryCustomAIDraft(
            style: .openAICompatible,
            endpoint: "https://old.example.com/v1",
            model: "sample-model",
            apiKey: "saved-secret"
        ))
        let model = SmartEntryCustomAISettingsModel(store: settings)
        model.setEndpoint("https://new.example.com/v1")

        XCTAssertTrue(model.canReuseSavedKey)
        XCTAssertThrowsError(try settings.serviceConfiguration(for: model.draft)) { error in
            XCTAssertEqual(error as? SmartEntryAIError, .missingAPIKey)
        }
        XCTAssertNil(keychain.value(for: "openai|https://new.example.com/v1"))

        model.reuseSavedAPIKey()
        XCTAssertEqual(keychain.value(for: "openai|https://new.example.com/v1"), "saved-secret")
        XCTAssertEqual(keychain.value(for: "openai|https://old.example.com/v1"), "saved-secret")
        XCTAssertTrue(model.hasStoredKey)
        XCTAssertTrue(model.canContactService)
        XCTAssertEqual(settings.customEndpoint, "https://old.example.com/v1")
        XCTAssertTrue(model.hasUnsavedChanges)
    }

    func testRemovingKeyLeavesOtherDraftFieldsUnsaved() throws {
        let suite = "SmartEntrySettingsTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keychain = InMemorySmartEntryKeychain()
        let settings = SmartEntrySettingsStore(userDefaults: defaults, keychain: keychain)
        try settings.saveCustomConfiguration(SmartEntryCustomAIDraft(
            style: .openAICompatible,
            endpoint: "https://example.com/v1",
            model: "saved-model",
            apiKey: "saved-secret"
        ))
        let model = SmartEntryCustomAISettingsModel(store: settings)
        model.setModel("edited-model")

        model.removeStoredKey()
        XCTAssertNil(keychain.value(for: "openai|https://example.com/v1"))
        XCTAssertEqual(settings.customModel, "saved-model")
        XCTAssertEqual(model.draft.model, "edited-model")
        XCTAssertEqual(model.result?.kind, .info)
    }

    func testLegacyEndpointAndOriginKeyAreMigrated() throws {
        let suite = "SmartEntrySettingsTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacyEndpoint = "https://legacy.example/v1/chat/completions"
        defaults.set(SmartEntryProvider.customAI.rawValue, forKey: "smartEntryProvider")
        defaults.set(legacyEndpoint, forKey: "smartEntryCustomEndpoint")
        defaults.set("legacy-model", forKey: "smartEntryCustomModel")
        let keychain = InMemorySmartEntryKeychain()
        try keychain.save("legacy-secret", account: "https://legacy.example")

        let settings = SmartEntrySettingsStore(userDefaults: defaults, keychain: keychain)
        XCTAssertEqual(settings.provider, .customAI)
        XCTAssertEqual(settings.customAPIStyle, .openAICompatible)
        XCTAssertEqual(settings.customEndpoint, "https://legacy.example/v1")
        XCTAssertEqual(settings.customModel, "legacy-model")
        XCTAssertEqual(defaults.string(forKey: "smartEntryCustomEndpoint"), "https://legacy.example/v1")
        XCTAssertEqual(defaults.string(forKey: "smartEntryCustomAPIStyle"), "openai")
        XCTAssertEqual(keychain.value(for: "openai|https://legacy.example/v1"), "legacy-secret")
        XCTAssertNil(keychain.value(for: "https://legacy.example"))

        let precedenceSuite = "SmartEntrySettingsTests-\(UUID())"
        let precedenceDefaults = try XCTUnwrap(UserDefaults(suiteName: precedenceSuite))
        defer { precedenceDefaults.removePersistentDomain(forName: precedenceSuite) }
        precedenceDefaults.set(legacyEndpoint, forKey: "smartEntryCustomEndpoint")
        precedenceDefaults.set("legacy-model", forKey: "smartEntryCustomModel")
        let precedenceKeychain = InMemorySmartEntryKeychain()
        try precedenceKeychain.save("old-secret", account: "https://legacy.example")
        try precedenceKeychain.save("new-secret", account: "openai|https://legacy.example/v1")
        _ = SmartEntrySettingsStore(userDefaults: precedenceDefaults, keychain: precedenceKeychain)
        XCTAssertEqual(precedenceKeychain.value(for: "openai|https://legacy.example/v1"), "new-secret")
        XCTAssertNil(precedenceKeychain.value(for: "https://legacy.example"))
    }

    func testFailedLegacyMigrationKeepsOldEndpointAndKeyForRetry() throws {
        let suite = "SmartEntrySettingsTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacyEndpoint = "https://legacy.example/v1/chat/completions"
        defaults.set(legacyEndpoint, forKey: "smartEntryCustomEndpoint")
        defaults.set("legacy-model", forKey: "smartEntryCustomModel")
        let keychain = InMemorySmartEntryKeychain()
        try keychain.save("legacy-secret", account: "https://legacy.example")
        keychain.saveError = SampleKeychainError()

        let failedSettings = SmartEntrySettingsStore(userDefaults: defaults, keychain: keychain)
        XCTAssertEqual(failedSettings.customEndpoint, legacyEndpoint)
        XCTAssertNil(defaults.string(forKey: "smartEntryCustomAPIStyle"))
        XCTAssertEqual(defaults.string(forKey: "smartEntryCustomEndpoint"), legacyEndpoint)
        XCTAssertEqual(keychain.value(for: "https://legacy.example"), "legacy-secret")
        XCTAssertNil(keychain.value(for: "openai|https://legacy.example/v1"))

        keychain.saveError = nil
        let retriedSettings = SmartEntrySettingsStore(userDefaults: defaults, keychain: keychain)
        XCTAssertEqual(retriedSettings.customEndpoint, "https://legacy.example/v1")
        XCTAssertEqual(defaults.string(forKey: "smartEntryCustomAPIStyle"), "openai")
        XCTAssertEqual(keychain.value(for: "openai|https://legacy.example/v1"), "legacy-secret")
        XCTAssertNil(keychain.value(for: "https://legacy.example"))
    }

    func testModelLoadingPopulatesListWithoutHidingOptionsOrOverwritingManualInput() async throws {
        let suite = "SmartEntrySettingsTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keychain = InMemorySmartEntryKeychain()
        let settings = SmartEntrySettingsStore(userDefaults: defaults, keychain: keychain)
        let transport = ScriptedTransport([try settingsJSONResponse([
            "data": [["id": "gpt-alpha"], ["id": "gpt-beta"], ["id": "gpt-gamma"]]
        ])])
        let model = SmartEntryCustomAISettingsModel(
            store: settings,
            analysisService: SmartEntryAnalysisService(settingsStore: settings, transport: transport)
        )
        model.setEndpoint("https://api.example.com/v1")
        model.setAPIKey("test-key")
        XCTAssertTrue(model.canContactService)
        XCTAssertFalse(model.canTestConnection)

        model.loadOrCancelModels()
        await waitUntil { !model.isModelListLoading }
        XCTAssertEqual(model.modelOptions, ["gpt-alpha", "gpt-beta", "gpt-gamma"])
        XCTAssertEqual(model.draft.model, "gpt-alpha")
        XCTAssertTrue(model.isModelListVisible)
        XCTAssertEqual(model.filteredModelOptions, ["gpt-alpha", "gpt-beta", "gpt-gamma"])
        XCTAssertEqual(model.highlightedModelID, "gpt-alpha")

        model.setModel("gpt-b")
        XCTAssertEqual(model.filteredModelOptions, ["gpt-beta"])
        model.chooseModel("gpt-beta")
        XCTAssertEqual(model.draft.model, "gpt-beta")
        XCTAssertFalse(model.isModelListVisible)
        XCTAssertEqual(model.filteredModelOptions, ["gpt-alpha", "gpt-beta", "gpt-gamma"])

        model.toggleModelList()
        XCTAssertTrue(model.isModelListVisible)
        XCTAssertEqual(model.highlightedModelID, "gpt-beta")
        model.moveModelHighlight(1)
        XCTAssertEqual(model.highlightedModelID, "gpt-gamma")
        model.confirmHighlightedModel()
        XCTAssertEqual(model.draft.model, "gpt-gamma")
        XCTAssertFalse(model.isModelListVisible)

        let requests = await transport.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.method, "GET")
        XCTAssertEqual(requests.first?.url.absoluteString, "https://api.example.com/v1/models")

        let manualSuite = "SmartEntrySettingsTests-\(UUID())"
        let manualDefaults = try XCTUnwrap(UserDefaults(suiteName: manualSuite))
        defer { manualDefaults.removePersistentDomain(forName: manualSuite) }
        let manualSettings = SmartEntrySettingsStore(
            userDefaults: manualDefaults,
            keychain: InMemorySmartEntryKeychain()
        )
        let slowTransport = ScriptedTransport(
            [try settingsJSONResponse(["data": [["id": "listed-model"]]])],
            delay: .milliseconds(80)
        )
        let manualModel = SmartEntryCustomAISettingsModel(
            store: manualSettings,
            analysisService: SmartEntryAnalysisService(settingsStore: manualSettings, transport: slowTransport)
        )
        manualModel.setEndpoint("https://api.example.com/v1")
        manualModel.setAPIKey("test-key")
        manualModel.loadOrCancelModels()
        manualModel.setModel("manual/custom-model")
        await waitUntil { !manualModel.isModelListLoading }
        XCTAssertEqual(manualModel.draft.model, "manual/custom-model")
        XCTAssertEqual(manualModel.modelOptions, ["listed-model"])
        XCTAssertFalse(manualModel.isModelListVisible)
        XCTAssertNil(manualModel.highlightedModelID)
    }

    func testModelLoadingCanBeCanceled() async throws {
        let suite = "SmartEntrySettingsTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keychain = InMemorySmartEntryKeychain()
        let settings = SmartEntrySettingsStore(userDefaults: defaults, keychain: keychain)
        let transport = ScriptedTransport(
            [try settingsJSONResponse(["data": [["id": "slow-model"]]])],
            delay: .seconds(2)
        )
        let model = SmartEntryCustomAISettingsModel(
            store: settings,
            analysisService: SmartEntryAnalysisService(settingsStore: settings, transport: transport)
        )
        model.setEndpoint("https://api.example.com/v1")
        model.setAPIKey("test-key")
        model.setModel("kept-model")

        model.loadOrCancelModels()
        XCTAssertTrue(model.isModelListLoading)
        model.loadOrCancelModels()
        XCTAssertFalse(model.isModelListLoading)
        XCTAssertEqual(model.modelNotice?.kind, .info)
        XCTAssertEqual(model.draft.model, "kept-model")
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(model.modelOptions.isEmpty)
    }

    func testChangingServiceIgnoresStaleModelResults() async throws {
        let suite = "SmartEntrySettingsTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keychain = InMemorySmartEntryKeychain()
        let settings = SmartEntrySettingsStore(userDefaults: defaults, keychain: keychain)
        let transport = ScriptedTransport(
            [try settingsJSONResponse(["data": [["id": "stale-model"]]])],
            delay: .milliseconds(80)
        )
        let model = SmartEntryCustomAISettingsModel(
            store: settings,
            analysisService: SmartEntryAnalysisService(settingsStore: settings, transport: transport)
        )
        model.setEndpoint("https://old.example.com/v1")
        model.setAPIKey("test-key")
        model.loadOrCancelModels()
        model.setEndpoint("https://new.example.com/v1")
        try await Task.sleep(for: .milliseconds(140))
        XCTAssertTrue(model.modelOptions.isEmpty)
        XCTAssertFalse(model.isModelListLoading)
        XCTAssertFalse(model.isModelListVisible)
    }

    func testModelLoadFailureStillAllowsManualModelAndConnectionTest() async throws {
        let suite = "SmartEntrySettingsTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keychain = InMemorySmartEntryKeychain()
        let settings = SmartEntrySettingsStore(userDefaults: defaults, keychain: keychain)
        let transport = ScriptedTransport([
            SmartEntryHTTPResponse(statusCode: 404, data: Data("{}".utf8)),
            try settingsOpenAIDraftResponse()
        ])
        let model = SmartEntryCustomAISettingsModel(
            store: settings,
            analysisService: SmartEntryAnalysisService(settingsStore: settings, transport: transport)
        )
        model.setEndpoint("https://api.example.com/v1")
        model.setAPIKey("draft-key")

        model.loadOrCancelModels()
        await waitUntil { !model.isModelListLoading }
        XCTAssertTrue(model.modelOptions.isEmpty)
        XCTAssertEqual(model.modelNotice?.kind, .warning)
        XCTAssertTrue(model.hasAttemptedModelLoad)

        model.setModel("manual-model")
        XCTAssertTrue(model.canTestConnection)
        model.testOrCancelConnection()
        await waitUntil { !model.isTesting }
        XCTAssertEqual(model.result?.kind, .success)
        XCTAssertEqual(settings.customEndpoint, "")
        XCTAssertNil(keychain.value(for: "openai|https://api.example.com/v1"))

        let requests = await transport.requests
        XCTAssertEqual(requests.count, 2)
        let generationRequest = try XCTUnwrap(requests.last)
        XCTAssertEqual(generationRequest.url.absoluteString, "https://api.example.com/v1/chat/completions")
        XCTAssertTrue(String(decoding: try XCTUnwrap(generationRequest.body), as: UTF8.self).contains("manual-model"))
    }

    func testConnectionTestUsesDraftAndSavePersistsAllFieldsAtomically() async throws {
        let suite = "SmartEntrySettingsTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keychain = InMemorySmartEntryKeychain()
        let settings = SmartEntrySettingsStore(userDefaults: defaults, keychain: keychain)
        let transport = ScriptedTransport([try settingsJSONResponse([
            "content": [[
                "type": "text",
                "text": #"{"items":[{"kind":"event","title":"Demo"}]}"#
            ]]
        ])])
        let model = SmartEntryCustomAISettingsModel(
            store: settings,
            analysisService: SmartEntryAnalysisService(settingsStore: settings, transport: transport)
        )
        model.setStyle(.anthropic)
        model.setEndpoint("http://127.0.0.1:3425/v1")
        model.setModel("group/smart-split")
        model.setAPIKey("draft-key")

        model.testOrCancelConnection()
        await waitUntil { !model.isTesting }
        XCTAssertEqual(model.result?.kind, .success)
        XCTAssertEqual(settings.customEndpoint, "")
        XCTAssertNil(keychain.value(for: "anthropic|http://127.0.0.1:3425/v1"))
        XCTAssertTrue(model.hasUnsavedChanges)
        XCTAssertTrue(model.canSaveConfiguration)

        model.saveConfiguration()
        XCTAssertEqual(model.result?.kind, .success)
        XCTAssertEqual(settings.customAPIStyle, .anthropic)
        XCTAssertEqual(settings.customEndpoint, "http://127.0.0.1:3425/v1")
        XCTAssertEqual(settings.customModel, "group/smart-split")
        XCTAssertEqual(keychain.value(for: "anthropic|http://127.0.0.1:3425/v1"), "draft-key")
        XCTAssertEqual(model.draft.apiKey, "")
        XCTAssertNil(model.draft.apiKeyScope)
        XCTAssertFalse(model.hasUnsavedChanges)
        XCTAssertFalse(model.canSaveConfiguration)
        XCTAssertFalse(defaults.dictionaryRepresentation().values.contains {
            ($0 as? String)?.contains("draft-key") == true
        })

        let requests = await transport.requests
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url.absoluteString, "http://127.0.0.1:3425/v1/messages")
        XCTAssertEqual(request.headers["x-api-key"], "draft-key")
        XCTAssertEqual(request.headers["anthropic-version"], "2023-06-01")
    }
}
