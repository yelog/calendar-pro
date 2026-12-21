import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

enum SmartEntryInput {
    case empty
    case text(String)
    case image(Data)
    case drop([NSItemProvider])
    case multiple

    @MainActor static var isComposingText: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextInputClient)?.hasMarkedText() == true
    }

    static func paste(from pasteboard: NSPasteboard) -> SmartEntryInput? {
        if (pasteboard.pasteboardItems?.count ?? 0) > 1 { return .multiple }
        if let data = SmartEntryPasteboardReader.imageData(from: pasteboard) { return .image(data) }
        if let text = pasteboard.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .text(text)
        }
        return nil
    }
}

struct SmartEntryContext {
    let input: SmartEntryInput?
    let eventService: EventService
    let settings: SettingsStore
    let onDataChanged: () -> Void
    let onLocateDate: (Date) -> Void
}

enum SmartEntryPanelStage: Equatable {
    case input
    case review
}

enum SmartEntryConfirmation: Equatable {
    case discardAndClose
    case returnToInput
    case locate(Date)
}

struct SmartEntryRevisionAmbiguity: Equatable {
    let targetID: UUID
    let ambiguousHour: SmartEntryAmbiguousHour
}

@MainActor
final class SmartEntryPanelModel: ObservableObject {
    @Published var stage: SmartEntryPanelStage = .input
    @Published var inputText: String
    @Published private(set) var imageData: Data?
    @Published private(set) var imagePreview: NSImage?
    @Published private(set) var isRecognizingText = false
    @Published private(set) var isAnalyzing = false
    @Published private(set) var isCheckingConflicts = false
    @Published private(set) var isCreating = false
    @Published private(set) var isUndoing = false
    @Published private(set) var drafts: [SmartEntryDraft] = []
    @Published private(set) var overflowCount = 0
    @Published private(set) var overflowAcknowledged = false
    @Published private(set) var messageDate: Date?
    @Published private(set) var messageDateIsUserProvided = false
    @Published private(set) var conflicts: [UUID: [SmartEntryConflict]] = [:]
    @Published private(set) var catalog: SmartEntrySourceCatalog
    @Published private(set) var createdRecords: [SmartEntryCreatedRecord] = []
    @Published private(set) var creationErrors: [UUID: String] = [:]
    @Published private(set) var undoIssues: [UUID: String] = [:]
    @Published private(set) var lastRevision: SmartEntryRevisionRecord?
    @Published var revisionText = "" {
        didSet {
            revisionAmbiguity = nil
            revisionError = nil
        }
    }
    @Published var revisionTargetID: UUID?
    @Published private(set) var revisionError: String?
    @Published private(set) var revisionAmbiguity: SmartEntryRevisionAmbiguity?
    @Published private(set) var analysisError: String?
    @Published private(set) var inputNotice: String?
    @Published private(set) var imageNotice: String?
    @Published private(set) var analysisProvider: SmartEntryProvider?
    @Published private(set) var analysisDestinationHost: String?
    @Published private(set) var sourceNotice: String?
    @Published private(set) var undoNotice: String?
    @Published var confirmation: SmartEntryConfirmation?

    let selectedDate: Date
    let calendar: Calendar
    let settingsStore: SettingsStore
    let gateway: any SmartEntryCalendarGateway
    let analysisService: any SmartEntryAnalysisProviding
    let onOpenSettings: () -> Void
    let onDataChanged: () -> Void
    let onLocateDate: (Date) -> Void
    let onCancel: () -> Void
    let onFinish: () -> Void

    private let nowProvider: () -> Date
    private var didStart = false
    private var didEnd = false
    private var analysisTask: Task<Void, Never>?
    private var ocrTask: Task<Void, Never>?
    private var conflictTask: Task<Void, Never>?
    private var creationTask: Task<Void, Never>?
    private var undoTask: Task<Void, Never>?
    private var analysisRequestID = UUID()
    private var ocrRequestID = UUID()
    private var conflictRequestID = UUID()
    private var lastExtraction: SmartEntryExtraction?
    private var defaultUnselectedDuplicateIDs = Set<UUID>()
    private var initialInput: SmartEntryInput?
    private var dropProgress: Progress?
    private var containsScreenshotText = false
    private var isConnecting = false
    private var preferencesSubscription: AnyCancellable?

    init(
        selectedDate: Date,
        input: SmartEntryInput? = nil,
        calendar: Calendar,
        settingsStore: SettingsStore,
        gateway: any SmartEntryCalendarGateway,
        analysisService: any SmartEntryAnalysisProviding,
        nowProvider: @escaping () -> Date = Date.init,
        onOpenSettings: @escaping () -> Void = {},
        onDataChanged: @escaping () -> Void = {},
        onLocateDate: @escaping (Date) -> Void = { _ in },
        onCancel: @escaping () -> Void,
        onFinish: @escaping () -> Void
    ) {
        self.selectedDate = selectedDate
        self.calendar = CalendarItemDateResolver.snapshot(calendar)
        self.settingsStore = settingsStore
        self.gateway = gateway
        self.analysisService = analysisService
        self.nowProvider = nowProvider
        self.onOpenSettings = onOpenSettings
        self.onDataChanged = onDataChanged
        self.onLocateDate = onLocateDate
        self.onCancel = onCancel
        self.onFinish = onFinish
        self.inputText = ""
        self.catalog = gateway.sourceCatalog()
        self.initialInput = input
        preferencesSubscription = settingsStore.smartEntry.objectWillChange.sink { [weak self] in
            self?.stopAnalysis()
            self?.analysisError = nil
        }
    }

