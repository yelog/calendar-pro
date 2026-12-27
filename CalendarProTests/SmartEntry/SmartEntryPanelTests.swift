import EventKit
import SwiftUI
import XCTest
@testable import CalendarPro

@MainActor
private final class SampleCalendarGateway: SmartEntryCalendarGateway {
    var catalog = SmartEntrySamples.catalog
    var existing: [SmartEntryExistingItem] = []
    var attempts: [SmartEntryResolvedItem] = []
    var undoAttempts: [UUID] = []
    var failure: SmartEntryKind?
    var externalChanges = Set<UUID>()

    func sourceCatalog() -> SmartEntrySourceCatalog { catalog }
    func refreshSources() {}
    func ensureAccess(for kind: SmartEntryKind) async -> Bool {
        catalog = SmartEntrySamples.catalog
        return true
    }
    func existingItems(on days: [Date], calendar: Calendar) async -> [SmartEntryExistingItem] { existing }

    func create(_ item: SmartEntryResolvedItem, calendar: Calendar) throws -> SmartEntryCreatedRecord {
        attempts.append(item)
        if item.kind == failure { throw CocoaError(.fileWriteNoPermission) }
        return SmartEntryCreatedRecord(
            draftID: item.draftID, systemIdentifier: UUID().uuidString, kind: item.kind, title: item.title,
            calendarIdentifier: item.calendarIdentifier, startDate: item.startDate, endDate: item.endDate,
            includesTime: item.includesTime, notes: item.notes
        )
    }

    func undo(_ record: SmartEntryCreatedRecord, calendar: Calendar) throws -> SmartEntryUndoOutcome {
        undoAttempts.append(record.id)
        return externalChanges.contains(record.id) ? .modifiedExternally : .removed
    }
}

@MainActor
private final class SampleAnalyzer: SmartEntryAnalysisProviding {
    var pause = false
    var resume: CheckedContinuation<Void, Never>?
    var recognized = SmartEntrySamples.chat
    var analysisCalls = 0

    func onDeviceAvailability() -> SmartEntryOnDeviceAvailability { .deviceNotEligible }

    func analyze(text: String, context: SmartEntryAnalysisContext) async throws -> SmartEntryAnalysisOutcome {
        analysisCalls += 1
        if pause { await withCheckedContinuation { resume = $0 } }
        return SmartEntryAnalysisOutcome(
            extraction: SmartEntryBasicExtractor.extract(text), provider: .basic, destinationHost: nil
        )
    }

    func recognizeText(in imageData: Data) async throws -> String {
        if pause { await withCheckedContinuation { resume = $0 } }
        return recognized
    }
}

@MainActor
final class SmartEntryPanelTests: XCTestCase {
    private typealias Sample = SmartEntrySamples
    private let gateway = SampleCalendarGateway()
    private let analyzer = SampleAnalyzer()
    private var didCancel = false
    private var didFinish = false
    private var refreshes = 0
    private var located: Date?

