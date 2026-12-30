import AppKit
import Combine
import SwiftUI

@main
@MainActor
final class Lantern: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let session = Session()
    private var panel: CaptionPanel!
    private let checkInPanel = CheckInPanel()
    private var checkInSubscription: AnyCancellable?

    static func main() {
        let app = NSApplication.shared
        let delegate = Lantern()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureMenu()
        checkInSubscription = session.$checkIn.sink { [weak self] window in
            guard let self else { return }
            guard let window else {
                self.checkInPanel.dismiss()
                return
            }
            self.checkInPanel.show(for: window, onContinue: { [weak self] in
                self?.session.respond(to: window, keepListening: true)
            }, onStop: { [weak self] in
                self?.session.respond(to: window, keepListening: false)
            })
        }
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1000, height: 700)
        // AppKit restores an existing LanternPanel frame after this first-run default.
        let height = min(420, max(PanelLayout.regularHeight, screen.height - 64))
        let frame = NSRect(x: screen.maxX - 446, y: screen.midY - height / 2, width: 422, height: height)
        let window = CaptionPanel(contentRect: frame,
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
        window.contentMinSize = NSSize(width: PanelLayout.captionWidth, height: PanelLayout.stripHeight)
        let view = CaptionView(session: session, pinWindow: { [weak self] pinned in
            self?.panel.level = pinned ? .floating : .normal
        }, resizeDictionary: { [weak self] visible in
            self?.panel.setDictionary(visible)
        }, fitBelowVideo: { [weak self] fit in
            self?.panel.fitBelowVideo(fit)
        })
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        window.contentView = host
        window.setFrameAutosaveName("LanternPanel")
        let defaults = UserDefaults.standard
        let visible = ReadingPreferences.initialSidebar()
        panel.setDictionary(visible, restoring: defaults.bool(forKey: "dictionarySized"))
        defaults.set(true, forKey: "dictionarySized")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        panel.allowedSize(frameSize)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        panel.constrainAfterResize()
    }

    private func configureMenu() {
        let menu = NSMenu()
        let app = NSMenu()
        // AppKit reads both the release number and the build from Info.plist.
        app.addItem(withTitle: "About Lantern", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                    keyEquivalent: "").target = NSApp
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Lantern", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = app
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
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

    func applicationDidBecomeActive(_ notification: Notification) {
        session.expireHistory()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Keep the only in-memory copy until the requested save succeeds or fails.
        if session.exporting { return .terminateCancel }
        guard session.active else { return .terminateNow }
        session.stop {
            // A cancelled startup may complete synchronously, before this method returns.
            DispatchQueue.main.async { sender.reply(toApplicationShouldTerminate: true) }
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Keep the user's regular panel geometry for the next launch.
        panel?.fitBelowVideo(false)
        session.clearHistory()
    }
}
