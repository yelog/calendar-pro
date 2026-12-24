import Combine
import Foundation

enum SmartEntryProvider: String, CaseIterable, Identifiable, Sendable {
    case basic
    case onDeviceAI
    case customAI

    var id: String { rawValue }

    var title: String {
        switch self {
        case .basic:
            return L("Basic Recognition")
        case .onDeviceAI:
            return L("On-device AI")
        case .customAI:
            return L("Custom AI")
        }
    }

    var shortTitle: String {
        switch self {
        case .basic:
            return L("Basic")
        case .onDeviceAI:
            return L("On-device AI")
        case .customAI:
            return L("Custom AI")
        }
    }

    var description: String {
        switch self {
        case .basic:
            return L("Uses local OCR and built-in time rules. No API key or network request is needed.")
        case .onDeviceAI:
            return L("Uses Apple Intelligence on supported Macs. Requests stay on this device.")
        case .customAI:
            return L("Sends only the text you choose to your configured AI service. Screenshots and existing calendar items stay on this Mac.")
        }
    }
}

enum SmartEntryAPIStyle: String, CaseIterable, Identifiable, Sendable {
    case openAICompatible = "openai"
    case anthropic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openAICompatible:
            return L("OpenAI Compatible")
        case .anthropic:
            return L("Anthropic")
        }
    }

    var formatTitle: String {
        switch self {
        case .openAICompatible:
            return L("Chat Completions")
        case .anthropic:
            return L("Messages")
        }
    }

    var generationPathSuffix: String {
        switch self {
        case .openAICompatible:
            return "/chat/completions"
        case .anthropic:
            return "/messages"
        }
    }
}

enum SmartEntryEndpointError: LocalizedError, Equatable, Sendable {
    case emptyAddress
    case invalidAddress
    case insecureRemoteAddress
    case credentialsOrQueryNotAllowed
    case apiFormatMismatch
    case unsupportedEndpointFormat

    var errorDescription: String? {
        switch self {
        case .emptyAddress:
            return L("Enter an API prefix.")
        case .invalidAddress:
            return L("Enter a valid API address with a host and optional port.")
        case .insecureRemoteAddress:
            return L("Remote services require HTTPS. Only local loopback addresses may use HTTP.")
        case .credentialsOrQueryNotAllowed:
            return L("Remove credentials, query parameters, and fragments from the API prefix.")
        case .apiFormatMismatch:
            return L("This address does not match the selected API format. Use a prefix or switch formats.")
        case .unsupportedEndpointFormat:
            return L("This endpoint format is not supported. Use a Chat Completions or Messages API prefix.")
        }
    }
}

struct SmartEntryCustomEndpoint: Equatable, Sendable {
    let style: SmartEntryAPIStyle
    let origin: String
    let prefix: String
    let host: String
    let isLoopback: Bool
    let usesHTTP: Bool
    let generationURL: URL
    let modelsURL: URL
    let credentialScope: String

    init(rawValue: String, style: SmartEntryAPIStyle = .openAICompatible) throws {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SmartEntryEndpointError.emptyAddress }
        guard !trimmed.contains(where: \.isWhitespace), !trimmed.contains("\\") else {
            throw SmartEntryEndpointError.invalidAddress
        }
        guard
            let components = URLComponents(string: trimmed),
            let rawScheme = components.scheme?.lowercased(),
            ["http", "https"].contains(rawScheme),
            let separator = trimmed.range(of: "://"),
            let rawHost = components.host,
            !rawHost.isEmpty
        else {
            throw SmartEntryEndpointError.invalidAddress
        }

        let authority = trimmed[separator.upperBound...].prefix { $0 != "/" }
        guard
            !authority.contains("@"),
            components.user == nil,
            components.password == nil,
            components.query == nil,
            components.fragment == nil,
            !trimmed.contains("?"),
            !trimmed.contains("#")
        else {
            throw SmartEntryEndpointError.credentialsOrQueryNotAllowed
        }
        guard !authority.hasSuffix(":") else { throw SmartEntryEndpointError.invalidAddress }
        let defaultPort = rawScheme == "https" ? 443 : 80
        let effectivePort = components.port ?? defaultPort
        guard (1...65535).contains(effectivePort) else {
            throw SmartEntryEndpointError.invalidAddress
        }

