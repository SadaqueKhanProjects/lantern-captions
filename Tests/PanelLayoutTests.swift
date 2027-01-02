import CoreGraphics

@main enum PanelLayoutTests {
    static func main() {
        precondition(PanelLayout.compactStrip(width: 759))
        precondition(!PanelLayout.compactStrip(width: 760))
        for sidebar in [true, false] {
            let extra = sidebar ? PanelLayout.dictionaryWidth : 0
            let threshold = extra + PanelLayout.wideWidth
            precondition(PanelLayout.minimumHeight(width: threshold, dictionary: sidebar) == 192)
            precondition(PanelLayout.minimumHeight(width: threshold - 1, dictionary: sidebar) == 290)
            for width in [CGFloat(1024), threshold, 1280, 1440] {
                let screen = CGRect(x: -width, y: 54, width: width, height: 750)
                let content = CGSize(width: width - extra, height: PanelLayout.stripHeight)
                precondition(PanelLayout.inlineControls(content) == (width >= threshold))
                let narrow = CGRect(x: -600, y: 54, width: 334 + extra, height: 220)
                let taller = PanelLayout.constrained(narrow, in: screen, dictionary: sidebar, title: 28)
                precondition(taller.minY == narrow.minY && taller.height == 318)
                let belowDock = narrow.offsetBy(dx: 0, dy: -98)
                let safe = PanelLayout.constrained(belowDock, in: screen, dictionary: sidebar, title: 28)
                precondition(safe.minY == screen.minY && safe.height == 318)
                // Restore safely even if the monitor or sidebar has changed.
                let saved = CGRect(x: 800, y: 740, width: 422, height: 448)
                let restored = PanelLayout.constrained(saved, in: screen, dictionary: sidebar, title: 28)
                precondition(screen.contains(restored) && restored.width >= 334 + extra)
            }
        }
        let regular = CGRect(x: 82, y: 64, width: 652, height: 448)
        precondition(PanelLayout.constrained(regular, in: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                             dictionary: true, title: 28) == regular)
        let displays = [
            CGRect(x: 0, y: 54, width: 1440, height: 820),
            CGRect(x: -1024, y: -110, width: 1024, height: 690),
            CGRect(x: 0, y: 900, width: 1710, height: 990),
            CGRect(x: 1440, y: 0, width: 2560, height: 1400)
        ]
        for (index, area) in displays.enumerated() {
            precondition(SubtitleLayout.display(for: area, in: displays) == index)
            for title in [CGFloat(0), 28] {
                checkStrip(in: area, title: title)
            }
        }
        let straddling = CGRect(x: -800, y: 0, width: 1000, height: 500)
        precondition(SubtitleLayout.display(for: straddling, in: displays) == 1)
        precondition(SubtitleLayout.display(for: straddling.offsetBy(dx: 0, dy: -900), in: displays) == nil)
        precondition(SubtitleLayout(area: displays[1], title: 28).plan(below: straddling) == .unavailable)
        checkRestoreGuard()
        print("Subtitle placement, sidebar thresholds, edge anchoring and window restoration passed")
    }

    // Only undo our own exact resize. Window numbers can be reused, and
    // the user may have moved the player while captions were running.
    private static func checkRestoreGuard() {
        func window(_ frame: CGRect, id: CGWindowID = 4, pid: pid_t = 5) -> PlayerWindow {
            PlayerWindow(id: id, pid: pid, name: "Test player", frame: frame)
        }
        let old = CGRect(x: -1100, y: 0, width: 900, height: 800)
        let applied = CGRect(x: -1100, y: 160, width: 900, height: 640)
        let change = PlayerAdjustment(original: window(old), height: applied.height)
        precondition(change.matches(window(applied)))
        precondition(!change.matches(window(applied, id: 8)))
        precondition(!change.matches(window(applied, pid: 9)))
        precondition(!change.matches(window(applied.offsetBy(dx: 12, dy: 0))))
        precondition(!change.matches(window(applied.offsetBy(dx: 0, dy: 8))))
        precondition(!change.matches(window(applied.insetBy(dx: 4, dy: 0))))
        precondition(!change.matches(window(old)))
    }

    private static func checkStrip(in area: CGRect, title: CGFloat) {
        let layout = SubtitleLayout(area: area, title: title)
        let manual = layout.manual
        precondition(area.contains(manual) && manual.minY == area.minY && manual.width == area.width)
        precondition((144...164).contains(manual.height - title))

        // Fit against the player even when there is unused space above the Dock.
        var player = CGRect(x: area.minX + 27, y: area.minY + 250, width: 800, height: 340)
        guard case .place(let fit) = layout.plan(below: player) else { preconditionFailure() }
        precondition(area.contains(fit) && !player.intersects(fit))
        precondition(fit.maxY == player.minY - SubtitleLayout.gap && fit.height == manual.height)
        precondition(fit.minX == player.minX && fit.width == player.width)

        // Respect the last usable point. Never cover a pixel of the player.
        player.origin.y = area.minY + SubtitleLayout.minimum.height + title + SubtitleLayout.gap
        guard case .place(let tight) = layout.plan(below: player) else { preconditionFailure() }
        precondition(tight.minY == area.minY && tight.height == SubtitleLayout.minimum.height + title)
        player.origin.y -= 0.5
        guard case .shorten = layout.plan(below: player) else { preconditionFailure() }
        player.size.width = SubtitleLayout.minimum.width - 1
        precondition(layout.plan(below: player) == .unavailable)
        let tooShort = CGRect(origin: area.origin, size: CGSize(width: area.width, height: 300))
        precondition(layout.plan(below: tooShort) == .unavailable)

        // Simulate the top-anchored resize, then re-evaluate the actual new bounds.
        guard case .shorten(let height) = layout.plan(below: area) else { preconditionFailure() }
        let resized = CGRect(x: area.minX, y: area.maxY - height, width: area.width, height: height)
        precondition(layout.plan(below: resized) == .place(manual))
        precondition(resized.minY - manual.maxY == SubtitleLayout.gap)
    }
}
