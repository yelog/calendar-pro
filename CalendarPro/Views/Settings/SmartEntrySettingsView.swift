import AppKit
import SwiftUI

extension Notification.Name {
    static let openSmartEntrySettings = Notification.Name("CalendarPro.openSmartEntrySettings")
}

struct SmartEntrySettingsView: View {
    @ObservedObject var store: SmartEntrySettingsStore
    @StateObject private var model: SmartEntryCustomAISettingsModel
    @State private var availability = SmartEntryOnDeviceAvailability.modelNotReady
    @State private var revealKey = false
    @State private var showRequestURLs = true
    @State private var confirmRemoveKey = false
    @FocusState private var endpointFocused: Bool
    @FocusState private var modelFocused: Bool

    init(store: SmartEntrySettingsStore) {
        self.store = store
        _model = StateObject(wrappedValue: SmartEntryCustomAISettingsModel(store: store))
    }

    var body: some View {
        GeneralSettingsSection(L("Smart Entry")) {
            VStack(alignment: .leading, spacing: 10) {
                Picker(L("Recognition method"), selection: Binding(
                    get: { store.provider },
                    set: { store.setProvider($0) }
                )) {
                    ForEach(SmartEntryProvider.allCases) { provider in
                        Text(provider.title).tag(provider)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .accessibilityIdentifier("smart-entry-provider")
                Text(store.provider.description)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if store.provider == .onDeviceAI {
                    Label(
                        availability.explanation,
                        systemImage: availability.isAvailable ? "checkmark.circle" : "info.circle"
                    )
                    .font(.callout)
                } else if store.provider == .customAI {
                    Divider()
                    configuration
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .onAppear {
            model.reloadFromStore()
            updateAvailability()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            updateAvailability()
        }
        .onChange(of: store.provider) { _, provider in
            revealKey = false
            confirmRemoveKey = false
            model.reloadFromStore()
            if provider == .onDeviceAI { updateAvailability() }
        }
        .onChange(of: model.isModelListVisible) { _, visible in
            if visible {
                DispatchQueue.main.async {
                    modelFocused = true
                }
            }
        }
        .onDisappear {
            revealKey = false
            confirmRemoveKey = false
            model.reloadFromStore()
        }
        .alert(L("Remove API Key?"), isPresented: $confirmRemoveKey) {
            Button(L("Remove Key"), role: .destructive) {
                revealKey = false
                model.removeStoredKey()
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Smart Entry will no longer use the saved key for this service. Other edited fields will not be saved."))
        }
    }

    private var configuration: some View {
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
                GridRow(alignment: .firstTextBaseline) {
                    Text(L("API format"))
                    Picker(L("API format"), selection: Binding(
                        get: { model.draft.style },
                        set: { style in
                            revealKey = false
                            confirmRemoveKey = false
                            model.setStyle(style)
                        }
                    )) {
                        ForEach(SmartEntryAPIStyle.allCases) { style in
                            Text("\(style.title) · \(style.formatTitle)").tag(style)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 340, alignment: .leading)
                    .accessibilityIdentifier("smart-entry-api-style")
                }

                GridRow(alignment: .firstTextBaseline) {
                    Text(L("API prefix"))
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("https://api.openai.com/v1", text: endpointBinding)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel(L("API prefix"))
                            .accessibilityIdentifier("smart-entry-endpoint")
                            .focused($endpointFocused)
                            .onChange(of: endpointFocused) { _, focused in
                                if !focused { model.commitEndpoint() }
                            }
                            .onSubmit {
                                model.commitEndpoint()
                                endpointFocused = false
                            }
                        addressFeedback
                    }
                }

                GridRow(alignment: .firstTextBaseline) {
                    Text(L("API key"))
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 4) {
                            if revealKey {
                                TextField(keyPlaceholder, text: keyBinding)
                                    .textFieldStyle(.roundedBorder)
                                    .accessibilityLabel(L("API key"))
                                    .accessibilityIdentifier("smart-entry-api-key")
                            } else {
                                SecureField(keyPlaceholder, text: keyBinding)
                                    .textFieldStyle(.roundedBorder)
                                    .accessibilityLabel(L("API key"))
                                    .accessibilityIdentifier("smart-entry-api-key")
                            }

                            Button {
                                revealKey.toggle()
                            } label: {
                                Image(systemName: revealKey ? "eye.slash" : "eye")
                                    .frame(width: 24, height: 22)
                            }
                            .buttonStyle(.borderless)
                            .disabled(model.draft.apiKey.isEmpty)
                            .accessibilityLabel(revealKey ? L("Hide API key") : L("Show API key"))
                            .help(revealKey ? L("Hide API key") : L("Show API key"))
                            .accessibilityIdentifier("smart-entry-api-key-visibility")
                        }
                        if let notice = keyStatusNotice {
                            noticeView(notice)
                        }
                        HStack(spacing: 12) {
                            if model.keyIsBoundToOtherService {
                                Button(L("Use This Key for This Service")) {
                                    model.confirmPendingKeyForCurrentService()
                                }
                                .buttonStyle(.link)
                            } else if model.canReuseSavedKey {
                                Button(L("Use Saved Key for This Service")) {
                                    revealKey = false
                                    model.reuseSavedAPIKey()
                                }
                                .buttonStyle(.link)
                            }
                            if model.hasStoredKey, model.draft.pendingAPIKey.isEmpty {
                                Button(L("Remove Key"), role: .destructive) {
                                    confirmRemoveKey = true
                                }
                                .buttonStyle(.link)
                                .accessibilityIdentifier("smart-entry-remove-key")
                            }
                        }
                    }
                }

                GridRow(alignment: .firstTextBaseline) {
                    Text(L("Model"))
                    VStack(alignment: .leading, spacing: 6) {
                        modelControls
                        if model.isModelListVisible {
                            modelList
                        }
                        if let notice = model.modelNotice {
                            noticeView(notice)
                                .accessibilityIdentifier("smart-entry-model-status")
                        } else if let summary = model.modelSummary {
                            Text(summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("smart-entry-model-status")
                        }
                    }
                }
            }

            Divider()
            footer
        }
    }

    private var endpointBinding: Binding<String> {
        Binding(
            get: { model.draft.endpoint },
            set: { value in
                revealKey = false
                confirmRemoveKey = false
                model.setEndpoint(value)
            }
        )
    }

    private var keyBinding: Binding<String> {
        Binding(
            get: { model.draft.apiKey },
            set: { value in
                confirmRemoveKey = false
                model.setAPIKey(value)
            }
        )
    }

    private var modelBinding: Binding<String> {
        Binding(
            get: { model.draft.model },
            set: { value in
                model.setModel(value)
            }
        )
    }

    @ViewBuilder private var addressFeedback: some View {
        if let error = model.endpointError {
            if error == .emptyAddress {
                Text(L("Enter an API prefix, for example https://api.openai.com/v1."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("smart-entry-endpoint-error")
            }
        } else if let endpoint = model.resolvedEndpoint {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Label(
                        networkStatusText(for: endpoint),
                        systemImage: endpoint.usesHTTP ? "network" : "lock.fill"
                    )
                    .foregroundStyle(endpoint.usesHTTP ? Color.orange : Color.secondary)
                    Spacer(minLength: 8)
                    Button {
                        showRequestURLs.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Text(L("Request URLs"))
                            Image(systemName: showRequestURLs ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                        }
                    }
                    .buttonStyle(.link)
                    .accessibilityIdentifier("smart-entry-request-urls")
                }
                .font(.caption)

                if showRequestURLs {
                    VStack(alignment: .leading, spacing: 3) {
                        pathLine(method: "POST", url: endpoint.generationURL.absoluteString)
                        pathLine(method: "GET", url: endpoint.modelsURL.absoluteString)
                    }
                    .textSelection(.enabled)
                    .accessibilityIdentifier("smart-entry-request-paths")
                }
            }
        }
    }

    private var modelControls: some View {
        HStack(spacing: 6) {
            TextField(L("Model ID"), text: modelBinding)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(L("Model"))
                .accessibilityIdentifier("smart-entry-model")
                .focused($modelFocused)
                .onSubmit {
                    if model.isModelListVisible {
                        model.confirmHighlightedModel()
                    } else {
                        model.commitEndpoint()
                    }
                }
                .onMoveCommand { direction in
                    guard model.isModelListVisible else { return }
                    switch direction {
                    case .up:
                        model.moveModelHighlight(-1)
                    case .down:
                        model.moveModelHighlight(1)
                    default:
                        break
                    }
                }
                .onExitCommand {
                    model.dismissModelList()
                }

            if !model.modelOptions.isEmpty {
                Button {
                    modelFocused = true
                    model.toggleModelList()
                } label: {
                    Image(systemName: model.isModelListVisible ? "chevron.up" : "chevron.down")
                        .frame(width: 20, height: 22)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(model.isModelListVisible ? L("Hide model list") : L("Show model list"))
                .help(model.isModelListVisible ? L("Hide model list") : L("Show model list"))
                .accessibilityIdentifier("smart-entry-model-list-toggle")
            }

            Button {
                revealKey = false
                confirmRemoveKey = false
                model.loadOrCancelModels()
            } label: {
                HStack(spacing: 5) {
                    if model.isModelListLoading {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: model.hasAttemptedModelLoad ? "arrow.clockwise" : "arrow.down.circle")
                    }
                    Text(model.loadModelsButtonTitle)
                }
            }
            .disabled(!model.isModelListLoading && (!model.canContactService || model.isTesting))
            .accessibilityIdentifier("smart-entry-load-models")
        }
    }

    private var modelList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if model.filteredModelOptions.isEmpty {
                    Text(L("No models match this ID. You can still enter and test it."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(model.filteredModelOptions, id: \.self) { option in
                        modelOptionRow(option)
                    }
                }
            }
            .padding(4)
        }
        .frame(maxHeight: 168)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Available models"))
        .accessibilityIdentifier("smart-entry-model-list")
    }

    private func modelOptionRow(_ option: String) -> some View {
        let isSelected = option == model.draft.trimmedModel
        let isHighlighted = option == model.highlightedModelID
        let foreground = isHighlighted ? Color(nsColor: .selectedControlTextColor) : Color.primary
        let background = isHighlighted
            ? Color(nsColor: .selectedContentBackgroundColor)
            : (isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
        return Button {
            model.chooseModel(option)
            DispatchQueue.main.async {
                modelFocused = true
            }
        } label: {
            HStack(spacing: 6) {
                Group {
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .semibold))
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 14, height: 14)
                Text(option)
                    .font(.system(size: 12.5))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(background))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSelected ? LF("%@, selected", option) : option)
        .accessibilityIdentifier("smart-entry-model-option")
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Testing sends a fictional meeting. Recognition sends the text you confirm and date context. Screenshots and existing calendar items stay on this Mac. Your provider sets fees and retention."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 9) {
                Spacer(minLength: 0)
                Button {
                    revealKey = false
                    confirmRemoveKey = false
                    model.testOrCancelConnection()
                } label: {
                    HStack(spacing: 5) {
                        if model.isTesting {
                            ProgressView().controlSize(.small)
                        }
                        Text(model.isTesting ? L("Cancel Test") : L("Test Connection"))
                    }
                }
                .disabled(!model.isTesting && (!model.canTestConnection || model.isModelListLoading))
                .accessibilityIdentifier("smart-entry-test-connection")

                Button {
                    revealKey = false
                    confirmRemoveKey = false
                    model.saveConfiguration()
                } label: {
                    Text(saveButtonTitle)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canSaveConfiguration)
                .accessibilityIdentifier("smart-entry-save-config")
            }
            if let result = model.result {
                noticeView(result)
                    .accessibilityIdentifier("smart-entry-result")
            }
        }
    }

    private var saveButtonTitle: String {
        if model.hasUnsavedChanges { return L("Save Configuration") }
        if model.resolvedEndpoint != nil, store.validatedEndpoint != nil {
            return L("Saved")
        }
        return L("Save Configuration")
    }

    private var keyPlaceholder: String {
        if model.hasStoredKey {
            return L("Saved in Keychain. Enter a new key to replace it.")
        }
        if model.resolvedEndpoint?.isLoopback == true {
            return L("Optional for local services")
        }
        return L("Enter API key")
    }

    private var keyStatusNotice: SmartEntrySettingsNotice? {
        if model.endpointError != nil {
            guard !model.draft.pendingAPIKey.isEmpty else { return nil }
            return SmartEntrySettingsNotice(
                kind: .info,
                message: L("The key stays in this draft until the API prefix is valid.")
            )
        }
        if model.keyIsBoundToOtherService {
            return SmartEntrySettingsNotice(
                kind: .warning,
                message: L("The service changed. The entered key has not been used for this service.")
            )
        }
        if !model.draft.pendingAPIKey.isEmpty {
            if model.hasStoredKey {
                return SmartEntrySettingsNotice(
                    kind: .info,
                    message: L("A new key will be used for loading and testing. Save Configuration to replace the stored key.")
                )
            }
            return SmartEntrySettingsNotice(
                kind: .info,
                message: L("A new key will be used for loading and testing. Save Configuration to store it in the keychain.")
            )
        }
        if model.hasStoredKey {
            return SmartEntrySettingsNotice(
                kind: .info,
                message: L("A key is stored in the macOS keychain for this service.")
            )
        }
        if model.resolvedEndpoint?.isLoopback == true {
            return SmartEntrySettingsNotice(
                kind: .info,
                message: L("This local service does not require a key unless it is configured to use one.")
            )
        }
        return SmartEntrySettingsNotice(
            kind: .info,
            message: L("Enter a key to load models, test, or save this service.")
        )
    }

    private func networkStatusText(for endpoint: SmartEntryCustomEndpoint) -> String {
        if endpoint.usesHTTP {
            return L("Local HTTP · Not encrypted")
        }
        if endpoint.isLoopback {
            return L("Local HTTPS")
        }
        return "HTTPS"
    }

    private func pathLine(method: String, url: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(method)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .leading)
            Text(url)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func noticeView(_ notice: SmartEntrySettingsNotice) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: iconName(for: notice.kind))
                .foregroundStyle(color(for: notice.kind))
                .accessibilityHidden(true)
            Text(notice.message)
                .font(.caption)
                .foregroundStyle(notice.kind == .info ? Color.secondary : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    private func iconName(for kind: SmartEntrySettingsNotice.Kind) -> String {
        switch kind {
        case .info:
            return "info.circle"
        case .success:
            return "checkmark.circle.fill"
        case .warning:
            return "exclamationmark.triangle.fill"
        case .error:
            return "xmark.octagon.fill"
        }
    }

    private func color(for kind: SmartEntrySettingsNotice.Kind) -> Color {
        switch kind {
        case .info:
            return .secondary
        case .success:
            return .green
        case .warning:
            return .orange
        case .error:
            return .red
        }
    }

    private func updateAvailability() {
        if store.provider == .onDeviceAI {
            availability = SmartEntryOnDeviceAnalyzer.availability()
        }
    }
}