        let host = rawHost.lowercased()
        let bareHost = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let isLoopback = ["localhost", "127.0.0.1", "::1"].contains(bareHost)
        let usesHTTP = rawScheme == "http"
        guard !usesHTTP || isLoopback else {
            throw SmartEntryEndpointError.insecureRemoteAddress
        }

        var path = components.path
        while path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        if path == "/" { path = "" }
        let hadExplicitPath = !path.isEmpty
        if path.hasSuffix("/responses") {
            throw SmartEntryEndpointError.unsupportedEndpointFormat
        }
        if style == .openAICompatible, path.hasSuffix("/messages") {
            throw SmartEntryEndpointError.apiFormatMismatch
        }
        if style == .anthropic, path.hasSuffix("/chat/completions") {
            throw SmartEntryEndpointError.apiFormatMismatch
        }
        if path.hasSuffix(style.generationPathSuffix) {
            path.removeLast(style.generationPathSuffix.count)
        } else if path.hasSuffix("/models") {
            path.removeLast("/models".count)
        }
        while path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        if path == "/" { path = "" }
        let prefixPath = path.isEmpty && !hadExplicitPath ? "/v1" : path
        let portSuffix = effectivePort == defaultPort ? "" : ":\(effectivePort)"
        let origin = "\(rawScheme)://\(host)\(portSuffix)"
        let prefix = origin + prefixPath

        guard
            let baseURL = URL(string: prefix),
            baseURL.scheme?.lowercased() == rawScheme,
            baseURL.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) == bareHost,
            let generationURL = URL(string: prefix + style.generationPathSuffix),
            let modelsURL = URL(string: prefix + "/models")
        else {
            throw SmartEntryEndpointError.invalidAddress
        }

        self.style = style
        self.origin = origin
        self.prefix = prefix
        self.host = host
        self.isLoopback = isLoopback
        self.usesHTTP = usesHTTP
        self.generationURL = generationURL
        self.modelsURL = modelsURL
        self.credentialScope = "\(style.rawValue)|\(prefix)"
    }

    static func legacyKeyAccount(for rawValue: String) -> String? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            let components = URLComponents(string: trimmed),
            components.scheme?.lowercased() == "https",
            let host = components.host,
            !host.isEmpty
        else {
            return nil
        }
        let port = components.port.map { ":\($0)" } ?? ""
        return "https://\(host.lowercased())\(port)"
    }
}

struct SmartEntryCustomServiceConfiguration: Equatable, Sendable {
    let endpoint: SmartEntryCustomEndpoint
    let model: String
    let apiKey: String

    var host: String {
        endpoint.host
    }
}

struct SmartEntryCustomAIDraft: Equatable, Sendable {
    var style: SmartEntryAPIStyle
    var endpoint: String
    var model: String
    var apiKey: String
    var apiKeyScope: String?

    init(
        style: SmartEntryAPIStyle = .openAICompatible,
        endpoint: String = "",
        model: String = "",
        apiKey: String = "",
        apiKeyScope: String? = nil
    ) {
        self.style = style
        self.endpoint = endpoint
        self.model = model
        self.apiKey = apiKey
        self.apiKeyScope = apiKeyScope
    }

    @MainActor
    init(store: SmartEntrySettingsStore) {
        self.init(
            style: store.customAPIStyle,
            endpoint: store.customEndpoint,
            model: store.customModel
        )
    }

    var resolvedEndpoint: SmartEntryCustomEndpoint? {
        try? SmartEntryCustomEndpoint(rawValue: endpoint, style: style)
    }

    var endpointError: SmartEntryEndpointError? {
        do {
            _ = try SmartEntryCustomEndpoint(rawValue: endpoint, style: style)
            return nil
        } catch let error as SmartEntryEndpointError {
            return error
        } catch {
            return .invalidAddress
        }
    }

