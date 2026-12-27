import AppKit
import Combine
import SwiftUI

@main
@MainActor
final class Lantern: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let session = Session()
    private var panel: NSPanel!
    private var historyPanel: NSPanel?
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
        let frame = NSRect(x: screen.maxX - 446, y: screen.midY - 188, width: 422, height: 376)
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
            self?.historyPanel?.level = pinned ? .floating : .normal
        }, openHistory: { [weak self] page in self?.showHistory(page) },
           resizeDictionary: { [weak self] visible in
               guard let self else { return }
               self.resize(self.panel, dictionary: visible)
           })
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        window.contentView = host
        window.setFrameAutosaveName("LanternPanel")
        let defaults = UserDefaults.standard
        let visible = ReadingPreferences.initialSidebar()
        resize(window, dictionary: visible, restoring: defaults.bool(forKey: "dictionarySized"))
        defaults.set(true, forKey: "dictionarySized")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // Keep the caption side at its existing width when showing or hiding the dictionary.
    private func resize(_ window: NSPanel, dictionary visible: Bool, restoring: Bool = false) {
        let area = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
        let minWidth: CGFloat = 334 + (visible ? dictionaryWidth : 0)
        var frame = window.frame
        let change: CGFloat = restoring ? 0 : (visible ? dictionaryWidth : -dictionaryWidth)
        let width = min(area.width, max(minWidth, frame.width + change))
        frame.origin.x = min(area.maxX - width, max(area.minX, frame.maxX - width))
        frame.size.width = width
        let minHeight: CGFloat = window === panel ? 290 : 220
        frame.size.height = max(minHeight, frame.height)
        window.contentMinSize = NSSize(width: minWidth, height: minHeight)
        window.setFrame(frame, display: true)
    }

    private func showHistory(_ page: HistoryPage) {
        let screen = panel.screen?.visibleFrame ?? panel.frame
        let width: CGFloat = 410
        let x = panel.frame.minX - width - 12
        let height = min(580, screen.height - 48)
        let frame = NSRect(x: x >= screen.minX ? x : panel.frame.maxX + 12,
                           y: max(screen.minY, panel.frame.maxY - height),
                           width: width, height: height)
        let window = historyPanel ?? NSPanel(contentRect: frame,
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        historyPanel = window
        window.title = "Lantern · History"
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.appearance = panel.appearance
        window.level = panel.level
        window.collectionBehavior = panel.collectionBehavior
        window.titlebarSeparatorStyle = .none
        window.contentMinSize = NSSize(width: 334, height: 220)
        window.delegate = self
        let view = HistoryPanel(session: session, initial: page) { [weak self, weak window] visible in
            guard let window else { return }
            self?.resize(window, dictionary: visible)
        }
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        window.contentView = host
        window.setFrameAutosaveName("LanternHistory")
        resize(window, dictionary: ReadingPreferences.initialSidebar(detached: true), restoring: true)
        window.setFrame(window.constrainFrameRect(window.frame, to: panel.screen), display: false)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === historyPanel {
            historyPanel?.contentView = nil
            historyPanel = nil
        }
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
        if sender === historyPanel { return true }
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
