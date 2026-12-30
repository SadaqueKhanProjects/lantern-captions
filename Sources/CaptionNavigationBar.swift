import SwiftUI

/// The controls stay outside the scrolling caption, even with large text.
struct CaptionNavigationBar: View {
    @ObservedObject var session: Session
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 2 : 6) {
            tool("chevron.left", "Previous caption", action: session.previousCaption)
                .keyboardShortcut(.leftArrow, modifiers: .option)
                .disabled(!session.canGoBack)
            Text("\(session.captionPosition) of \(session.captionCount)")
                .foregroundStyle(muted).monospacedDigit()
            tool("chevron.right", "Next caption", action: session.nextCaption)
                .keyboardShortcut(.rightArrow, modifiers: .option)
                .disabled(!session.canGoForward)
            Spacer(minLength: 2)
            if session.phase == .live && session.followingLive {
                HStack(spacing: 5) {
                    if session.inactivity == .listening {
                        Circle().frame(width: 6, height: 6)
                        Text("Live")
                    } else {
                        Text("Latest").foregroundStyle(muted)
                    }
                }
                .foregroundStyle(mint)
                .padding(.trailing, 6)
            } else if session.canGoForward || session.phase == .live {
                if !compact, session.newerCount > 0 {
                    Text("\(session.newerCount) new").monospacedDigit().foregroundStyle(muted)
                }
                Button(action: session.backToLive) {
                    Text(session.phase == .live ? (compact ? "Live" : "Back to live") : "Latest")
                        .fontWeight(.semibold)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .foregroundStyle(amber).background(amber.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.downArrow, modifiers: .option)
                .help("Show the newest caption and follow incoming dialogue")
            }
        }
        .font(.system(size: 12, weight: .medium))
        .lineLimit(1).minimumScaleFactor(0.8)
        .frame(height: 36)
        .padding(.horizontal, compact ? 2 : 15)
    }
}