    var trimmedModel: String {
        model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var pendingAPIKey: String {
        apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasKeyForDifferentService: Bool {
        guard
            let resolvedEndpoint,
            !pendingAPIKey.isEmpty,
            let apiKeyScope
        else {
            return false
        }
        return apiKeyScope != resolvedEndpoint.credentialScope
    }
}

@MainActor
final class SmartEntrySettingsStore: ObservableObject {
    @Published private(set) var provider: SmartEntryProvider
    @Published private(set) var customAPIStyle: SmartEntryAPIStyle
    @Published private(set) var customEndpoint: String
    @Published private(set) var customModel: String
    @Published private(set) var keyRevision: Int = 0

    private let userDefaults: UserDefaults
    private let keychain: any SmartEntryKeychainStoring
    private var keyPresenceByScope: [String: Bool] = [:]
    private let providerKey = "smartEntryProvider"
    private let endpointKey = "smartEntryCustomEndpoint"
    private let modelKey = "smartEntryCustomModel"
    private let apiStyleKey = "smartEntryCustomAPIStyle"

    private enum LegacyMigrationOutcome {
        case nothingToMigrate
        case migrated
        case failed
    }

    init(
        userDefaults: UserDefaults,
        keychain: any SmartEntryKeychainStoring = SystemSmartEntryKeychain()
    ) {
        self.userDefaults = userDefaults
        self.keychain = keychain
        let rawProvider = userDefaults.string(forKey: providerKey)
        self.provider = rawProvider.flatMap(SmartEntryProvider.init(rawValue:)) ?? .basic
        let savedStyle = userDefaults.string(forKey: apiStyleKey)
        let style = savedStyle.flatMap(SmartEntryAPIStyle.init(rawValue:)) ?? .openAICompatible
        self.customAPIStyle = style
        let rawEndpoint = userDefaults.string(forKey: endpointKey) ?? ""
        self.customEndpoint = rawEndpoint
        self.customModel = userDefaults.string(forKey: modelKey) ?? ""

        guard let endpoint = try? SmartEntryCustomEndpoint(rawValue: rawEndpoint, style: style) else {
            return
        }
        self.customEndpoint = endpoint.prefix
        guard savedStyle == nil else { return }
        let outcome = migrateLegacyCredential(from: rawEndpoint, to: endpoint)
        guard outcome != .failed else {
            self.customEndpoint = rawEndpoint
            return
        }
        userDefaults.set(endpoint.prefix, forKey: endpointKey)
        userDefaults.set(style.rawValue, forKey: apiStyleKey)
    }

    func setProvider(_ provider: SmartEntryProvider) {
        guard self.provider != provider else { return }
        self.provider = provider
        userDefaults.set(provider.rawValue, forKey: providerKey)
    }

    var validatedEndpoint: SmartEntryCustomEndpoint? {
        try? SmartEntryCustomEndpoint(rawValue: customEndpoint, style: customAPIStyle)
    }

    var customHost: String? {
        validatedEndpoint?.host
    }

    var isCustomServiceConfigured: Bool {
        guard
            let endpoint = validatedEndpoint,
            !customModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return false
        }
        return endpoint.isLoopback || hasAPIKey(for: endpoint)
    }

    func hasAPIKey() -> Bool {
        guard let endpoint = validatedEndpoint else { return false }
        return hasAPIKey(for: endpoint)
    }

    func hasAPIKey(for endpoint: SmartEntryCustomEndpoint) -> Bool {
        let scope = endpoint.credentialScope
        if let cached = keyPresenceByScope[scope] { return cached }
        let exists = try? keychain.contains(account: scope)
        keyPresenceByScope[scope] = exists
        return exists ?? false
    }

    func clearAPIKeyPresenceCache() {
        keyPresenceByScope.removeAll()
    }

    func apiKey(for endpointRawValue: String, style: SmartEntryAPIStyle = .openAICompatible) throws -> String? {
        let endpoint = try SmartEntryCustomEndpoint(rawValue: endpointRawValue, style: style)
        return try keychain.load(account: endpoint.credentialScope)
    }

    func serviceCredentials(for draft: SmartEntryCustomAIDraft) throws -> (endpoint: SmartEntryCustomEndpoint, apiKey: String) {
        let endpoint = try SmartEntryCustomEndpoint(rawValue: draft.endpoint, style: draft.style)
        let pendingKey = draft.pendingAPIKey
        if !pendingKey.isEmpty {
            if let scope = draft.apiKeyScope, scope != endpoint.credentialScope {
                throw SmartEntryAIError.apiKeyForDifferentService
            }
            return (endpoint, pendingKey)
        }
        let storedKey = try keychain.load(account: endpoint.credentialScope) ?? ""
        guard !storedKey.isEmpty || endpoint.isLoopback else {
            throw SmartEntryAIError.missingAPIKey
        }
        return (endpoint, storedKey)
    }

    func serviceConfiguration(for draft: SmartEntryCustomAIDraft) throws -> SmartEntryCustomServiceConfiguration {
        let credentials = try serviceCredentials(for: draft)
        let model = draft.trimmedModel
        guard !model.isEmpty else {
            throw SmartEntryAIError.notConfigured(L("Enter a model name in Settings."))
        }
        return SmartEntryCustomServiceConfiguration(
            endpoint: credentials.endpoint,
            model: model,
            apiKey: credentials.apiKey
        )
    }

    @discardableResult
    func saveCustomConfiguration(_ draft: SmartEntryCustomAIDraft) throws -> SmartEntryCustomServiceConfiguration {
        let configuration = try serviceConfiguration(for: draft)
        let endpoint = configuration.endpoint
        let pendingKey = draft.pendingAPIKey
        if !pendingKey.isEmpty {
            if let scope = draft.apiKeyScope, scope != endpoint.credentialScope {
                throw SmartEntryAIError.apiKeyForDifferentService
            }
            try keychain.save(configuration.apiKey, account: endpoint.credentialScope)
            keyPresenceByScope[endpoint.credentialScope] = true
            keyRevision += 1
        }

        let model = draft.trimmedModel
        userDefaults.set(endpoint.prefix, forKey: endpointKey)
        userDefaults.set(endpoint.style.rawValue, forKey: apiStyleKey)
        userDefaults.set(model, forKey: modelKey)
        customAPIStyle = endpoint.style
        customEndpoint = endpoint.prefix
        customModel = model
        return configuration
    }

    func removeAPIKey(for endpoint: SmartEntryCustomEndpoint) throws {
        try keychain.delete(account: endpoint.credentialScope)
        keyPresenceByScope[endpoint.credentialScope] = false
        keyRevision += 1
    }

    func removeAPIKey() throws {
        guard let endpoint = validatedEndpoint else {
            throw SmartEntryAIError.invalidEndpoint
        }
        try removeAPIKey(for: endpoint)
    }

    func copyAPIKey(from source: SmartEntryCustomEndpoint, to destination: SmartEntryCustomEndpoint) throws {
        guard let key = try keychain.load(account: source.credentialScope), !key.isEmpty else {
            throw SmartEntryAIError.missingAPIKey
        }
        try keychain.save(key, account: destination.credentialScope)
        keyPresenceByScope[destination.credentialScope] = true
        keyRevision += 1
    }

    func customServiceConfiguration() throws -> SmartEntryCustomServiceConfiguration {
        try serviceConfiguration(for: SmartEntryCustomAIDraft(
            style: customAPIStyle,
            endpoint: customEndpoint,
            model: customModel
        ))
    }

    private func migrateLegacyCredential(
        from rawEndpoint: String,
        to endpoint: SmartEntryCustomEndpoint
    ) -> LegacyMigrationOutcome {
        guard let legacyAccount = SmartEntryCustomEndpoint.legacyKeyAccount(for: rawEndpoint) else {
            return .nothingToMigrate
        }
        let existingNewKey: String?
        let legacyKey: String?
        do {
            existingNewKey = try keychain.load(account: endpoint.credentialScope)
            legacyKey = try keychain.load(account: legacyAccount)
        } catch {
            return .failed
        }
        if let existingNewKey, !existingNewKey.isEmpty {
            try? keychain.delete(account: legacyAccount)
            return .migrated
        }
        guard let legacyKey, !legacyKey.isEmpty else {
            return .nothingToMigrate
        }
        do {
            try keychain.save(legacyKey, account: endpoint.credentialScope)
        } catch {
            return .failed
        }
        try? keychain.delete(account: legacyAccount)
        return .migrated
    }
}

struct SmartEntrySettingsNotice: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case info
        case success
        case warning
        case error
    }

    let kind: Kind
    let message: String
}

