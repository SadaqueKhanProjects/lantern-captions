import Foundation

/// Keep the existing text-size preference. Snap the settled value to a tenth
/// so alternating + and − always returns to exactly the same size.
enum CaptionZoom {
    static let key = "size"
    static let range = 0.7...1.5

    static func bounded(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(range.upperBound, max(range.lowerBound, value))
    }

    static func snapped(_ value: Double) -> Double {
        (bounded(value) * 10).rounded() / 10
    }

    static func shortcut(_ key: String, from scale: Double) -> Double? {
        switch key {
        case "+", "=": return snapped(scale + 0.1)
        case "-": return snapped(scale - 0.1)
        case "0": return 1
        default: return nil
        }
    }
}
