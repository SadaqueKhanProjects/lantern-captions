import AppKit

final class CaptionPanel: NSPanel {
    private var dictionary = false
    private var previousFrame: CGRect?
    private var standardStyle: NSWindow.StyleMask?
    override var canBecomeKey: Bool { true }
    var area: CGRect { screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? frame }
    var titleHeight: CGFloat { frame.height - contentRect(forFrameRect: frame).height }

    func allowedSize(_ proposed: CGSize) -> CGSize {
        if previousFrame != nil { return proposed }
        let minimum = PanelLayout.minimumHeight(width: proposed.width, dictionary: dictionary)
        return CGSize(width: proposed.width, height: max(proposed.height, minimum + titleHeight))
    }

    func constrainAfterResize() {
        guard previousFrame == nil else { return }
        // Dragging a side in can put the taller, stacked footer below the Dock.
        let safe = PanelLayout.constrained(frame, in: area, dictionary: dictionary, title: titleHeight)
        if safe != frame { setFrame(safe, display: true) }
    }

    func setDictionary(_ visible: Bool, restoring: Bool = false) {
        let change = restoring || dictionary == visible ? 0 : (visible ? PanelLayout.dictionaryWidth : -PanelLayout.dictionaryWidth)
        dictionary = visible
        var target = previousFrame ?? frame
        target.size.width += change
        target.origin.x -= change
        if previousFrame != nil {
            // Mode changes only affect the sidebar inside the fitted bounds.
            previousFrame = target
            return
        }
        applyRegularSize(target, in: area)
    }

    private func applyRegularSize(_ target: CGRect, in area: CGRect) {
        contentMinSize = CGSize(width: PanelLayout.captionWidth + (dictionary ? PanelLayout.dictionaryWidth : 0),
                                height: PanelLayout.stripHeight)
        setFrame(PanelLayout.constrained(target, in: area, dictionary: dictionary, title: titleHeight), display: true)
    }

    func placeStrip(_ target: CGRect, paired: Bool = false) {
        if previousFrame == nil {
            previousFrame = frame
            if paired {
                // The player determines the position and width. Remove the
                // unused drag bar between the picture and the first line.
                standardStyle = styleMask
                styleMask.subtract([.titled, .resizable])
                isMovable = false
            }
            contentMinSize = SubtitleLayout.minimum
        }
        if frame != target { setFrame(target, display: true) }
    }

    func restoreWindow() {
        guard let previousFrame else { return }
        self.previousFrame = nil
        if let standardStyle {
            styleMask = standardStyle
            self.standardStyle = nil
            isMovable = true
            isMovableByWindowBackground = true
            title = "Lantern"
        }
        let screens = NSScreen.screens
        let index = SubtitleLayout.display(for: previousFrame, in: screens.map(\.frame))
        applyRegularSize(previousFrame, in: index.map { screens[$0].visibleFrame } ?? area)
    }

    // Handle keys only when this panel receives them. A global monitor would
    // also zoom Lantern when the user is trying to zoom a browser.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard let key = event.charactersIgnoringModifiers,
              flags == .command || (flags == [.command, .shift] && (key == "+" || key == "=")),
              let size = CaptionZoom.shortcut(key, from: UserDefaults.standard.object(forKey: CaptionZoom.key) as? Double ?? 1)
        else { return super.performKeyEquivalent(with: event) }
        UserDefaults.standard.set(size, forKey: CaptionZoom.key)
        return true
    }
}