@MainActor
final class SmartEntryCustomAISettingsModel: ObservableObject {
    let store: SmartEntrySettingsStore
    @Published private(set) var draft: SmartEntryCustomAIDraft
    @Published private(set) var modelOptions: [String] = []
    @Published private(set) var modelFilter = ""
    @Published private(set) var highlightedModelID: String?
    @Published private(set) var isModelListVisible = false
    @Published private(set) var isModelListLoading = false
    @Published private(set) var hasAttemptedModelLoad = false
    @Published private(set) var modelNotice: SmartEntrySettingsNotice?
    @Published private(set) var isTesting = false
    @Published private(set) var result: SmartEntrySettingsNotice?

    private let analysisService: SmartEntryAnalysisService
    private var modelTask: Task<Void, Never>?
    private var testTask: Task<Void, Never>?
    private var modelRequestID = UUID()
    private var testRequestID = UUID()
    private var modelEditedWhileLoading = false

    init(
        store: SmartEntrySettingsStore,
        analysisService: SmartEntryAnalysisService? = nil
    ) {
        self.store = store
        self.analysisService = analysisService ?? SmartEntryAnalysisService(settingsStore: store)
        self.draft = SmartEntryCustomAIDraft(store: store)
    }

    deinit {
        modelTask?.cancel()
        testTask?.cancel()
    }

