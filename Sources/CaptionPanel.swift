import AppKit

final class CaptionPanel: NSPanel {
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
