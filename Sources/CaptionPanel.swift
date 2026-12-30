import AppKit

final class CaptionPanel: NSPanel {
    private var dictionary = false
    private var previousFrame: CGRect?
    private var area: CGRect { screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? frame }
    private var titleHeight: CGFloat { frame.height - contentRect(forFrameRect: frame).height }

    func allowedSize(_ proposed: CGSize) -> CGSize {
        let minimum = PanelLayout.minimumHeight(width: proposed.width, dictionary: dictionary)
        return CGSize(width: proposed.width, height: max(proposed.height, minimum + titleHeight))
    }

    func constrainAfterResize() {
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
        contentMinSize = CGSize(width: PanelLayout.captionWidth + (visible ? PanelLayout.dictionaryWidth : 0),
                                height: PanelLayout.stripHeight)
        if previousFrame != nil {
            // Changing mode while fitted must also restore the correct sidebar width.
            previousFrame = target
            target = PanelLayout.fitted(in: area, dictionary: visible, title: titleHeight)
        }
        setFrame(PanelLayout.constrained(target, in: area, dictionary: visible, title: titleHeight), display: true)
    }

    func fitBelowVideo(_ fit: Bool) {
        if fit {
            previousFrame = frame
            setFrame(PanelLayout.fitted(in: area, dictionary: dictionary, title: titleHeight), display: true)
        } else if let previousFrame {
            self.previousFrame = nil
            setFrame(PanelLayout.constrained(previousFrame, in: area, dictionary: dictionary, title: titleHeight),
                     display: true)
        }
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