    var resolvedEndpoint: SmartEntryCustomEndpoint? {
        draft.resolvedEndpoint
    }

    var endpointError: SmartEntryEndpointError? {
        draft.endpointError
    }

    var hasStoredKey: Bool {
        guard let resolvedEndpoint else { return false }
        return store.hasAPIKey(for: resolvedEndpoint)
    }

    var keyIsBoundToOtherService: Bool {
        draft.hasKeyForDifferentService
    }

    var canContactService: Bool {
        guard let resolvedEndpoint, !keyIsBoundToOtherService else { return false }
        if !draft.pendingAPIKey.isEmpty { return true }
        return store.hasAPIKey(for: resolvedEndpoint) || resolvedEndpoint.isLoopback
    }

    var canTestConnection: Bool {
        canContactService && !draft.trimmedModel.isEmpty
    }

    var hasUnsavedChanges: Bool {
        guard let resolvedEndpoint else { return false }
        return resolvedEndpoint.prefix != store.customEndpoint
            || draft.style != store.customAPIStyle
            || draft.trimmedModel != store.customModel
            || !draft.pendingAPIKey.isEmpty
    }

    var canSaveConfiguration: Bool {
        canTestConnection && !isModelListLoading && !isTesting && hasUnsavedChanges
    }

    var canReuseSavedKey: Bool {
        guard
            let target = resolvedEndpoint,
            let saved = store.validatedEndpoint,
            saved.credentialScope != target.credentialScope,
            draft.pendingAPIKey.isEmpty,
            !store.hasAPIKey(for: target)
        else {
            return false
        }
        return store.hasAPIKey(for: saved)
    }

    var filteredModelOptions: [String] {
        let query = modelFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return modelOptions }
        return modelOptions.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    var loadModelsButtonTitle: String {
        if isModelListLoading { return L("Cancel Loading") }
        return hasAttemptedModelLoad ? L("Refresh Models") : L("Load Models")
    }

    var modelSummary: String? {
        if isModelListLoading { return L("Loading available models…") }
        if modelNotice != nil { return nil }
        if !modelOptions.isEmpty {
            return LF("Loaded %d models. Filter the list or keep a custom model ID.", modelOptions.count)
        }
        return L("Enter a model ID, or load the available models.")
    }

    func reloadFromStore() {
        cancelPendingRequests()
        store.clearAPIKeyPresenceCache()
        draft = SmartEntryCustomAIDraft(store: store)
        clearModelResults()
        result = nil
    }

    func setEndpoint(_ value: String) {
        guard draft.endpoint != value else { return }
        draft.endpoint = value
        invalidateServiceResults()
    }

    func commitEndpoint() {
        guard let resolvedEndpoint else { return }
        draft.endpoint = resolvedEndpoint.prefix
        bindUnboundPendingKey()
    }

