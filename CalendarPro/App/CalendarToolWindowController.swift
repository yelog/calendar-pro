import AppKit
import SwiftUI

@MainActor
protocol CalendarToolWindowPresenting: AnyObject {
    var reminderListWindow: NSWindow? { get }

    func showReminderList(
        _ view: ReminderListWindowView,
        anchoredTo anchorWindow: NSWindow?,
        onClose: @escaping () -> Void
    )

    func showVacationGuide(
        referenceMonth: Date,
        today: Date,
        planningFrom: Date?,
        settingsStore: SettingsStore,
        eventService: EventService,
        anchoredTo anchorWindow: NSWindow?,
        onLocateDate: @escaping (Date) -> Void,
        onClose: @escaping () -> Void
    )

    func close()
}

/// The two calendar footer tools occupy the same space beside the popover.
@MainActor
final class CalendarToolWindowController: NSObject, NSWindowDelegate, CalendarToolWindowPresenting {
    final class ToolPanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    private enum Configuration {
        static let width: CGFloat = 460
        static let minHeight: CGFloat = 360
        static let reminderHeight: CGFloat = 560
        static let plannerHeight: CGFloat = 615
    }

    private var panel: NSPanel?
    private var onPanelClose: (() -> Void)?
    private(set) weak var reminderListWindow: NSWindow?

    func showReminderList(
        _ view: ReminderListWindowView,
        anchoredTo anchorWindow: NSWindow?,
        onClose: @escaping () -> Void
    ) {
        let panel = makePanel()
        let viewModel = view.viewModel
        viewModel.presentReminderList()
        reminderListWindow = panel
        onPanelClose = {
            viewModel.dismissReminderList()
            onClose()
        }
        panel.title = L("提醒清单")
        presentPanel(panel, hosting: NSHostingController(rootView: view), height: Configuration.reminderHeight, anchoredTo: anchorWindow)
    }

    func showVacationGuide(
        referenceMonth: Date,
        today: Date,
        planningFrom: Date?,
        settingsStore: SettingsStore,
        eventService: EventService,
        anchoredTo anchorWindow: NSWindow?,
        onLocateDate: @escaping (Date) -> Void,
        onClose: @escaping () -> Void
    ) {
        let panel = makePanel()
        onPanelClose = onClose
        panel.title = L("Leave planner")
        let view = VacationGuideWindowView(
            settingsStore: settingsStore,
            eventService: eventService,
            referenceMonth: referenceMonth,
            today: today,
            planningFrom: planningFrom,
            onLocateDate: { [weak self] date in
                onLocateDate(date)
                self?.close()
            },
            onClose: { [weak self] in self?.close() }
        )
        presentPanel(panel, hosting: NSHostingController(rootView: view), height: Configuration.plannerHeight, anchoredTo: anchorWindow)
    }

    func close() {
        panel?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSPanel, window === panel else { return }
        let onClose = onPanelClose
        onPanelClose = nil
        reminderListWindow = nil
        panel = nil
        window.contentViewController = nil
        onClose?()
    }

    private func presentPanel(
        _ panel: NSPanel,
        hosting hostingController: NSHostingController<some View>,
        height: CGFloat,
        anchoredTo anchorWindow: NSWindow?
    ) {
        // Neither a filter change nor expanding a holiday should move the window controls.
        hostingController.sizingOptions = []
        panel.contentViewController = hostingController
        let available = max(availableHeight(anchoredTo: anchorWindow), Configuration.minHeight)
        let size = CGSize(width: Configuration.width, height: min(height, available))
        let panelFrame = frame(for: size, anchoredTo: anchorWindow)
        panel.setContentSize(panelFrame.size)
        panel.setFrame(panelFrame, display: false)
        panel.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()
    }

    private func makePanel() -> NSPanel {
        close()
        let panel = ToolPanel(
            contentRect: NSRect(
                x: 0,
                y: 0,
                width: Configuration.width,
                height: Configuration.reminderHeight
            ),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.delegate = self
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = false

        self.panel = panel
        return panel
    }

    private func frame(for panelSize: NSSize, anchoredTo anchorWindow: NSWindow?) -> NSRect {
        let visibleFrame = visibleFrame(anchoredTo: anchorWindow)
        guard let anchorFrame = anchorWindow?.frame else {
            return NSRect(
                x: visibleFrame.midX - panelSize.width / 2,
                y: visibleFrame.midY - panelSize.height / 2,
                width: panelSize.width,
                height: panelSize.height
            )
        }

        return EventDetailWindowLayout.defaultFrame(
            panelSize: panelSize,
            anchorFrame: anchorFrame,
            visibleFrame: visibleFrame
        )
    }

    private func visibleFrame(anchoredTo anchorWindow: NSWindow?) -> CGRect {
        anchorWindow?.screen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSScreen.screens.first?.visibleFrame
            ?? CGRect(x: 100, y: 100, width: 1200, height: 800)
    }

    private func availableHeight(anchoredTo anchorWindow: NSWindow?) -> CGFloat {
        let visibleFrame = visibleFrame(anchoredTo: anchorWindow)

        if let anchorFrame = anchorWindow?.frame {
            let anchorContentTop = anchorFrame.maxY - EventDetailWindowLayout.popoverArrowHeight
            return anchorContentTop - visibleFrame.minY
        }

        return visibleFrame.height
    }
}
