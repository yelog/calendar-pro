import SwiftUI
import XCTest
@testable import CalendarPro

@MainActor
final class PopoverSizingTests: XCTestCase {
    // Typical menu bar: 1440x900 screen, 25pt menu bar, button bottom at y=850.
    private let buttonFrameInScreen = NSRect(x: 1200, y: 850, width: 44, height: 25)
    private let visibleFrame = NSRect(x: 0, y: 0, width: 1440, height: 875)

    func testAvailableHeightUsesSpaceBelowAnchorButton() {
        let height = PopoverSizing.availableHeight(
            anchorButtonFrameInScreen: buttonFrameInScreen,
            visibleFrame: visibleFrame
        )

        XCTAssertEqual(height, 838)
    }

    func testCalendarContentJustAboveFormerScrollLimitFitsInFull() {
        let controller = makeCalendarHost(contentHeight: 615)
        let size = controller.sizeForPresentation(
            anchorButtonFrameInScreen: buttonFrameInScreen,
            visibleFrame: visibleFrame
        )

        XCTAssertEqual(size, NSSize(width: 360, height: 715))
    }

    func testLongCalendarContentIsLimitedToAvailableSpace() {
        let controller = makeCalendarHost(contentHeight: 1500, width: 340)
        let size = controller.sizeForPresentation(
            anchorButtonFrameInScreen: buttonFrameInScreen,
            visibleFrame: visibleFrame
        )

        XCTAssertEqual(size, NSSize(width: 340, height: 838))
    }

    func testReopeningOnTallerScreenRestoresNaturalHeight() {
        let controller = makeCalendarHost(contentHeight: 625)
        let constrained = controller.sizeForPresentation(
            anchorButtonFrameInScreen: buttonFrameInScreen,
            visibleFrame: visibleFrame.offsetBy(dx: 0, dy: 150)
        )
        XCTAssertEqual(constrained.height, 688)
        controller.view.setFrameSize(constrained)
        let restored = controller.sizeForPresentation(
            anchorButtonFrameInScreen: buttonFrameInScreen,
            visibleFrame: visibleFrame
        )
        XCTAssertEqual(restored.height, 725)
    }

    func testGlassBarsContributeToNaturalHeightAndRespectScreenLimit() {
        let controller = makeCalendarHost(
            contentHeight: 625, width: 340, usesLiquidGlass: ThemeStyle.supportsLiquidGlass
        )
        let constrained = controller.sizeForPresentation(
            anchorButtonFrameInScreen: buttonFrameInScreen,
            visibleFrame: visibleFrame.offsetBy(dx: 0, dy: 150)
        )
        XCTAssertEqual(constrained, NSSize(width: 340, height: 688))
        controller.view.setFrameSize(constrained)
        let restored = controller.sizeForPresentation(
            anchorButtonFrameInScreen: buttonFrameInScreen,
            visibleFrame: visibleFrame
        )
        XCTAssertEqual(restored, NSSize(width: 340, height: 725))
    }

    private func makeCalendarHost(
        contentHeight: CGFloat, width: CGFloat = 360, usesLiquidGlass: Bool = false
    ) -> PopoverSizingHostingController {
        // Two 42 pt bars plus the two 8 pt gaps use 100 pt outside the content.
        let panel = CalendarPopoverScrollView(displayedMonth: .distantPast, presentationGeneration: 0) {
            Color.clear.frame(height: 42)
        } content: {
            Color.clear.frame(height: contentHeight)
        } footer: {
            Color.clear.frame(height: 42)
        }
        .environment(\.usesLiquidGlass, usesLiquidGlass)
        .frame(width: width)
        let controller = PopoverSizingHostingController(rootView: AnyView(panel))
        controller.sizingOptions = .preferredContentSize
        _ = controller.view.fittingSize
        return controller
    }

    func testAvailableHeightFloorsAtMinimumForDegenerateLayouts() {
        let height = PopoverSizing.availableHeight(
            anchorButtonFrameInScreen: NSRect(x: 1200, y: 5, width: 44, height: 25),
            visibleFrame: NSRect(x: 0, y: 100, width: 1440, height: 875)
        )

        XCTAssertEqual(height, PopoverSizing.minimumHeight)
    }

    func testHostingControllerPassesThroughPreferredContentSizeWithoutLimit() {
        let controller = PopoverSizingHostingController(rootView: AnyView(EmptyView()))
        controller.preferredContentSize = NSSize(width: 340, height: 1200)

        XCTAssertEqual(controller.preferredContentSize, NSSize(width: 340, height: 1200))
    }

    func testHostingControllerClampsPreferredContentSizeHeight() {
        let controller = PopoverSizingHostingController(rootView: AnyView(EmptyView()))
        controller.maximumContentHeight = 838
        controller.preferredContentSize = NSSize(width: 340, height: 1200)

        XCTAssertEqual(controller.preferredContentSize, NSSize(width: 340, height: 838))
    }
}