    func setStyle(_ style: SmartEntryAPIStyle) {
        guard draft.style != style else { return }
        draft.style = style
        invalidateServiceResults()
    }

    func setAPIKey(_ value: String) {
        guard draft.apiKey != value else { return }
        draft.apiKey = value
        if draft.pendingAPIKey.isEmpty {
            draft.apiKeyScope = nil
        } else if draft.apiKeyScope == nil, let scope = resolvedEndpoint?.credentialScope {
            draft.apiKeyScope = scope
        }
        invalidateServiceResults()
    }

    func confirmPendingKeyForCurrentService() {
        guard let scope = resolvedEndpoint?.credentialScope, !draft.pendingAPIKey.isEmpty else { return }
        draft.apiKeyScope = scope
        invalidateServiceResults()
    }

    func setModel(_ value: String) {
        guard draft.model != value else { return }
        draft.model = value
        cancelTestRequest(clearResult: true)
        if isModelListLoading {
            modelEditedWhileLoading = true
        } else if !modelOptions.isEmpty {
            modelFilter = value
            isModelListVisible = true
            highlightedModelID = modelOptions.contains(draft.trimmedModel) ? draft.trimmedModel : nil
        } else {
            highlightedModelID = nil
        }
    }

    func toggleModelList() {
        guard !modelOptions.isEmpty else { return }
        modelFilter = ""
        isModelListVisible.toggle()
        highlightedModelID = isModelListVisible && modelOptions.contains(draft.trimmedModel)
            ? draft.trimmedModel
            : nil
    }

    func chooseModel(_ model: String) {
        cancelTestRequest(clearResult: true)
        draft.model = model
        modelFilter = ""
        isModelListVisible = false
        highlightedModelID = nil
    }

    func moveModelHighlight(_ offset: Int) {
        guard !filteredModelOptions.isEmpty else {
            highlightedModelID = nil
            return
        }
        let options = filteredModelOptions
        guard
            let highlightedModelID,
            let current = options.firstIndex(of: highlightedModelID)
        else {
            self.highlightedModelID = offset >= 0 ? options.first : options.last
            return
        }
        let next = (current + offset + options.count) % options.count
        self.highlightedModelID = options[next]
    }

    func confirmHighlightedModel() {
        guard
            isModelListVisible,
            let highlightedModelID,
            filteredModelOptions.contains(highlightedModelID)
        else {
            dismissModelList()
            return
        }
        chooseModel(highlightedModelID)
    }

    func dismissModelList() {
        guard isModelListVisible else { return }
        isModelListVisible = false
        modelFilter = ""
        highlightedModelID = nil
    }

    func loadOrCancelModels() {
        if isModelListLoading {
            cancelModelLoad(showNotice: true)
        } else {
            startModelLoad()
        }
    }

    func testOrCancelConnection() {
        if isTesting {
            cancelTestRequest(clearResult: false)
            result = SmartEntrySettingsNotice(kind: .info, message: L("Connection test canceled."))
        } else {
            startConnectionTest()
        }
    }

    func saveConfiguration() {
        guard canSaveConfiguration else { return }
        commitEndpoint()
        cancelPendingRequests()
        do {
            let configuration = try store.saveCustomConfiguration(draft)
            draft.endpoint = configuration.endpoint.prefix
            draft.model = configuration.model
            draft.apiKey = ""
            draft.apiKeyScope = nil
            result = SmartEntrySettingsNotice(
                kind: .success,
                message: L("Configuration saved. Smart Entry will use this service.")
            )
        } catch {
            result = SmartEntrySettingsNotice(kind: .error, message: error.localizedDescription)
        }
    }

    func reuseSavedAPIKey() {
        guard
            let saved = store.validatedEndpoint,
            let target = resolvedEndpoint,
            saved.credentialScope != target.credentialScope
        else {
            return
        }
        invalidateServiceResults()
        do {
            try store.copyAPIKey(from: saved, to: target)
            result = SmartEntrySettingsNotice(
                kind: .info,
                message: L("Saved key copied for this service. Save Configuration to apply the change.")
            )
        } catch {
            result = SmartEntrySettingsNotice(kind: .error, message: error.localizedDescription)
        }
    }

