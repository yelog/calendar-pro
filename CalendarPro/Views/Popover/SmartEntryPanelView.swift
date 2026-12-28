import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SmartEntryPanelView: View {
    @StateObject private var model: SmartEntryPanelModel
    @ObservedObject private var settings: SmartEntrySettingsStore
    @State private var showOriginal = false
    @State private var dropTarget = false
    @State private var availability = SmartEntryOnDeviceAvailability.modelNotReady
    @FocusState private var inputFocused: Bool
    private let maximumHeight: CGFloat
    private let onPreferredHeightChange: ((CGFloat) -> Void)?
    private let onDraftChange: ((Bool) -> Void)?
    private let returnsToComposer: Bool
    private let session: CalendarItemComposerSession?

    init(
        model: SmartEntryPanelModel,
        maximumHeight: CGFloat,
        onDraftChange: ((Bool) -> Void)? = nil,
        onPreferredHeightChange: @escaping (CGFloat) -> Void
    ) {
        _model = StateObject(wrappedValue: model)
        settings = model.settingsStore.smartEntry
        self.maximumHeight = maximumHeight
        self.onPreferredHeightChange = onPreferredHeightChange
        self.onDraftChange = onDraftChange
        returnsToComposer = false
        session = nil
    }

    init(
        context: SmartEntryContext,
        selectedDate: Date,
        calendar: Calendar,
        eventCalendars: [String],
        reminderCalendars: [String],
        session: CalendarItemComposerSession,
        onPreferredHeightChange: ((CGFloat) -> Void)?,
        onDraftChange: ((Bool) -> Void)? = nil,
        onCancel: @escaping () -> Void,
        onFinish: @escaping () -> Void
    ) {
        self.maximumHeight = session.maximumHeight
        self.onPreferredHeightChange = onPreferredHeightChange
        self.onDraftChange = onDraftChange
        self.session = session
        returnsToComposer = context.input == nil
        settings = context.settings.smartEntry
        _model = StateObject(wrappedValue: SmartEntryPanelModel(
            selectedDate: selectedDate,
            input: context.input,
            calendar: calendar,
            settingsStore: context.settings,
            gateway: EventKitSmartEntryCalendarGateway(
                eventService: context.eventService,
                preferredEventCalendarIDs: eventCalendars,
                preferredReminderCalendarIDs: reminderCalendars
            ),
            analysisService: SmartEntryAnalysisService(settingsStore: context.settings.smartEntry),
            onOpenSettings: {
                NSApp.sendAction(#selector(AppDelegate.openSmartEntrySettings), to: nil, from: nil)
            },
            onDataChanged: context.onDataChanged,
            onLocateDate: context.onLocateDate,
            onCancel: onCancel,
            onFinish: onFinish
        ))
    }

    var body: some View {
        ComposerSurface(
            maximumHeight: maximumHeight,
            onPreferredHeightChange: onPreferredHeightChange,
            header: header.disabled(busy || model.confirmation != nil),
            content: content.disabled(busy || model.confirmation != nil),
            footer: footer
        )
        .environment(\.calendar, model.calendar)
        .environment(\.timeZone, model.calendar.timeZone)
        .environment(\.locale, AppLocalization.locale)
        .onAppear {
            session?.smartEntry = model
            model.start()
        }
        .onChange(of: model.hasUnfinishedContent || busy, initial: true) { _, changed in
            onDraftChange?(changed)
        }
        // A temporarily ordered-out composer still owns its in-memory review, including pasted input.
        .onDisappear { if session?.isSuspended != true { model.endSession() } }
        .onChange(of: settings.provider, initial: true) { _, _ in updateAvailability() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            updateAvailability()
            model.refreshCatalog()
        }
        .onExitCommand(perform: escape)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("smart-entry-panel")
    }

    private var busy: Bool { model.isCreating || model.isUndoing }
    private var unavailable: Bool { settings.provider == .onDeviceAI && !availability.isAvailable }
    private var hasInput: Bool { !model.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var needsSetup: Bool { settings.provider == .customAI && !settings.isCustomServiceConfigured }
    private var finished: Bool { model.hasAnyCompletedCreation && model.selectedUncreatedDrafts.isEmpty }

    private func updateAvailability() {
        if settings.provider == .onDeviceAI { availability = model.analysisService.onDeviceAvailability() }
    }

    private func escape() {
        guard !busy, !SmartEntryInput.isComposingText else { return }
        if model.confirmation != nil {
            model.cancelConfirmation()
        } else if model.isAnalyzing {
            model.stopAnalysis()
        } else if model.isRecognizingText {
            model.removeImage()
        } else {
            collapse()
        }
    }

    private func collapse() {
        if let session { session.onCollapse() } else { model.requestClose() }
    }

    private var discardButton: some View {
        Button(L("Discard…"), action: model.requestClose)
            .accessibilityIdentifier("smart-entry-request-discard")
    }

    private var header: some View {
        HStack(spacing: 8) {
            if model.canGoBack && (model.stage == .review || returnsToComposer) {
                Button {
                    if model.stage == .review { model.requestBackToInput() } else { model.requestClose() }
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 20, height: 28)
                        .contentShape(Rectangle())
                        .themeControlGlass(interactive: true, in: Circle())
                }
                .buttonStyle(.plain).accessibilityLabel(L("Back"))
            }
            Text(L("Smart Entry"))
                .font(.system(size: 17, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 2)
            let provider = model.analysisProvider ?? settings.provider
            Button(action: model.onOpenSettings) {
                Label(provider.shortTitle, systemImage: provider == .customAI ? "network" : "laptopcomputer")
            }
            .font(.system(size: 12))
            .buttonStyle(.link)
            .help(model.analysisDestinationHost ?? L("Smart Entry Settings"))
            .accessibilityIdentifier("smart-entry-settings-button")
            Button(action: collapse) {
                Image(systemName: "xmark")
                    .frame(width: 24, height: 28)
                    .contentShape(Rectangle())
                    .themeControlGlass(interactive: true, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.hasUnfinishedContent ? L("Close and Keep Draft") : L("Close"))
            .accessibilityIdentifier("smart-entry-close")
        }
        .themeGlassGroup()
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.stage {
            case .input: input
            case .review: review
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.system(size: 13))
    }

    @ViewBuilder private var input: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                if model.inputText.isEmpty {
                    Text(L("Paste a message, type an arrangement, or drop a screenshot here."))
                        .foregroundStyle(.secondary).padding(.horizontal, 5).padding(.top, 1)
                        .allowsHitTesting(false)
                }
                TextEditor(text: Binding(get: { model.inputText }, set: model.updateInputText))
                    .scrollContentBackground(.hidden)
                    .focused($inputFocused)
                    .onAppear { DispatchQueue.main.async { inputFocused = true } }
                    .onPasteCommand(of: [.image]) { model.accept(.drop($0)) }
                    .accessibilityLabel(L("Message text"))
                    .accessibilityIdentifier("smart-entry-text")
            }
            .frame(height: 136)
            .padding(8)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                if inputFocused || dropTarget {
                    RoundedRectangle(cornerRadius: 9).strokeBorder(Color.accentColor.opacity(0.75), lineWidth: dropTarget ? 2 : 1)
                        .allowsHitTesting(false)
                }
            }
            HStack {
                Button(action: model.pasteFromPasteboard) { Label(L("Paste"), systemImage: "doc.on.clipboard") }
                Button(action: chooseImage) { Label(L("Choose Screenshot…"), systemImage: "photo") }
                Spacer()
                if model.isRecognizingText || model.isAnalyzing { ProgressView().controlSize(.small) }
            }
            .controlSize(.small)
            if let preview = model.imagePreview {
                HStack {
                    Image(nsImage: preview).resizable().scaledToFit().frame(maxWidth: 92, maxHeight: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .accessibilityLabel(L("Screenshot"))
                    Spacer()
                    Button(L("Remove Screenshot"), action: model.removeImage).buttonStyle(.link)
                }
            }
        }
        .disabled(model.isAnalyzing)
        .onDrop(of: [.image], isTargeted: $dropTarget) { providers in
            model.accept(.drop(providers))
            return true
        }
        if let notice = model.inputNotice { hint(notice) }
        if let notice = model.imageNotice { hint(notice, color: .red) }
        if unavailable {
            hint(availability.explanation, color: .orange)
        } else if settings.provider == .customAI {
            if settings.isCustomServiceConfigured, let endpoint = settings.validatedEndpoint {
                Label(endpoint.origin, systemImage: "network").font(.callout).textSelection(.enabled)
                if endpoint.usesHTTP {
                    hint(L("Local HTTP is not encrypted. Use it only for services you trust."), color: .orange)
                }
                hint(L("Only the text above and date context will be sent. Check for private details first."))
                if model.inputText.range(of: #"验证码|校验码|(?i:passcode|verification code)|\b\d{4,6}\b|1[3-9]\d{9}"#, options: .regularExpression) != nil {
                    hint(L("This may contain a code or phone number. Remove it before sending."), color: .orange)
                }
            } else {
                hint(L("Set up a custom AI service in Settings, or use Basic Recognition on this Mac."))
            }
        } else {
            hint(L("Processed on this Mac. Review drafts before anything is saved."))
        }
        if let error = model.analysisError { hint(error, color: .red) }
        if settings.provider != .basic && !model.isAnalyzing {
            Button(L("Use Basic Recognition"), action: model.analyzeUsingBasicRecognition)
                .buttonStyle(.link).disabled(!hasInput || model.isRecognizingText)
        }
    }

    private func chooseImage() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.image]
        picker.allowsMultipleSelection = false
        picker.canChooseDirectories = false
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            model.attachImageData(try file.read(upToCount: SmartEntryImageValidator.maximumByteCount + 1) ?? Data())
        } catch {
            model.attachImageData(Data())
        }
    }

    @ViewBuilder private var review: some View {
        if hasInput {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(L("Original message"), systemImage: "text.bubble").foregroundStyle(.secondary)
                    Spacer()
                    Button(showOriginal ? L("Collapse") : L("Expand")) { showOriginal.toggle() }
                    if model.canGoBack { Button(L("Edit Text"), action: model.requestBackToInput) }
                }
                .buttonStyle(.link).font(.system(size: 12))
                Text(highlightedMessage)
                    .lineLimit(showOriginal ? nil : 3)
                    .textSelection(.enabled)
                    .lineSpacing(3)
            }
            .padding(10)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
        }
        if model.canAcknowledgeOverflow {
            Button(L("Review Only the First 3"), action: model.acknowledgeOverflow).buttonStyle(.link)
        }
        if model.messageDateNeeded || model.messageDate != nil {
            VStack(alignment: .leading, spacing: 6) {
                if model.messageDateNeeded { hint(L("When was this message sent?"), color: .orange) }
                HStack {
                    Text(L("Message date")).foregroundStyle(.secondary)
                    CalendarComposerDateButton(
                        title: L("Message date"), date: model.messageDate ?? model.selectedDate,
                        calendar: model.calendar, onSelectDate: model.setMessageDate
                    )
                    if model.messageDateNeeded {
                        Button(L("Confirm")) { model.setMessageDate(model.selectedDate) }.controlSize(.small)
                    }
                }
            }
            .disabled(model.hasAnyCompletedCreation && !model.messageDateNeeded)
        }
        if model.inputText.range(of: #"提前.{0,8}(?:通知|提醒)|(?:会|开始)前.{0,8}(?:通知|提醒)|(?i:notify me|alert me)"#, options: .regularExpression) != nil {
            hint(L("No notification alarm will be added."), color: .orange)
        }
        ForEach(model.drafts) { draft in
            if draft.sourceIndex > 0 { Divider() }
            SmartEntryDraftView(model: model, draft: draft)
        }
        if let notice = model.sourceNotice { hint(notice, color: .orange) }
        if let notice = model.undoNotice { hint(notice) }
    }

    private var highlightedMessage: AttributedString {
        var text = AttributedString(model.inputText)
        for draft in model.drafts where !draft.sourceExcerpt.isEmpty {
            guard let segment = text.range(of: draft.sourceExcerpt) else { continue }
            for match in draft.sourceExcerpt.matches(of: #/(?:\d{1,2}\s*月\s*\d{1,2}\s*日|(?:下|本)?周[一二三四五六日天]|明天|今天|(?:上午|下午)?\s*\d{1,2}\s*(?:[:：]\d{2}|点半?))/#) {
                if let range = text[segment].range(of: String(match.output)) {
                    text[range].foregroundColor = draft.kind == .event ? .blue : .purple
                    text[range].inlinePresentationIntent = .stronglyEmphasized
                }
            }
        }
        return text
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let confirmation = model.confirmation {
                Divider()
                Text(confirmation == .returnToInput ? L("Discard draft edits and return to the message?") : L("Discard unsaved content? Saved items will stay."))
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(L("Keep Editing"), action: model.cancelConfirmation)
                    Spacer()
                    Button(L("Discard Drafts"), role: .destructive) { model.confirm(confirmation) }
                        .accessibilityIdentifier("smart-entry-discard")
                }
            } else if model.stage == .input {
                Divider()
                HStack {
                    Button(L("Fill Manually"), action: model.createManualDraft)
                        .buttonStyle(.link)
                        .disabled(model.isRecognizingText || model.isAnalyzing)
                    Spacer(minLength: 4)
                    if model.hasUnfinishedContent && !model.isAnalyzing { discardButton }
                    if model.isAnalyzing {
                        Button(L("Stop"), action: model.stopAnalysis)
                    } else {
                        Button(settings.provider == .customAI && !needsSetup ? L("Send Text and Recognize") : model.analyzeButtonTitle) {
                            guard !SmartEntryInput.isComposingText else { return }
                            if needsSetup { model.onOpenSettings() } else { model.analyze() }
                        }
                        .keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(.borderedProminent)
                        .disabled((!needsSetup && !hasInput) || model.isRecognizingText || unavailable)
                        .accessibilityIdentifier("smart-entry-analyze")
                    }
                }
            } else {
                reviewActions.disabled(busy)
            }
        }
        .font(.system(size: 13))
    }

    @ViewBuilder private var reviewActions: some View {
        if !finished {
            revision
            if let reason = model.createBlockReason { hint(reason) }
        }
        if model.undoableCreatedCount > 0 {
            Button(L("Undo Creation"), action: model.undoCreatedItems)
                .buttonStyle(.link).accessibilityIdentifier("smart-entry-undo")
        }
        Divider()
        HStack(spacing: 6) {
            Label(model.calendar.timeZone.identifier, systemImage: "globe")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                .help(model.calendar.timeZone.identifier)
            Spacer(minLength: 2)
            if !finished { discardButton }
            Button(model.createButtonTitle) {
                if finished { model.requestClose() } else { model.createSelectedDrafts() }
            }
            .fixedSize()
            .buttonStyle(.borderedProminent)
            .disabled(!finished && !model.canCreate)
            .accessibilityIdentifier("smart-entry-create")
        }
    }

    @ViewBuilder private var revision: some View {
        HStack(spacing: 6) {
            Image(systemName: "pencil").foregroundStyle(.secondary)
            TextField(L("Edit drafts in one sentence…"), text: $model.revisionText)
                .textFieldStyle(.plain).onSubmit(applyRevision)
                .accessibilityIdentifier("smart-entry-instruction")
            if !model.revisionText.isEmpty {
                Button { model.revisionText = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .foregroundStyle(.secondary).accessibilityLabel(L("Clear"))
            }
            Button(action: applyRevision) {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 21))
            }
            .foregroundStyle(Color.accentColor)
            .disabled(model.revisionText.isEmpty)
            .accessibilityLabel(L("Apply Edit"))
        }
        .buttonStyle(.plain)
        .padding(8)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
        if !model.revisionText.isEmpty && model.selectedUncreatedDrafts.count > 1 {
            Picker(L("Edit"), selection: $model.revisionTargetID) {
                Text(L("Match by title")).tag(UUID?.none)
                ForEach(model.selectedUncreatedDrafts) { draft in
                    Text(draft.title).lineLimit(1).tag(Optional(draft.id))
                }
            }
            .controlSize(.small)
            .onChange(of: model.revisionTargetID) { _, _ in
                if model.revisionAmbiguity != nil { applyRevision() }
            }
        }
        if let error = model.revisionError {
            hint(error, color: .orange)
            if let ambiguity = model.revisionAmbiguity {
                SmartEntryHourButtons(hour: ambiguity.ambiguousHour, action: model.resolveRevisionAmbiguity)
            }
        } else if let change = model.lastRevision {
            HStack {
                Text(change.summary).lineLimit(2).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Button(L("Undo Edit"), action: model.undoLastRevision).buttonStyle(.link).fixedSize()
            }
            .font(.caption)
        } else if model.revisionText.isEmpty {
            hint(L("Try “推迟 30 分钟”. Edits stay on this Mac."))
        }
    }

    private func applyRevision() {
        if !SmartEntryInput.isComposingText { model.applyRevision() }
    }

    private func hint(_ text: String, color: Color = .secondary) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}
