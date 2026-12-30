import SwiftUI

/// Keep the actions used during playback in one row. Neither a long
/// translation nor a large font can scroll these buttons out of reach.
struct SubtitleControls<Tools: View, Action: View>: View {
    @ObservedObject var session: Session
    @Binding var mode: ReadingMode
    @Binding var size: Double
    @Binding var dictionary: Bool
    @Binding var more: Bool
    let width: CGFloat
    let title: String
    let warning: Bool
    let restore: () -> Void
    @ViewBuilder var tools: () -> Tools
    @ViewBuilder var action: () -> Action

    var body: some View {
        let compact = width < 760
        let alert = warning || session.warning != nil || session.issue != nil
        HStack(spacing: compact ? 3 : 5) {
            if mode != .immersion {
                if width >= 1160 {
                    Button { dictionary.toggle() } label: {
                        HStack {
                            Label("Dictionary", systemImage: "book").fontWeight(.medium)
                            Spacer()
                            Image(systemName: "sidebar.left")
                        }
                        .foregroundStyle(dictionary ? mint : muted)
                        .padding(.horizontal, 10).frame(width: 210, height: 28)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    tool("sidebar.left", dictionary ? "Hide dictionary" : "Show dictionary", dictionary) {
                        dictionary.toggle()
                    }
                }
            }
            if width >= 970 {
                ModeBar(inline: true).frame(width: 284)
            } else {
                Picker("Reading mode", selection: $mode) {
                    ForEach(ReadingMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }.labelsHidden().frame(width: 108)
            }
            Spacer(minLength: 0)
            if session.line != nil && (session.captionCount > 1 || session.phase == .live) {
                CaptionNavigationBar(session: session, compact: compact)
                    .frame(width: compact ? 184 : 298)
            } else {
                Text(title).foregroundStyle(muted).lineLimit(1)
            }
            Spacer(minLength: 0)
            if !compact { ZoomControls(size: $size) }
            tool("rectangle.expand.vertical", "Restore window", true, action: restore)
            tool(alert ? "exclamationmark.triangle" : "ellipsis.circle", "More controls", alert || more) {
                more.toggle()
            }
            .popover(isPresented: $more, content: tools)
            action()
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
        .background(Color.black.opacity(0.16))
        .overlay(alignment: .top) { Divider() }
        .disabled(session.exporting)
    }
}