    deinit {
        analysisTask?.cancel()
        ocrTask?.cancel()
        conflictTask?.cancel()
        creationTask?.cancel()
        undoTask?.cancel()
    }

    func start() {
        guard !didStart else { return }
        didStart = true
        refreshCatalog()
        if let initialInput {
            self.initialInput = nil
            accept(initialInput)
        }
    }

    func stopAnalysis() {
        analysisTask?.cancel()
        analysisRequestID = UUID()
        isAnalyzing = false
    }

    func refreshCatalog() {
        gateway.refreshSources()
        let updated = gateway.sourceCatalog()
        guard updated != catalog else { return }
        catalog = updated
        sourceNotice = nil
        assignMissingSources(catalog: updated)
        scheduleConflictCheck()
    }

    func updateInputText(_ text: String) {
        if isAnalyzing { stopAnalysis() }
        inputNotice = nil
        if text.isEmpty {
            containsScreenshotText = false
            messageDateIsUserProvided = false
            messageDate = nil
        }
        inputText = text
        analysisError = nil
    }

    func pasteFromPasteboard() {
        guard stage == .input, !isAnalyzing else { return }
        if let content = SmartEntryInput.paste(from: .general) {
            accept(content)
        } else {
            inputNotice = L("The clipboard has no text or image.")
        }
    }

