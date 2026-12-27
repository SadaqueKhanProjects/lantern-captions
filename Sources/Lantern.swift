import AppKit
import SwiftUI

@main
@MainActor
final class Lantern: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let session = Session()
    private var panel: NSPanel!

    static func main() {
        let app = NSApplication.shared
        let delegate = Lantern()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureMenu()
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1000, height: 700)
        let frame = NSRect(x: screen.maxX - 446, y: screen.midY - 166, width: 422, height: 332)
        let window = NSPanel(contentRect: frame,
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        panel = window
        window.title = "Lantern"
        window.delegate = self
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = false
        window.titlebarSeparatorStyle = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.isMovableByWindowBackground = true
        window.contentMinSize = NSSize(width: 334, height: 238)
        let view = CaptionView(session: session) { [weak window] pinned in
            window?.level = pinned ? .floating : .normal
        }
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        window.contentView = host
        window.setFrameAutosaveName("LanternPanel")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func configureMenu() {
        let menu = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "Quit Lantern", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = app
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = menu
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panel?.makeKeyAndOrderFront(nil)
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(nil)
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard session.active else { return canQuit() ? .terminateNow : .terminateCancel }
        session.stop {
            // A cancelled startup may complete synchronously, before this method returns.
            DispatchQueue.main.async { sender.reply(toApplicationShouldTerminate: self.canQuit()) }
        }
        return .terminateLater
    }

    private func canQuit() -> Bool {
        guard session.saveFailed else { return true }
        let alert = NSAlert()
        alert.messageText = "This session couldn’t be saved."
        alert.informativeText = "Keep Lantern open to review the captions or try saving again."
        alert.addButton(withTitle: "Keep Open")
        alert.addButton(withTitle: "Quit Without Saving")
        return alert.runModal() == .alertSecondButtonReturn
    }
}
