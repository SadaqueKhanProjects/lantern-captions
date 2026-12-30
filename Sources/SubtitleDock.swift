import AppKit
import Combine

@MainActor
final class SubtitleDock: ObservableObject {
    weak var panel: CaptionPanel?
    @Published private(set) var active = false
    @Published private(set) var busy = false
    @Published private(set) var waiting = false
    @Published var message: String?

    private var selected: PlayerWindow?
    var paired: Bool { selected != nil }
    private var adjustment: PlayerAdjustment?
    private var watcher: Task<Void, Never>?
    private var pinned = true

    func pin(_ enabled: Bool) {
        pinned = enabled
        panel?.level = enabled && !waiting ? .floating : .normal
    }

    func plan(_ player: PlayerWindow) -> SubtitleLayout.Plan {
        let screens = NSScreen.screens
        guard panel != nil, let index = SubtitleLayout.display(for: player.frame, in: screens.map(\.frame)),
              !player.frame.contains(screens[index].frame) else { return .unavailable }
        return SubtitleLayout(area: screens[index].visibleFrame, title: 0).plan(below: player.frame)
    }

    func placeManually() {
        guard !active, !busy, let panel else { return }
        active = true
        panel.placeStrip(SubtitleLayout(area: panel.area, title: panel.titleHeight).manual)
    }

    // Require the exact plan the user saw. A move between the picker and
    // confirmation must never turn "Fit" into permission to resize.
    func arrange(_ choice: PlayerWindow, confirmed: SubtitleLayout.Plan) async {
        guard !active, !busy, let panel else { return }
        busy = true
        defer { busy = false }
        message = nil
        guard PlayerWindows.current(choice) == choice, plan(choice) == confirmed else {
            message = "The window changed. Refresh and select it again."
            return
        }
        if case .shorten(let height) = confirmed {
            guard PlayerWindows.resize(choice, toHeight: height) else {
                message = "Couldn’t resize this window. Drag its bottom edge up, then refresh."
                return
            }
            adjustment = PlayerAdjustment(original: choice, height: height)
            // Some players apply AXSize asynchronously or enforce a minimum.
            try? await Task.sleep(for: .milliseconds(250))
        }
        guard let actual = PlayerWindows.current(choice), case .place(let frame) = plan(actual) else {
            undoAdjustment()
            message = "There isn’t enough room. Shorten the player or exit full screen, then refresh."
            return
        }
        if adjustment?.matches(actual) == false { adjustment = nil }
        selected = actual
        active = true
        panel.placeStrip(frame, paired: true)
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(600)) } catch { break }
                guard let self else { break }
                self.follow()
            }
        }
    }

    // After setup, only move Lantern. If the player takes the space back,
    // lower the strip until there is room. Leave the Dock icon available
    // to bring back the controls without resizing the player.
    private func follow() {
        guard let selected, let panel, !panel.inLiveResize, !panel.isMiniaturized else { return }
        let player = PlayerWindows.current(selected)
        if let player, adjustment?.matches(player) == false { adjustment = nil }
        guard let player, case .place(let frame) = plan(player) else {
            if !waiting {
                waiting = true
                panel.level = .normal
                if player != nil { panel.orderBack(nil) }
            }
            return
        }
        panel.placeStrip(frame, paired: true)
        if waiting {
            waiting = false
            pin(pinned)
            panel.orderFront(nil)
        }
    }

    private func undoAdjustment() {
        defer { adjustment = nil }
        guard let adjustment, let actual = PlayerWindows.current(adjustment.original),
              adjustment.matches(actual) else { return }
        _ = PlayerWindows.resize(actual, toHeight: adjustment.original.frame.height)
    }

    func restore() {
        watcher?.cancel()
        watcher = nil
        selected = nil
        undoAdjustment()
        waiting = false
        pin(pinned)
        active = false
        panel?.restoreWindow()
    }
}