    func accept(_ input: SmartEntryInput) {
        guard stage == .input, !isAnalyzing else { return }
        switch input {
        case .empty:
            break
        case .text(let text):
            updateInputText(inputText.isEmpty ? text : inputText + "\n" + text)
        case .image(let data):
            attachImageData(data)
        case .multiple:
            imageNotice = L("Add one screenshot at a time.")
        case .drop(let providers):
            guard providers.count == 1, let provider = providers.first else {
                accept(.multiple)
                return
            }
            removeImage()
            isRecognizingText = true
            let requestID = ocrRequestID
            dropProgress = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, _ in
                Task { @MainActor in
                    guard let self, requestID == self.ocrRequestID else { return }
                    self.isRecognizingText = false
                    self.dropProgress = nil
                    self.attachImageData(data ?? Data())
                }
            }
        }
    }

    func attachImageData(_ data: Data) {
        guard stage == .input, !isAnalyzing else { return }
        messageDateIsUserProvided = false
        messageDate = nil
        do {
            _ = try SmartEntryImageValidator.validate(data)
            guard let preview = NSImage(data: data) else {
                throw SmartEntryImageError.unsupportedFormat
            }
            dropProgress?.cancel()
            ocrTask?.cancel()
            ocrRequestID = UUID()
            let requestID = ocrRequestID
            imageData = data
            imagePreview = preview
            imageNotice = nil
            inputNotice = L("Recognizing text on this Mac…")
            isRecognizingText = true
            analysisError = nil

            ocrTask = Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let recognized = try await analysisService.recognizeText(in: data)
                    guard ocrRequestID == requestID, !Task.isCancelled else { return }
                    isRecognizingText = false
                    containsScreenshotText = true
                    appendRecognizedText(recognized)
                    inputNotice = L("Text recognized on this Mac. You can edit it before generating drafts.")
                } catch let error as SmartEntryImageError {
                    guard ocrRequestID == requestID, !Task.isCancelled else { return }
                    isRecognizingText = false
                    imageNotice = error.errorDescription
                    inputNotice = nil
                } catch {
                    guard ocrRequestID == requestID, !Task.isCancelled else { return }
                    isRecognizingText = false
                    imageNotice = L("Could not recognize text from this screenshot. You can type or edit the text manually.")
                    inputNotice = nil
                }
            }
        } catch let error as SmartEntryImageError {
            imageNotice = error.errorDescription
        } catch {
            imageNotice = SmartEntryImageError.unsupportedFormat.errorDescription
        }
    }

    func removeImage() {
        dropProgress?.cancel()
        dropProgress = nil
        ocrTask?.cancel()
        ocrRequestID = UUID()
        imageData = nil
        imagePreview = nil
        isRecognizingText = false
        imageNotice = nil
        inputNotice = inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil
            : L("Screenshot removed. Recognized text stays editable.")
    }

    func analyze() {
        guard stage == .input, !isAnalyzing, !isRecognizingText else { return }
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            analysisError = L("Enter text or add a screenshot first.")
            return
        }
        analysisError = nil
        inputNotice = nil
        let requestID = UUID()
        analysisRequestID = requestID
        isAnalyzing = true
        let context = makeAnalysisContext()

        analysisTask?.cancel()
        analysisTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, analysisRequestID == requestID else { return }
            do {
                let outcome = try await analysisService.analyze(text: text, context: context)
                guard analysisRequestID == requestID, !Task.isCancelled else { return }
                isAnalyzing = false
                applyAnalysisOutcome(outcome)
            } catch let error as SmartEntryAIError {
                guard analysisRequestID == requestID, !Task.isCancelled else { return }
                isAnalyzing = false
                analysisError = error.errorDescription
            } catch is CancellationError {
                guard analysisRequestID == requestID else { return }
                isAnalyzing = false
            } catch {
                guard analysisRequestID == requestID, !Task.isCancelled else { return }
                isAnalyzing = false
                analysisError = error.localizedDescription
            }
        }
    }

    func analyzeUsingBasicRecognition() {
        guard stage == .input, !isAnalyzing, !isRecognizingText else { return }
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= SmartEntryPrompt.maximumInputCharacters else {
            analysisError = SmartEntryAIError.inputTooLong.errorDescription
            return
        }
        guard !text.isEmpty else {
            analysisError = L("Enter text or add a screenshot first.")
            return
        }
        analysisError = nil
        let outcome = SmartEntryAnalysisOutcome(
            extraction: SmartEntryBasicExtractor.extract(text),
            provider: .basic,
            destinationHost: nil
        )
        applyAnalysisOutcome(outcome)
        inputNotice = L("Used Basic Recognition on this Mac.")
    }

    func createManualDraft() {
        guard stage == .input, !isAnalyzing, !isRecognizingText else { return }
        analysisError = nil
        let kind: SmartEntryKind = catalog.eventAccess == .ready && catalog.eventSources.isEmpty == false
            ? .event
            : (catalog.reminderAccess == .ready ? .reminder : .event)
        let draft = SmartEntryDraftBuilder.makeManualDraft(
            selectedDate: selectedDate,
            kind: kind,
            catalog: catalog,
            calendar: calendar
        )
        enterReview(
            drafts: [draft],
            extraction: nil,
            overflow: 0,
            provider: nil,
            host: nil
        )
    }

    func connectSource(for kind: SmartEntryKind) {
        guard !isConnecting else { return }
        isConnecting = true
        sourceNotice = L("Requesting access…")
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { isConnecting = false }
            let alreadyDenied = catalog.access(for: kind) == .denied
            if alreadyDenied {
                sourceNotice = permissionMessage(for: kind)
                return
            }
            let granted = await gateway.ensureAccess(for: kind)
            gateway.refreshSources()
            let updated = gateway.sourceCatalog()
            catalog = updated
            assignMissingSources(catalog: updated)
            if granted, updated.access(for: kind) == .ready {
                sourceNotice = nil
                scheduleConflictCheck()
            } else if updated.access(for: kind) == .denied || !granted {
                sourceNotice = permissionMessage(for: kind)
            } else {
                sourceNotice = L("No writable calendar or reminder list is available.")
            }
        }
    }

    func setSelected(_ selected: Bool, for id: UUID) {
        guard !isCreating, !hasCreatedRecord(for: id), let index = index(of: id) else { return }
        drafts[index].selected = selected
        if !selected, revisionTargetID == id { revisionTargetID = nil }
        if !selected, revisionAmbiguity?.targetID == id { revisionAmbiguity = nil }
        if drafts.count > 1 { scheduleConflictCheck() }
    }

    func setTitle(_ title: String, for id: UUID) {
        guard !isCreating, !hasCreatedRecord(for: id), let index = index(of: id) else { return }
        drafts[index].title = title
        drafts[index].markProtected(.title)
        creationErrors.removeValue(forKey: id)
        scheduleConflictCheck(debounce: true)
    }

    func setNotes(_ notes: String, for id: UUID) {
        guard !isCreating, !hasCreatedRecord(for: id), let index = index(of: id) else { return }
        drafts[index].notes = notes
        drafts[index].markProtected(.notes)
    }

    func setKind(_ kind: SmartEntryKind, for id: UUID) {
        guard !isCreating, !hasCreatedRecord(for: id), let index = index(of: id) else { return }
        guard drafts[index].kind != kind else { return }
        var draft = drafts[index]
        draft.kind = kind
        draft.markProtected(.kind)
        if kind == .reminder {
            draft.durationMinutes = nil
            draft.usesDefaultDuration = false
            draft.includesTime = draft.startMinutes != nil
        } else {
            draft.includesTime = true
            if draft.startMinutes != nil, draft.durationMinutes == nil {
                draft.durationMinutes = 60
                draft.usesDefaultDuration = true
            }
        }
        draft.sourceIdentifier = catalog.sources(for: kind).first?.id
        draft.protectedFields.remove(.source)
        drafts[index] = draft
        creationErrors.removeValue(forKey: id)
        scheduleConflictCheck()
    }

    func setDay(_ date: Date, for id: UUID) {
        guard !isCreating, !hasCreatedRecord(for: id), let index = index(of: id) else { return }
        drafts[index].setDay(date, calendar: calendar)
        creationErrors.removeValue(forKey: id)
        scheduleConflictCheck()
    }

    func setIncludesTime(_ includesTime: Bool, for id: UUID) {
        guard !isCreating, !hasCreatedRecord(for: id), let index = index(of: id) else { return }
        guard drafts[index].kind == .reminder else { return }
        drafts[index].includesTime = includesTime
        drafts[index].markProtected(.time)
        if !includesTime {
            drafts[index].ambiguousHour = nil
            drafts[index].dstChoice = nil
        } else if drafts[index].startMinutes == nil {
            drafts[index].startMinutes = 9 * 60
        }
        creationErrors.removeValue(forKey: id)
        scheduleConflictCheck()
    }

    func setStartTime(_ date: Date, for id: UUID) {
        guard !isCreating, !hasCreatedRecord(for: id), let index = index(of: id) else { return }
        let components = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (components.hour ?? 9) * 60 + (components.minute ?? 0)
        drafts[index].includesTime = true
        drafts[index].setStartMinutes(minutes, preserveDuration: true)
        creationErrors.removeValue(forKey: id)
        scheduleConflictCheck()
    }

    func setEndTime(_ date: Date, for id: UUID) {
        guard !isCreating, !hasCreatedRecord(for: id), let index = index(of: id) else { return }
        guard drafts[index].kind == .event, let start = drafts[index].startMinutes else { return }
        let components = calendar.dateComponents([.hour, .minute], from: date)
        let end = (components.hour ?? 10) * 60 + (components.minute ?? 0)
        guard end > start else {
            drafts[index].durationMinutes = nil
            drafts[index].usesDefaultDuration = false
            drafts[index].markProtected(.duration)
            creationErrors.removeValue(forKey: id)
            scheduleConflictCheck()
            return
        }
        drafts[index].setDurationMinutes(end - start)
        creationErrors.removeValue(forKey: id)
        scheduleConflictCheck()
    }

    func setSource(_ sourceID: String?, for id: UUID) {
        guard !isCreating, !hasCreatedRecord(for: id), let index = index(of: id) else { return }
        guard let source = catalog.source(withIdentifier: sourceID),
              catalog.isWritableSource(source, for: drafts[index].kind) else { return }
        drafts[index].sourceIdentifier = source.id
        drafts[index].markProtected(.source)
        creationErrors.removeValue(forKey: id)
        sourceNotice = nil
        scheduleConflictCheck()
    }

    func resolveAmbiguousHour(_ choice: SmartEntryHourChoice, for id: UUID) {
        guard !isCreating, !hasCreatedRecord(for: id), let index = index(of: id) else { return }
        drafts[index].selectAmbiguousHour(choice)
        creationErrors.removeValue(forKey: id)
        scheduleConflictCheck()
    }

    func resolveDaylightSaving(_ choice: SmartEntryDSTChoice, for id: UUID) {
        guard !isCreating, !hasCreatedRecord(for: id), let index = index(of: id) else { return }
        drafts[index].dstChoice = choice
        drafts[index].markProtected(.time)
        creationErrors.removeValue(forKey: id)
        scheduleConflictCheck()
    }

    func setMessageDate(_ date: Date) {
        guard stage == .review, !isCreating else { return }
        messageDate = calendar.startOfDay(for: date)
        messageDateIsUserProvided = true
        rebuildDraftsFromLastExtraction()
    }

    func acknowledgeOverflow() {
        guard overflowCount > 0 else { return }
        overflowAcknowledged = true
    }

    func applyRevision() {
        guard stage == .review, !isCreating else { return }
        let instruction = revisionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty else {
            revisionError = L("Enter a short edit instruction first.")
            return
        }
        var selectedIDs = Set(drafts.filter { draft in
            draft.selected && !hasCreatedRecord(for: draft.id)
        }.map(\.id))
        if let revisionTargetID, selectedIDs.contains(revisionTargetID) {
            selectedIDs = [revisionTargetID]
        }
        guard !selectedIDs.isEmpty else {
            revisionError = L("Select at least one draft to edit.")
            return
        }

        switch SmartEntryRevisionParser.parse(
            instruction: instruction,
            drafts: drafts,
            selectedIDs: selectedIDs,
            now: nowProvider(),
            calendar: calendar
        ) {
        case let .patch(targetID, patch):
            applyRevisionPatch(patch, to: targetID)
            revisionText = ""
            revisionTargetID = nil
            revisionError = nil
            revisionAmbiguity = nil
        case let .needsTarget(ids):
            if ids.count == 1, let only = ids.first {
                revisionTargetID = only
                applyRevision()
                return
            }
            revisionError = L("This edit could match more than one draft. Choose which item to change.")
            revisionTargetID = nil
        case let .needsHourChoice(targetID, ambiguousHour):
            revisionAmbiguity = SmartEntryRevisionAmbiguity(
                targetID: targetID,
                ambiguousHour: ambiguousHour
            )
            revisionError = LF(
                "“%d o'clock” is ambiguous. Choose morning or afternoon.",
                ambiguousHour.hour12
            )
        case .unsupported:
            revisionAmbiguity = nil
            revisionError = L("Try a time, date, duration, title, or type change, such as “评审改到下午 3 点”.")
        case .unchanged:
            revisionError = nil
        }
    }

    func resolveRevisionAmbiguity(_ choice: SmartEntryHourChoice) {
        guard let ambiguity = revisionAmbiguity, !isCreating, !isUndoing,
              case let .patch(_, patch) = SmartEntryRevisionParser.parse(
                instruction: revisionText, drafts: drafts, selectedIDs: [ambiguity.targetID],
                now: nowProvider(), calendar: calendar, hourChoice: choice
              ) else { return }
        applyRevisionPatch(patch, to: ambiguity.targetID)
        revisionAmbiguity = nil
        revisionError = nil
        revisionText = ""
        revisionTargetID = nil
    }

    func undoLastRevision() {
        guard let lastRevision, !isCreating, !hasCreatedRecord(for: lastRevision.targetID),
              let index = index(of: lastRevision.targetID) else { return }
        guard drafts[index] == lastRevision.after else {
            revisionError = L("This draft changed after that edit, so undo is unavailable.")
            return
        }
        drafts[index] = lastRevision.before
        self.lastRevision = nil
        revisionError = nil
        revisionAmbiguity = nil
        scheduleConflictCheck()
    }

    func createSelectedDrafts() {
        guard stage == .review, canCreate, !isCreating else { return }
        let resolvedItems = selectedUncreatedDrafts.compactMap {
            SmartEntryValidator.resolve($0, catalog: catalog, calendar: calendar)
        }
        guard resolvedItems.count == selectedUncreatedDrafts.count else { return }

        isCreating = true
        creationErrors = creationErrors.filter { key, _ in
            !selectedUncreatedDrafts.contains(where: { $0.id == key })
        }
        let calendar = self.calendar
        lastRevision = nil
        creationTask?.cancel()
        creationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var failures: [UUID: String] = [:]
            var createdAny = false
            for item in resolvedItems {
                guard !Task.isCancelled, isCreating else { return }
                do {
                    let record = try gateway.create(item, calendar: calendar)
                    createdRecords.append(record)
                    creationErrors.removeValue(forKey: item.draftID)
                    createdAny = true
                } catch {
                    failures[item.draftID] = error.localizedDescription
                }
            }
            creationErrors.merge(failures) { _, latest in latest }
            isCreating = false
            if createdAny {
                onDataChanged()
            }
            scheduleConflictCheck()
        }
    }

    func undoCreatedItems() {
        guard !isCreating, !isUndoing, !createdRecords.isEmpty else { return }
        let undoable = createdRecords.filter { undoIssues[$0.id] == nil }
        guard !undoable.isEmpty else { return }
        isUndoing = true
        undoNotice = nil
        let calendar = self.calendar
        undoTask?.cancel()
        undoTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var removedRecordIDs = Set<UUID>()
            var removedDraftIDs: [UUID] = []
            var removedCount = 0
            for record in undoable {
                guard !Task.isCancelled else { return }
                do {
                    let outcome = try gateway.undo(record, calendar: calendar)
                    switch outcome {
                    case .removed, .alreadyRemoved:
                        removedRecordIDs.insert(record.id)
                        removedDraftIDs.append(record.draftID)
                        removedCount += 1
                    case .modifiedExternally:
                        undoIssues[record.id] = L("Kept: this item changed or was completed after it was created.")
                    }
                } catch {
                    undoIssues[record.id] = LF("Could not remove this item: %@", error.localizedDescription)
                }
            }
            createdRecords.removeAll { removedRecordIDs.contains($0.id) }
            for draftID in removedDraftIDs {
                creationErrors.removeValue(forKey: draftID)
                if let index = index(of: draftID) {
                    drafts[index].selected = true
                }
            }
            isUndoing = false
            if removedCount > 0 {
                undoNotice = LF("Removed %d newly created items.", removedCount)
                onDataChanged()
                scheduleConflictCheck()
            } else if let firstIssue = undoIssues.values.first {
                undoNotice = firstIssue
            }
        }
    }

    func locate(_ record: SmartEntryCreatedRecord) {
        guard !isCreating, !isUndoing else { return }
        if hasUnfinishedContent {
            confirmation = .locate(record.startDate)
        } else {
            performClose()
            onLocateDate(record.startDate)
        }
    }

    func requestBackToInput() {
        guard canGoBack else { return }
        if drafts.isEmpty {
            goBackToInput()
        } else {
            confirmation = .returnToInput
        }
    }

    func confirm(_ confirmation: SmartEntryConfirmation) {
        self.confirmation = nil
        switch confirmation {
        case .discardAndClose:
            performClose()
        case .returnToInput:
            goBackToInput()
        case let .locate(date):
            performClose()
            onLocateDate(date)
        }
    }

    func requestClose() {
        guard !isCreating, !isUndoing else { return }
        if hasUnfinishedContent {
            confirmation = .discardAndClose
        } else {
            performClose()
        }
    }

    func endSession() {
        guard !didEnd else { return }
        didEnd = true
        preferencesSubscription?.cancel()
        cancelAllTasks()
        clearSensitiveSession()
    }

    func cancelConfirmation() {
        confirmation = nil
    }

    var selectedUncreatedDrafts: [SmartEntryDraft] {
        drafts.filter { draft in
            draft.selected && !hasCreatedRecord(for: draft.id)
        }
    }

    func issues(for draft: SmartEntryDraft) -> [SmartEntryValidationIssue] {
        SmartEntryValidator.issues(for: draft, catalog: catalog, calendar: calendar)
    }

    func createdRecord(for draftID: UUID) -> SmartEntryCreatedRecord? {
        createdRecords.first { $0.draftID == draftID }
    }

    var hasUnfinishedContent: Bool {
        if stage == .input {
            return !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || imageData != nil
                || isAnalyzing
                || isRecognizingText
        }
        let hasUncreatedDrafts = drafts.contains { !hasCreatedRecord(for: $0.id) }
        return hasUncreatedDrafts || !creationErrors.isEmpty
    }

    var canAcknowledgeOverflow: Bool {
        overflowCount > 0 && !overflowAcknowledged
    }

    var canCreate: Bool {
        guard stage == .review, !isCreating, !isUndoing, !isCheckingConflicts, confirmation == nil,
              revisionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if overflowCount > 0, !overflowAcknowledged { return false }
        let uncreatedSelected = selectedUncreatedDrafts
        guard !uncreatedSelected.isEmpty else { return false }
        return uncreatedSelected.allSatisfy {
            SmartEntryValidator.resolve($0, catalog: catalog, calendar: calendar) != nil
        }
    }

    var canGoBack: Bool {
        createdRecords.isEmpty && !isCreating && !isUndoing
    }

    var createBlockReason: String? {
        if !revisionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return L("Apply or clear your edit before creating items.")
        }
        if isCheckingConflicts {
            return L("Checking for overlapping items…")
        }
        if overflowCount > 0, !overflowAcknowledged {
            return LF("%d more items were found. Split the text or choose to process the first 3.", overflowCount)
        }
        let selected = selectedUncreatedDrafts
        if selected.isEmpty {
            if !createdRecords.isEmpty { return nil }
            return L("Select at least one draft to create.")
        }
        for draft in selected {
            let issues = issues(for: draft)
            if let issue = issues.first {
                if case .ambiguousHour = issue { return nil }
                return issueDescription(issue)
            }
        }
        return nil
    }

    var createButtonTitle: String {
        if isCreating {
            return L("Creating…")
        }
        let count = selectedUncreatedDrafts.count
        if count == 0, !createdRecords.isEmpty {
            return L("Done")
        }
        if !creationErrors.isEmpty {
            return count == 1 ? L("Retry 1 Item") : LF("Retry %d Items", count)
        }
        return count == 1 ? L("Create 1 Item") : LF("Create %d Items", count)
    }

    var hasAnyCompletedCreation: Bool {
        !createdRecords.isEmpty
    }

    var messageDateNeeded: Bool {
        drafts.contains { $0.unresolvedMessageDate }
    }

    var undoableCreatedCount: Int {
        createdRecords.filter { undoIssues[$0.id] == nil }.count
    }

    var analyzeButtonTitle: String {
        switch settingsStore.smartEntry.provider {
        case .basic:
            return L("Generate Drafts")
        case .onDeviceAI:
            return L("Generate with On-device AI")
        case .customAI:
            if settingsStore.smartEntry.isCustomServiceConfigured,
               let host = settingsStore.smartEntry.customHost {
                return LF("Send to %@ and Recognize", host)
            }
            return L("Configure Custom AI")
        }
    }

    func issueDescription(_ issue: SmartEntryValidationIssue) -> String {
        switch issue {
        case .missingTitle:
            return L("Add a title.")
        case .missingMessageDate:
            return L("Choose the message date for relative dates such as “tomorrow” or “next Tuesday”.")
        case .missingDate:
            return L("Choose a date.")
        case .confirmDate:
            return L("Confirm the year and weekday or choose another date.")
        case .missingStartTime:
            return L("Choose a start time.")
        case let .ambiguousHour(ambiguous):
            return LF("Is “%d o'clock” morning or afternoon?", ambiguous.hour12)
        case let .ambiguousDaylightSaving(firstOffset, secondOffset):
            return LF(
                "This time occurs twice when daylight saving ends (UTC offset %@ or %@). Choose which one.",
                AppTimeZoneCatalog.utcOffsetText(for: TimeZone(secondsFromGMT: firstOffset) ?? .gmt, at: Date()),
                AppTimeZoneCatalog.utcOffsetText(for: TimeZone(secondsFromGMT: secondOffset) ?? .gmt, at: Date())
            )
        case .invalidTime:
            return L("This time does not exist on the selected day. Choose another time.")
        case .invalidDuration:
            return L("End time must be later than start time.")
        case let .missingSource(kind):
            switch kind {
            case .event:
                return L("Connect a calendar with write access.")
            case .reminder:
                return L("Connect a reminder list with write access.")
            }
        }
    }

    func sourceAccessDescription(for kind: SmartEntryKind) -> String {
        switch catalog.access(for: kind) {
        case .ready:
            return L("Ready")
        case .needsPermission:
            return kind == .event ? L("Connect Calendar") : L("Connect Reminders")
        case .denied:
            return L("Access denied in System Settings")
        case .noWritableSource:
            return L("No writable source is available.")
        }
    }

    func sourceConnectButtonTitle(for kind: SmartEntryKind) -> String? {
        switch catalog.access(for: kind) {
        case .needsPermission, .denied:
            return kind == .event ? L("Connect Calendar") : L("Connect Reminders")
        case .ready, .noWritableSource:
            return nil
        }
    }

    private func applyAnalysisOutcome(_ outcome: SmartEntryAnalysisOutcome) {
        lastExtraction = outcome.extraction
        let buildContext = makeBuildContext()
        let result = SmartEntryDraftBuilder.build(
            extraction: outcome.extraction,
            context: buildContext,
            existingDrafts: drafts
        )
        guard !result.drafts.isEmpty else {
            stage = .input
            drafts = []
            conflicts = [:]
            overflowCount = 0
            inputNotice = L("No schedule or reminder was found. Edit the text, split it into smaller parts, or fill in a draft manually.")
            return
        }
        messageDate = result.messageDate
        enterReview(
            drafts: result.drafts,
            extraction: outcome.extraction,
            overflow: result.overflowCount,
            provider: outcome.provider,
            host: outcome.destinationHost
        )
    }

    private func enterReview(
        drafts: [SmartEntryDraft],
        extraction: SmartEntryExtraction?,
        overflow: Int,
        provider: SmartEntryProvider?,
        host: String?
    ) {
        lastExtraction = extraction
        self.drafts = drafts
        overflowCount = overflow
        overflowAcknowledged = false
        conflicts = [:]
        createdRecords = []
        creationErrors = [:]
        undoIssues = [:]
        undoNotice = nil
        lastRevision = nil
        revisionText = ""
        revisionTargetID = nil
        revisionError = nil
        revisionAmbiguity = nil
        sourceNotice = nil
        defaultUnselectedDuplicateIDs = []
        analysisProvider = provider
        analysisDestinationHost = host
        stage = .review
        scheduleConflictCheck()
    }

    private func rebuildDraftsFromLastExtraction() {
        guard let lastExtraction else { return }
        let buildContext = makeBuildContext()
        let result = SmartEntryDraftBuilder.build(
            extraction: lastExtraction,
            context: buildContext,
            existingDrafts: drafts
        )
        if result.drafts.isEmpty {
            return
        }
        for updated in result.drafts {
            guard let index = index(of: updated.id), !hasCreatedRecord(for: updated.id),
                  !drafts[index].protectedFields.contains(.date) else { continue }
            drafts[index].day = updated.day
            drafts[index].originalZonedTime = updated.originalZonedTime
            if updated.originalZonedTime != nil, !drafts[index].protectedFields.contains(.time) {
                drafts[index].startMinutes = updated.startMinutes
            }
            drafts[index].unresolvedMessageDate = updated.unresolvedMessageDate
            drafts[index].requiresDateConfirmation = updated.requiresDateConfirmation
            drafts[index].dstChoice = nil
            creationErrors.removeValue(forKey: updated.id)
        }
        revisionError = nil
        revisionAmbiguity = nil
        scheduleConflictCheck()
    }

    private func applyRevisionPatch(_ patch: SmartEntryRevisionPatch, to targetID: UUID) {
        guard let index = index(of: targetID), !hasCreatedRecord(for: targetID) else { return }
        let before = drafts[index]
        var after = before
        SmartEntryValidator.apply(patch, to: &after, calendar: calendar)
        if after.kind != before.kind {
            after.protectedFields.remove(.source)
            after.sourceIdentifier = catalog.sources(for: after.kind).first?.id
        }
        drafts[index] = after
        let summary = SmartEntryRevisionParser.normalizedSummary(before: before, after: after, calendar: calendar)
        lastRevision = SmartEntryRevisionRecord(
            targetID: targetID,
            before: before,
            after: after,
            summary: summary
        )
        creationErrors.removeValue(forKey: targetID)
        scheduleConflictCheck()
    }

    private func scheduleConflictCheck(debounce: Bool = false) {
        guard stage == .review else { return }
        conflictTask?.cancel()
        isCheckingConflicts = true
        conflictRequestID = UUID()
        let requestID = conflictRequestID
        let snapshotDrafts = drafts
        let snapshotCatalog = catalog
        let snapshotCalendar = calendar

        conflictTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if debounce {
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard !Task.isCancelled, conflictRequestID == requestID else { return }
            let resolvedPairs = snapshotDrafts.compactMap { draft -> (SmartEntryDraft, SmartEntryResolvedItem)? in
                guard !hasCreatedRecord(for: draft.id) else { return nil }
                guard let item = SmartEntryValidator.resolve(
                    draft,
                    catalog: snapshotCatalog,
                    calendar: snapshotCalendar
                ) else { return nil }
                return (draft, item)
            }
            guard !resolvedPairs.isEmpty else {
                guard conflictRequestID == requestID else { return }
                conflicts = [:]
                isCheckingConflicts = false
                return
            }

            let days = resolvedPairs.flatMap { _, item in
                [item.startDate, item.endDate?.addingTimeInterval(-1)].compactMap { $0 }
            }
            var existing = await gateway.existingItems(on: days, calendar: snapshotCalendar)
            guard conflictRequestID == requestID, !Task.isCancelled else { return }

            var computed: [UUID: [SmartEntryConflict]] = [:]
            for (draft, item) in resolvedPairs {
                let items = SmartEntryValidator.conflicts(
                    for: draft,
                    resolved: item,
                    existing: existing,
                    calendar: snapshotCalendar
                )
                if !items.isEmpty {
                    computed[draft.id] = items
                }
                if draft.selected {
                    existing.append(SmartEntryExistingItem(
                        id: draft.id.uuidString, kind: item.kind, title: item.title,
                        calendarIdentifier: item.calendarIdentifier, calendarTitle: "",
                        startDate: item.startDate, endDate: item.endDate, includesTime: item.includesTime
                    ))
                }
            }
            conflicts = computed
            applyDefaultDuplicateSelection()
            isCheckingConflicts = false
        }
    }

    private func applyDefaultDuplicateSelection() {
        for index in drafts.indices {
            let id = drafts[index].id
            guard !defaultUnselectedDuplicateIDs.contains(id) else { continue }
            guard conflicts[id]?.contains(where: { $0.kind == .duplicate }) == true else { continue }
            defaultUnselectedDuplicateIDs.insert(id)
            if !hasCreatedRecord(for: id) {
                drafts[index].selected = false
            }
        }
    }

    private func goBackToInput() {
        cancelAllTasks()
        stage = .input
        drafts = []
        conflicts = [:]
        overflowCount = 0
        overflowAcknowledged = false
        defaultUnselectedDuplicateIDs = []
        lastExtraction = nil
        lastRevision = nil
        revisionText = ""
        revisionTargetID = nil
        revisionError = nil
        revisionAmbiguity = nil
        creationErrors = [:]
        undoIssues = [:]
        undoNotice = nil
        analysisProvider = nil
        analysisDestinationHost = nil
        sourceNotice = nil
    }

    private func performClose() {
        let hasCreated = !createdRecords.isEmpty
        endSession()
        if hasCreated {
            onFinish()
        } else {
            onCancel()
        }
    }

    private func clearSensitiveSession() {
        initialInput = nil
        lastRevision = nil
        messageDate = nil
        revisionAmbiguity = nil
        inputText = ""
        imageData = nil
        imagePreview = nil
        imageNotice = nil
        inputNotice = nil
        drafts = []
        conflicts = [:]
        lastExtraction = nil
        revisionText = ""
        createdRecords = []
        creationErrors = [:]
    }

    private func cancelAllTasks() {
        dropProgress?.cancel()
        analysisTask?.cancel()
        ocrTask?.cancel()
        conflictTask?.cancel()
        creationTask?.cancel()
        undoTask?.cancel()
        analysisRequestID = UUID()
        ocrRequestID = UUID()
        conflictRequestID = UUID()
        isAnalyzing = false
        isRecognizingText = false
        isCheckingConflicts = false
        isCreating = false
        isUndoing = false
    }

    private func makeAnalysisContext() -> SmartEntryAnalysisContext {
        SmartEntryAnalysisContext(
            now: nowProvider(),
            selectedDate: selectedDate,
            timeZoneIdentifier: calendar.timeZone.identifier,
            origin: containsScreenshotText ? .screenshot : .typedText,
            messageDate: messageDateIsUserProvided ? messageDate : nil
        )
    }

    private func makeBuildContext() -> SmartEntryBuildContext {
        SmartEntryBuildContext(
            now: nowProvider(),
            selectedDate: selectedDate,
            calendar: calendar,
            origin: containsScreenshotText ? .screenshot : .typedText,
            userProvidedMessageDate: messageDateIsUserProvided ? messageDate : nil,
            sourceText: inputText,
            catalog: catalog
        )
    }

    private func appendRecognizedText(_ recognized: String) {
        let trimmed = recognized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            inputText = trimmed
        } else {
            inputText = inputText.trimmingCharacters(in: .whitespacesAndNewlines) + "\n" + trimmed
        }
    }

    private func assignMissingSources(catalog: SmartEntrySourceCatalog) {
        for index in drafts.indices {
            guard drafts[index].sourceIdentifier == nil else { continue }
            guard let source = catalog.sources(for: drafts[index].kind).first else { continue }
            drafts[index].sourceIdentifier = source.id
        }
    }

    private func permissionMessage(for kind: SmartEntryKind) -> String {
        switch kind {
        case .event:
            return L("Calendar access is off. Allow Calendar Pro in System Settings → Privacy & Security → Calendars.")
        case .reminder:
            return L("Reminders access is off. Allow Calendar Pro in System Settings → Privacy & Security → Reminders.")
        }
    }

    private func index(of id: UUID) -> Int? {
        drafts.firstIndex { $0.id == id }
    }

    private func hasCreatedRecord(for draftID: UUID) -> Bool {
        createdRecords.contains { $0.draftID == draftID }
    }
}

enum SmartEntryPasteboardReader {
    static func imageData(from pasteboard: NSPasteboard) -> Data? {
        if let data = pasteboard.data(forType: .png), !data.isEmpty {
            return data
        }
        if let data = pasteboard.data(forType: .tiff), !data.isEmpty {
            return data
        }
        if let image = NSImage(pasteboard: pasteboard),
           let tiff = image.tiffRepresentation {
            return tiff
        }
        return nil
    }

}
