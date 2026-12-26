import CoreGraphics

enum WeatherDetailWindowSizing {
    static let width: CGFloat = 336
    static let idealHeight: CGFloat = 560
    static let rowHeight: CGFloat = 38

    static func listHeight(dayCount: Int) -> CGFloat {
        CGFloat(min(dayCount, 10)) * rowHeight
    }

    static func panelSize(for fittingSize: CGSize, availableHeight: CGFloat) -> CGSize {
        let preferredHeight = fittingSize.height > 0 ? fittingSize.height : idealHeight
        return CGSize(width: width, height: min(preferredHeight, max(0, availableHeight)))
    }
}
