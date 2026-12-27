import AppKit
import Combine
import SwiftUI

@main
@MainActor
final class Lantern: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let session = Session()
    private var panel: NSPanel!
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
            self.checkInPanel.show(deadline: window.deadline, onContinue: { [weak self] in
                self?.session.respond(to: window, keepListening: true)
            }, onStop: { [weak self] in
                self?.session.respond(to: window, keepListening: false)
            })
        }
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1000, height: 700)
        // AppKit restores an existing LanternPanel frame after this first-run default.
        let height = min(530, max(290, screen.height - 64))
        let frame = NSRect(x: screen.maxX - 446, y: screen.midY - height / 2, width: 422, height: height)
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
        window.contentMinSize = NSSize(width: 334, height: 290)
        let view = CaptionView(session: session, pinWindow: { [weak self] pinned in
            self?.panel.level = pinned ? .floating : .normal
        }, resizeDictionary: { [weak self] visible in
            self?.resize(dictionary: visible)
        })
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        window.contentView = host
        window.setFrameAutosaveName("LanternPanel")
        let defaults = UserDefaults.standard
        // Make room for a second sentence when upgrading from a single-caption
        // default. Preserve customised sizes and all subsequent adjustments.
        if !defaults.bool(forKey: "feedSized") {
            let oldHeight = window.contentRect(forFrameRect: window.frame).height
            if [332, 376].contains(oldHeight), oldHeight < height {
                let top = window.frame.maxY
                window.setContentSize(NSSize(width: window.frame.width, height: height))
                var frame = window.frame
                frame.origin.y = top - frame.height
                window.setFrame(window.constrainFrameRect(frame, to: window.screen), display: false)
            }
            defaults.set(true, forKey: "feedSized")
        }
        let visible = ReadingPreferences.initialSidebar()
        resize(dictionary: visible, restoring: defaults.bool(forKey: "dictionarySized"))
        defaults.set(true, forKey: "dictionarySized")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // Keep the caption side at its existing width when showing or hiding the dictionary.
    private func resize(dictionary visible: Bool, restoring: Bool = false) {
        guard let window = panel else { return }
        let area = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
        let minWidth: CGFloat = 334 + (visible ? dictionaryWidth : 0)
        var frame = window.frame
        let change: CGFloat = restoring ? 0 : (visible ? dictionaryWidth : -dictionaryWidth)
        let width = min(area.width, max(minWidth, frame.width + change))
        frame.origin.x = min(area.maxX - width, max(area.minX, frame.maxX - width))
        frame.size.width = width
        window.contentMinSize = NSSize(width: minWidth, height: window.contentMinSize.height)
        window.setFrame(frame, display: true)
    }

    private func configureMenu() {
        let menu = NSMenu()
        let app = NSMenu()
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
        guard session.active else { return .terminateNow }
        session.stop {
            // A cancelled startup may complete synchronously, before this method returns.
            DispatchQueue.main.async { sender.reply(toApplicationShouldTerminate: true) }
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        session.clearHistory()
    }
}
