import AppKit
import SwiftUI

/// Independent of the caption window so the prompt still appears while it is
/// minimised. The listening session owns the deadline and both decisions.
@MainActor
final class CheckInPanel {
    private var panel: NSPanel?

    func show(deadline: ContinuousClock.Instant, onContinue: @escaping () -> Void, onStop: @escaping () -> Void) {
        dismiss()
        let card = CheckInCard(deadline: deadline, onContinue: onContinue, onStop: onStop)
        let host = CheckInHost(rootView: card)
        let window = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.title = "Still watching?"
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.level = .floating
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.contentView = host
        if let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            window.setFrameTopLeftPoint(NSPoint(x: area.maxX - window.frame.width - 20, y: area.maxY - 20))
        }
        panel = window
        window.orderFrontRegardless()
    }

    func dismiss() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
}

// A click should work even when the player still has keyboard focus.
private final class CheckInHost: NSHostingView<CheckInCard> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct CheckInCard: View {
    let deadline: ContinuousClock.Instant
    let onContinue: () -> Void
    let onStop: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "waveform")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(amber)
                    .frame(width: 42, height: 42)
                    .background(amber.opacity(0.12), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Still watching?")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        let remaining = ContinuousClock.now.duration(to: deadline).components
                        let seconds = max(0, remaining.seconds + (remaining.attoseconds > 0 ? 1 : 0))
                        Text("Listening stops in \(seconds) \(seconds == 1 ? "second" : "seconds")")
                            .font(.system(size: 13).monospacedDigit())
                            .foregroundStyle(muted)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                Button(action: onStop) {
                    Text("Stop now")
                        .foregroundStyle(.white)
                        .frame(width: 100, height: 36)
                        .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                }
                Button(action: onContinue) {
                    HStack(spacing: 8) {
                        Text("Keep listening")
                        Text("+1 hr").font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.black.opacity(0.1), in: Capsule())
                    }
                    .foregroundStyle(.black.opacity(0.88))
                    .frame(maxWidth: .infinity).frame(height: 36)
                    .background(mint, in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Keep listening")
                .accessibilityHint("Continue for another hour")
            }
            .buttonStyle(.plain)
            .font(.system(size: 13, weight: .semibold))
        }
        .padding(18)
        .frame(width: 338)
        .fixedSize(horizontal: false, vertical: true)
        .background(lanternBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.14)) }
        .preferredColorScheme(.dark)
    }
}