    func removeStoredKey() {
        guard let resolvedEndpoint else { return }
        invalidateServiceResults()
        do {
            try store.removeAPIKey(for: resolvedEndpoint)
            draft.apiKey = ""
            draft.apiKeyScope = nil
            result = SmartEntrySettingsNotice(kind: .info, message: L("API key removed for this service."))
        } catch {
            result = SmartEntrySettingsNotice(kind: .error, message: error.localizedDescription)
        }
    }

    private func startModelLoad() {
        guard canContactService else { return }
        commitEndpoint()
        cancelTestRequest(clearResult: true)
        modelTask?.cancel()
        let requestID = UUID()
        modelRequestID = requestID
        let snapshot = draft
        modelEditedWhileLoading = false
        isModelListLoading = true
        isModelListVisible = false
        modelFilter = ""
        highlightedModelID = nil
        modelNotice = SmartEntrySettingsNotice(kind: .info, message: L("Loading available models…"))
        modelTask = Task { [weak self, analysisService] in
            do {
                let models = try await analysisService.availableModels(for: snapshot)
                guard let self, !Task.isCancelled, modelRequestID == requestID else { return }
                self.finishModelLoad(models: models, for: snapshot, requestID: requestID)
            } catch is CancellationError {
                return
            } catch {
                guard let self, !Task.isCancelled, modelRequestID == requestID else { return }
                self.finishModelLoad(error: error, requestID: requestID)
            }
        }
    }

    private func finishModelLoad(models: [String], for snapshot: SmartEntryCustomAIDraft, requestID: UUID) {
        guard modelRequestID == requestID else { return }
        modelTask = nil
        isModelListLoading = false
        hasAttemptedModelLoad = true
        modelOptions = models
        modelFilter = ""
        let shouldOpen = !modelEditedWhileLoading && draft.trimmedModel == snapshot.trimmedModel
        if shouldOpen, draft.trimmedModel.isEmpty, let first = models.first {
            draft.model = first
        }
        let currentModel = draft.trimmedModel
        highlightedModelID = models.contains(currentModel) ? currentModel : nil
        isModelListVisible = shouldOpen && !models.isEmpty
        if models.isEmpty {
            modelNotice = SmartEntrySettingsNotice(
                kind: .warning,
                message: L("The service returned no models. Enter a model ID manually and test the connection.")
            )
        } else {
            modelNotice = nil
        }
        modelEditedWhileLoading = false
    }

    private func finishModelLoad(error: Error, requestID: UUID) {
        guard modelRequestID == requestID else { return }
        modelTask = nil
        isModelListLoading = false
        hasAttemptedModelLoad = true
        modelNotice = modelListNotice(for: error)
        modelEditedWhileLoading = false
    }

    private func cancelModelLoad(showNotice: Bool) {
        modelTask?.cancel()
        modelTask = nil
        modelRequestID = UUID()
        isModelListLoading = false
        modelEditedWhileLoading = false
        modelFilter = ""
        if showNotice {
            modelNotice = SmartEntrySettingsNotice(
                kind: .info,
                message: L("Model loading canceled. Your current model is unchanged.")
            )
        }
    }

    private func startConnectionTest() {
        guard canTestConnection, !isModelListLoading else { return }
        commitEndpoint()
        testTask?.cancel()
        let requestID = UUID()
        testRequestID = requestID
        let snapshot = draft
        isTesting = true
        result = SmartEntrySettingsNotice(kind: .info, message: L("Testing with a fictional meeting…"))
        testTask = Task { [weak self, analysisService] in
            do {
                try await analysisService.testCustomConnection(for: snapshot)
                guard let self, !Task.isCancelled, testRequestID == requestID else { return }
                self.isTesting = false
                self.testTask = nil
                self.result = SmartEntrySettingsNotice(
                    kind: .success,
                    message: L("Connection successful. The service returned a valid sample draft.")
                )
            } catch is CancellationError {
                return
            } catch {
                guard let self, !Task.isCancelled, testRequestID == requestID else { return }
                self.isTesting = false
                self.testTask = nil
                self.result = self.connectionNotice(for: error)
            }
        }
    }

    private func cancelTestRequest(clearResult: Bool) {
        testTask?.cancel()
        testTask = nil
        testRequestID = UUID()
        isTesting = false
        if clearResult { result = nil }
    }

