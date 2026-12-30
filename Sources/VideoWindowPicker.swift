import SwiftUI

@MainActor
struct VideoWindowPicker: View {
    @ObservedObject var dock: SubtitleDock
    @State private var windows: [PlayerWindow] = []
    @State private var choice: CGWindowID?
    @State private var trusted = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Label("Fit below video", systemImage: "rectangle.bottomthird.inset.filled")
                    .font(.headline)
                Spacer()
                if dock.busy { ProgressView().controlSize(.small) }
                tool("arrow.clockwise", "Refresh windows", action: refresh)
                tool("xmark", "Close", action: { dismiss() })
            }
            if windows.isEmpty {
                Text("Open a video in a window at least 560 points wide, then refresh. Exit full screen to leave space for captions.")
            } else {
                Picker("Video window", selection: $choice) {
                    Text("Choose a window…").tag(nil as CGWindowID?)
                    ForEach(Array(windows.enumerated()), id: \.element.id) { index, window in
                        Text("\(index + 1). \(window.name) · \(Int(window.frame.width)) × \(Int(window.frame.height))")
                            .tag(Optional(window.id))
                    }
                }
                .onChange(of: choice) { _, _ in dock.message = nil }
                if let player = windows.first(where: { $0.id == choice }) {
                    options(player, plan: dock.plan(player))
                } else {
                    Text("Windows appear front to back. Bring the video forward first if two windows look alike.")
                }
            }
            if let message = dock.message {
                Text(message).foregroundStyle(amber)
            }
            Divider()
            HStack {
                Button("Place strip only") { dock.placeManually() }
                Text("Arrange the video yourself.").foregroundStyle(muted)
            }
            Text("Window selection only affects layout. Lantern still listens to all Mac playback.")
                .font(.caption).foregroundStyle(muted)
        }
        .disabled(dock.busy)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 350, alignment: .leading)
        .padding(18)
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            trusted = PlayerWindows.canResize
        }
    }

    private func refresh() {
        windows = PlayerWindows.choices()
        if !windows.contains(where: { $0.id == choice }) { choice = nil }
        trusted = PlayerWindows.canResize
        dock.message = nil
    }

    @ViewBuilder
    private func options(_ window: PlayerWindow, plan: SubtitleLayout.Plan) -> some View {
        switch plan {
        case .place:
            Text("Lantern will follow the bottom edge without resizing the window.")
            confirm("Fit below window", window, plan)
        case .shorten(let height):
            Text("Raise the bottom of this window by \(Int(ceil(window.frame.height - height))) points to make room. You can also drag it up yourself and refresh.")
            if trusted {
                confirm("Make room & fit", window, plan)
            } else {
                Text("Automatic resizing needs optional Accessibility access. After granting access, refresh here.")
                    .foregroundStyle(muted)
                Button("Allow window resizing…") { PlayerWindows.requestAccess() }
            }
        case .unavailable:
            Text("Exit full screen and move the video onto one display. Leave space underneath, then refresh.")
        }
    }

    private func confirm(_ title: String, _ window: PlayerWindow, _ plan: SubtitleLayout.Plan) -> some View {
        Button(title) {
            Task { await dock.arrange(window, confirmed: plan) }
        }
        .buttonStyle(.borderedProminent).tint(amber).foregroundStyle(Color.black)
    }
}
