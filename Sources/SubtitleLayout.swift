import CoreGraphics

/// All distances are AppKit points, with the origin at the bottom left.
/// Size the strip once per player layout, never in response to a caption.
struct SubtitleLayout {
    enum Plan: Equatable {
        case place(CGRect)
        case shorten(height: CGFloat)
        case unavailable
    }

    static let minimum = CGSize(width: 560, height: 134)
    static let gap: CGFloat = 4
    let area: CGRect
    let title: CGFloat

    private var height: CGFloat {
        max(144, min(164, (area.height * 0.16).rounded())) + title
    }

    var manual: CGRect {
        CGRect(x: area.minX, y: area.minY, width: area.width, height: min(area.height, height))
    }

    func plan(below player: CGRect) -> Plan {
        let left = max(area.minX, player.minX).rounded(.up)
        let right = min(area.maxX, player.maxX).rounded(.down)
        let top = min(player.minY - Self.gap, area.maxY).rounded(.down)
        let room = top - area.minY
        guard right - left >= Self.minimum.width, player.intersects(area) else { return .unavailable }
        if room >= Self.minimum.height + title {
            let use = min(height, room)
            return .place(CGRect(x: left, y: top - use, width: right - left, height: use))
        }
        // Only offer to shorten a window that is on this display. Never
        // resize a player straddling monitors or push its top offscreen.
        let shorter = (player.maxY - area.minY - Self.gap - height).rounded(.down)
        guard area.insetBy(dx: -1, dy: -1).contains(player), shorter >= 240 else { return .unavailable }
        return .shorten(height: shorter)
    }

    static func display(for frame: CGRect, in screens: [CGRect]) -> Int? {
        func overlap(_ index: Int) -> CGFloat {
            let common = frame.intersection(screens[index])
            return common.isNull ? 0 : common.width * common.height
        }
        guard let best = screens.indices.max(by: { overlap($0) < overlap($1) }),
              overlap(best) > 0 else { return nil }
        return best
    }
}