    private func cancelPendingRequests() {
        modelTask?.cancel()
        testTask?.cancel()
        modelTask = nil
        testTask = nil
        modelRequestID = UUID()
        testRequestID = UUID()
        isModelListLoading = false
        isTesting = false
        modelEditedWhileLoading = false
    }

    private func clearModelResults() {
        modelOptions = []
        modelFilter = ""
        highlightedModelID = nil
        isModelListVisible = false
        hasAttemptedModelLoad = false
        modelNotice = nil
    }

    private func invalidateServiceResults() {
        cancelPendingRequests()
        clearModelResults()
        result = nil
    }

    private func bindUnboundPendingKey() {
        guard
            !draft.pendingAPIKey.isEmpty,
            draft.apiKeyScope == nil,
            let scope = resolvedEndpoint?.credentialScope
        else {
            return
        }
        draft.apiKeyScope = scope
    }

    private func modelListNotice(for error: Error) -> SmartEntrySettingsNotice {
        guard let error = error as? SmartEntryAIError else {
            return SmartEntrySettingsNotice(kind: .error, message: error.localizedDescription)
        }
        switch error {
        case .authenticationFailed:
            return SmartEntrySettingsNotice(
                kind: .error,
                message: L("The service rejected the API key while loading models. Check the key and API format.")
            )
        case .endpointOrModelRejected:
            return SmartEntrySettingsNotice(
                kind: .warning,
                message: L("This service did not provide a model list. Enter a model ID manually and test the connection.")
            )
        case .rateLimited:
            return SmartEntrySettingsNotice(
                kind: .error,
                message: L("The service is rate limiting model requests. Wait and try again, or enter a model ID manually.")
            )
        case .timedOut:
            return SmartEntrySettingsNotice(
                kind: .error,
                message: L("Loading models timed out. Check the service address and try again.")
            )
        case .networkFailure:
            return SmartEntrySettingsNotice(
                kind: .error,
                message: L("Could not reach the service to load models. Check the address and connection.")
            )
        case .invalidResponse, .emptyResponse:
            return SmartEntrySettingsNotice(
                kind: .warning,
                message: L("The model list could not be read. Enter a model ID manually; the service may still generate drafts.")
            )
        case let .serviceUnavailable(statusCode):
            return SmartEntrySettingsNotice(
                kind: .warning,
                message: LF("The service returned HTTP %d while loading models. You can still enter a model ID manually.", statusCode)
            )
        default:
            return SmartEntrySettingsNotice(kind: .error, message: error.localizedDescription)
        }
    }

    private func connectionNotice(for error: Error) -> SmartEntrySettingsNotice {
        guard let error = error as? SmartEntryAIError else {
            return SmartEntrySettingsNotice(kind: .error, message: error.localizedDescription)
        }
        switch error {
        case .authenticationFailed:
            return SmartEntrySettingsNotice(
                kind: .error,
                message: L("The service rejected the API key. Check the key and API format.")
            )
        case .endpointOrModelRejected:
            return SmartEntrySettingsNotice(
                kind: .error,
                message: L("The service did not accept the request path or model. Check the API format and model ID.")
            )
        case .rateLimited:
            return SmartEntrySettingsNotice(
                kind: .error,
                message: L("The service is rate limiting requests. Wait and try again.")
            )
        case .timedOut:
            return SmartEntrySettingsNotice(
                kind: .error,
                message: L("The connection test timed out. Check the service address and try again.")
            )
        case .networkFailure:
            return SmartEntrySettingsNotice(
                kind: .error,
                message: L("Could not reach the service. Check the address and network connection.")
            )
        case .invalidResponse, .emptyResponse:
            return SmartEntrySettingsNotice(
                kind: .error,
                message: L("The service responded but did not return a valid sample draft. Check the API format or try another model.")
            )
        case let .serviceUnavailable(statusCode):
            return SmartEntrySettingsNotice(
                kind: .error,
                message: LF("The service returned HTTP %d during the connection test. Check the service and try again.", statusCode)
            )
        default:
            return SmartEntrySettingsNotice(kind: .error, message: error.localizedDescription)
        }
    }
}
