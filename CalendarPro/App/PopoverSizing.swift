import AppKit
import SwiftUI

enum PopoverSizing {
    /// Gap reserved between the status bar button and the popover
    /// (NSPopover arrow gap plus a top-edge margin).
    static let verticalSpacingMargin: CGFloat = 12

    /// Popover height floor for degenerate screen layouts.
    static let minimumHeight: CGFloat = 280

    /// Maximum usable popover height below the anchor button, with the
    /// spacing margin subtracted and the floor applied.
    static func availableHeight(
        anchorButtonFrameInScreen: NSRect,
        visibleFrame: NSRect
    ) -> CGFloat {
        let spaceBelowButton = anchorButtonFrameInScreen.minY - visibleFrame.minY
        return max(spaceBelowButton - verticalSpacingMargin, minimumHeight)
    }
}

/// SwiftUI host that keeps the popover on screen: the popover resizes with the
/// SwiftUI content (e.g. expanding board sections), so the preferredContentSize
/// getter clamps the height to maximumContentHeight. Writes still go through
/// super, so behavior is native until a limit is set.
final class PopoverSizingHostingController: NSHostingController<AnyView> {
    /// Height cap; nil means no limit yet (before the first show).
    var maximumContentHeight: CGFloat?

    /// Reopening on a larger screen must use the content's natural size,
    /// even when the previous popover frame was constrained.
    func sizeForPresentation(anchorButtonFrameInScreen: NSRect, visibleFrame: NSRect) -> NSSize {
        maximumContentHeight = PopoverSizing.availableHeight(
            anchorButtonFrameInScreen: anchorButtonFrameInScreen,
            visibleFrame: visibleFrame
        )
        return preferredContentSize
    }

    override var preferredContentSize: NSSize {
        get {
            let size = super.preferredContentSize
            guard let maximumContentHeight else { return size }
            return NSSize(
                width: size.width,
                height: min(size.height, maximumContentHeight)
            )
        }
        set { super.preferredContentSize = newValue }
    }
}
