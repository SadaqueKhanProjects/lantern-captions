import CoreGraphics

/// AppKit sizes the whole window. SwiftUI sees just the caption area, after
/// the title bar and optional dictionary have taken their share.
enum PanelLayout {
    static let dictionaryWidth: CGFloat = 230
    static let captionWidth: CGFloat = 334
    static let wideWidth: CGFloat = 824
    static let regularHeight: CGFloat = 290
    static let stripHeight: CGFloat = 192

    static func inlineControls(_ bounds: CGSize) -> Bool {
        bounds.width >= wideWidth && bounds.height < 355
    }

    static func minimumHeight(width: CGFloat, dictionary: Bool) -> CGFloat {
        let available = width - (dictionary ? dictionaryWidth : 0)
        return available >= wideWidth ? stripHeight : regularHeight
    }

    /// Use the current display, including when it is to the left of the main
    /// screen. Leave the Dock and menu bar alone, and keep the bottom edge fixed.
    static func fitted(in area: CGRect, dictionary: Bool, title: CGFloat) -> CGRect {
        let inset = min(12, max(0, (area.width - wideWidth - (dictionary ? dictionaryWidth : 0)) / 2))
        let width = area.width - 2 * inset
        return CGRect(x: area.minX + inset, y: area.minY, width: width,
                      height: min(area.height, minimumHeight(width: width, dictionary: dictionary) + title))
    }

    static func constrained(_ frame: CGRect, in area: CGRect, dictionary: Bool, title: CGFloat) -> CGRect {
        let width = min(area.width, max(frame.width, captionWidth + (dictionary ? dictionaryWidth : 0)))
        let height = min(area.height, max(frame.height, minimumHeight(width: width, dictionary: dictionary) + title))
        return CGRect(x: min(area.maxX - width, max(area.minX, frame.minX)),
                      y: min(area.maxY - height, max(area.minY, frame.minY)),
                      width: width, height: height)
    }
}
