import CoreGraphics

@main enum PanelLayoutTests {
    static func main() {
        for sidebar in [true, false] {
            let extra = sidebar ? PanelLayout.dictionaryWidth : 0
            let threshold = extra + PanelLayout.wideWidth
            precondition(PanelLayout.minimumHeight(width: threshold, dictionary: sidebar) == 192)
            precondition(PanelLayout.minimumHeight(width: threshold - 1, dictionary: sidebar) == 290)
            for width in [CGFloat(1024), threshold, 1280, 1440] {
                let screen = CGRect(x: -width, y: 54, width: width, height: 750)
                let fit = PanelLayout.fitted(in: screen, dictionary: sidebar, title: 28)
                precondition(screen.contains(fit) && fit.minY == screen.minY)
                let content = CGSize(width: fit.width - extra, height: fit.height - 28)
                precondition(PanelLayout.inlineControls(content) == (width >= threshold))
                precondition(fit.height == (width >= threshold ? 220 : 318))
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
        print("Strip layout, sidebar thresholds, edge anchoring and window restoration passed")
    }
}