    private func makePanel(_ input: SmartEntryInput = .text(SmartEntrySamples.mixed)) -> SmartEntryPanelModel {
        let suite = "SmartEntryPanelTests-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let panel = SmartEntryPanelModel(
            selectedDate: Sample.day(23), input: input, calendar: Sample.calendar,
            settingsStore: SettingsStore(userDefaults: defaults, smartEntryKeychain: InMemorySmartEntryKeychain()),
            gateway: gateway, analysisService: analyzer, nowProvider: { Sample.day(19) },
            onDataChanged: { self.refreshes += 1 }, onLocateDate: { self.located = $0 },
            onCancel: { self.didCancel = true }, onFinish: { self.didFinish = true }
        )
        panel.start()
        return panel
    }

    private func waitUntil(
        _ ready: () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let limit = ContinuousClock.now + .seconds(2)
        while !ready(), ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(3)) }
        XCTAssertTrue(ready(), file: file, line: line)
    }

    func testScreenshotOCRDoesNotSendOrCreateAndNeedsTwoChoices() async throws {
        let panel = makePanel(.image(try syntheticImage()))
        panel.start()
        try await waitUntil { !panel.isRecognizingText }
        XCTAssertEqual(panel.inputText, Sample.chat)
        XCTAssertEqual(analyzer.analysisCalls, 0)
        panel.removeImage()
        panel.analyze()
        try await waitUntil { !panel.isAnalyzing && !panel.isCheckingConflicts }
        XCTAssertTrue(panel.messageDateNeeded)
        let draft = try XCTUnwrap(panel.drafts.first)
        panel.setTitle("新标题", for: draft.id)
        panel.setMessageDate(Sample.day(19))
        XCTAssertFalse(panel.messageDateNeeded)
        XCTAssertEqual(panel.drafts.first?.title, "新标题")
        XCTAssertEqual(panel.drafts.first?.day, Sample.day(22))
        XCTAssertFalse(panel.canCreate)
        panel.createSelectedDrafts()
        XCTAssertTrue(gateway.attempts.isEmpty)
        panel.resolveAmbiguousHour(.second, for: draft.id)
        try await waitUntil { !panel.isCheckingConflicts }
        XCTAssertTrue(panel.canCreate)
        XCTAssertEqual(panel.drafts.first?.startMinutes, 900)
        XCTAssertEqual(panel.drafts.first?.durationMinutes, 60)
        XCTAssertTrue(gateway.attempts.isEmpty)
    }

    func testSupersededOCRAndAnalysisNeverReplaceNewInput() async throws {
        analyzer.pause = true
        let panel = makePanel(.image(try syntheticImage()))
        try await waitUntil { self.analyzer.resume != nil }
        panel.removeImage()
        panel.updateInputText(Sample.mixed)
        analyzer.resume?.resume()
        analyzer.resume = nil
        panel.analyze()
        try await waitUntil { self.analyzer.resume != nil }
        panel.updateInputText("明天记得取件")
        analyzer.pause = false
        panel.analyze()
        try await waitUntil { !panel.isAnalyzing }
        analyzer.resume?.resume()
        await Task.yield()
        XCTAssertEqual(panel.drafts.map(\.title), ["取件"])
        XCTAssertEqual(panel.inputText, "明天记得取件")
    }

    func testChangingProviderDiscardsPendingResponse() async throws {
        analyzer.pause = true
        let panel = makePanel()
        panel.analyze()
        try await waitUntil { self.analyzer.resume != nil }
        panel.settingsStore.smartEntry.setProvider(.customAI)
        analyzer.resume?.resume()
        await Task.yield()
        XCTAssertFalse(panel.isAnalyzing)
        XCTAssertEqual(panel.stage, .input)
        XCTAssertEqual(panel.inputText, Sample.mixed)
        XCTAssertTrue(panel.drafts.isEmpty)
    }

    func testQueuedLocalRequestCannotRunAfterSwitchToRemote() async {
        let panel = makePanel()
        panel.analyze()
        panel.settingsStore.smartEntry.setProvider(.customAI)
        await Task.yield()
        XCTAssertEqual(analyzer.analysisCalls, 0)
        XCTAssertFalse(panel.isAnalyzing)
        XCTAssertEqual(panel.inputText, Sample.mixed)
    }

    func testFailedCreationRetriesOnlyUncreatedItemsAndPreventsDoubleClick() async throws {
        let panel = makePanel()
        gateway.failure = .reminder
        panel.analyzeUsingBasicRecognition()
        try await waitUntil { panel.canCreate }
        panel.createSelectedDrafts()
        panel.createSelectedDrafts()
        try await waitUntil { !panel.isCreating && !panel.isCheckingConflicts }
        XCTAssertEqual(gateway.attempts.map(\.kind), [.event, .reminder])
        XCTAssertEqual(panel.createdRecords.count, 1)
        XCTAssertEqual(panel.creationErrors.count, 1)
        XCTAssertEqual(panel.selectedUncreatedDrafts.map(\.kind), [.reminder])
        gateway.failure = nil
        panel.createSelectedDrafts()
        try await waitUntil { !panel.isCreating && !panel.isCheckingConflicts }
        XCTAssertEqual(gateway.attempts.map(\.kind), [.event, .reminder, .reminder])
        XCTAssertFalse(panel.canCreate)
        XCTAssertEqual(panel.createdRecords.count, 2)
        XCTAssertEqual(refreshes, 2)
        let first = try XCTUnwrap(panel.createdRecords.first)
        gateway.externalChanges.insert(first.id)
        panel.undoCreatedItems()
        panel.undoCreatedItems()
        try await waitUntil { !panel.isUndoing }
        XCTAssertEqual(gateway.undoAttempts.count, 2)
        XCTAssertEqual(panel.createdRecords, [first])
        XCTAssertEqual(panel.undoableCreatedCount, 0)
        XCTAssertNotNil(panel.undoIssues[first.id])
        XCTAssertEqual(refreshes, 3)
    }

    func testOnlySelectedReadyDraftIsCreatedAndCanBeLocated() async throws {
        gateway.catalog.reminderSources = []
        gateway.catalog.reminderAccess = .needsPermission
        let panel = makePanel()
        panel.analyzeUsingBasicRecognition()
        try await waitUntil { !panel.isCheckingConflicts }
        XCTAssertFalse(panel.canCreate)
        panel.setSelected(false, for: try XCTUnwrap(panel.drafts.last?.id))
        try await waitUntil { !panel.isCheckingConflicts }
        XCTAssertTrue(panel.canCreate)
        panel.createSelectedDrafts()
        try await waitUntil { !panel.isCreating }
        XCTAssertEqual(gateway.attempts.map(\.kind), [.event])
        panel.locate(try XCTUnwrap(panel.createdRecords.first))
        let confirmation = try XCTUnwrap(panel.confirmation)
        XCTAssertNil(located)
        panel.confirm(confirmation)
        XCTAssertEqual(located, Sample.day(22, hour: 14))
        XCTAssertTrue(didFinish)
        XCTAssertTrue(panel.inputText.isEmpty)
    }

    func testDuplicateDeselectedOnceAndManualChoiceSurvivesRecheck() async throws {
        gateway.existing = [Sample.existing(Sample.day(22, hour: 14), end: Sample.day(22, hour: 15), title: "新品评审会")]
        let panel = makePanel()
        panel.analyzeUsingBasicRecognition()
        try await waitUntil { !panel.isCheckingConflicts }
        XCTAssertEqual(panel.selectedUncreatedDrafts.map(\.kind), [.reminder])
        let event = try XCTUnwrap(panel.drafts.first)
        panel.setSelected(true, for: event.id)
        panel.setDay(Sample.day(22), for: event.id)
        try await waitUntil { !panel.isCheckingConflicts }
        XCTAssertEqual(panel.selectedUncreatedDrafts.count, 2)
    }

    func testIdenticalItemsFromTheSameMessageAreNotSelectedTwice() async throws {
        let panel = makePanel(.text("明天14:00开会。明天14:00开会。"))
        panel.analyzeUsingBasicRecognition()
        try await waitUntil { !panel.isCheckingConflicts }
        XCTAssertEqual(panel.drafts.map(\.selected), [true, false])
        let second = try XCTUnwrap(panel.drafts.last)
        XCTAssertEqual(panel.conflicts[second.id]?.first?.kind, .duplicate)
    }

    func testAmbiguousEndTimeEditKeepsOriginalStart() async throws {
        let panel = makePanel(.text("明天14:00开会"))
        panel.analyzeUsingBasicRecognition()
        try await waitUntil { panel.canCreate }
        panel.revisionText = "结束时间改到4点"
        panel.applyRevision()
        XCTAssertNotNil(panel.revisionAmbiguity)
        panel.resolveRevisionAmbiguity(.second)
        XCTAssertEqual(panel.drafts.first?.startMinutes, 840)
        XCTAssertEqual(panel.drafts.first?.durationMinutes, 120)
    }

    func testPendingEditBlocksCreationAndCanBeTargetedAndUndone() async throws {
        let panel = makePanel()
        panel.analyzeUsingBasicRecognition()
        try await waitUntil { panel.canCreate }
        let originals = panel.drafts
        panel.revisionText = "改到3点"
        XCTAssertFalse(panel.canCreate)
        panel.applyRevision()
        XCTAssertNotNil(panel.revisionError)
        panel.revisionTargetID = originals.first?.id
        panel.applyRevision()
        XCTAssertNotNil(panel.revisionAmbiguity)
        panel.resolveRevisionAmbiguity(.second)
        XCTAssertEqual(panel.drafts.first?.startMinutes, 900)
        XCTAssertEqual(panel.drafts.last, originals.last)
        panel.undoLastRevision()
        XCTAssertEqual(panel.drafts, originals)
        XCTAssertTrue(gateway.attempts.isEmpty)
    }

    func testOverflowRequiresConsentAndCloseClearsSession() async throws {
        let panel = makePanel(.text("明天记得取件。后天记得寄件。周一记得缴费。周二记得还书。"))
        panel.analyzeUsingBasicRecognition()
        try await waitUntil { !panel.isCheckingConflicts }
        XCTAssertFalse(panel.canCreate)
        XCTAssertEqual(panel.overflowCount, 1)
        panel.acknowledgeOverflow()
        XCTAssertTrue(panel.canCreate)
        panel.requestBackToInput()
        XCTAssertEqual(panel.confirmation, .returnToInput)
        panel.cancelConfirmation()
        XCTAssertTrue(panel.canCreate)
        panel.requestClose()
        XCTAssertEqual(panel.confirmation, .discardAndClose)
        panel.confirm(.discardAndClose)
        XCTAssertTrue(didCancel)
        XCTAssertTrue(panel.drafts.isEmpty)
        XCTAssertEqual(panel.inputText, "")
    }

    func testVersionSnapshotDetectsExternalChangesWithoutSavingToEventKit() {
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        let original = EventKitSmartEntryCalendarGateway.version(of: event)
        event.location = "Updated"
        XCTAssertNotEqual(original, EventKitSmartEntryCalendarGateway.version(of: event))
        let reminder = EKReminder(eventStore: store)
        let previous = EventKitSmartEntryCalendarGateway.version(of: reminder)
        reminder.priority = 1
        XCTAssertNotEqual(previous, EventKitSmartEntryCalendarGateway.version(of: reminder))
    }

    func testPanelReportsOnlyUnfinishedInputForUpdateRelaunch() async throws {
        let model = makePanel(.empty)
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 400),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        var hasDraft: Bool?
        panel.contentViewController = NSHostingController(rootView: SmartEntryPanelView(
            model: model, maximumHeight: 600, onDraftChange: { hasDraft = $0 }, onPreferredHeightChange: { _ in }
        ))
        panel.orderFront(nil)
        try await waitUntil { hasDraft == false }
        model.updateInputText(Sample.mixed)
        try await waitUntil { hasDraft == true }
        model.updateInputText("")
        try await waitUntil { hasDraft == false }
    }

    func testNativePanelResizesAndKeepsReviewInsideComposerWidth() async throws {
        let model = makePanel()
        let window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 400),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        var height: CGFloat = 0
        let view = NSHostingController(rootView: SmartEntryPanelView(model: model, maximumHeight: 600) { preferred in
            DispatchQueue.main.async {
                height = preferred
                let size = EventDetailWindowSizing.panelSize(
                    for: CGSize(width: 340, height: preferred), availableHeight: 600
                )
                if window.contentView?.bounds.size != size { window.setContentSize(size) }
            }
        })
        window.contentViewController = view
        try await waitUntil { height > 0 }
        func checkLayout(_ name: String) throws {
            let content = try XCTUnwrap(window.contentView)
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(content.fittingSize.width, 340, accuracy: 1)
            XCTAssertLessThanOrEqual(content.fittingSize.height, 601)
            let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: bitmap)
            let image = NSImage(size: content.bounds.size)
            image.addRepresentation(bitmap)
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        try checkLayout("Smart entry input")
        let inputHeight = height
        model.analyzeUsingBasicRecognition()
        try await waitUntil { height != inputHeight && model.canCreate }
        try await Task.sleep(for: .milliseconds(100))
        try checkLayout("Smart entry review")
        model.requestBackToInput()
        model.confirm(.returnToInput)
        model.updateInputText(Sample.header + Sample.chat)
        model.analyzeUsingBasicRecognition()
        try await waitUntil { !model.isCheckingConflicts }
        try await Task.sleep(for: .milliseconds(100))
        try checkLayout("Smart entry clarification")
        XCTAssertFalse(model.canCreate)
        XCTAssertTrue(gateway.attempts.isEmpty)
    }
}
