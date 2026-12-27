import SwiftUI

private let amber = Color(red: 1, green: 0.76, blue: 0.47)
private let muted = Color(red: 0.67, green: 0.72, blue: 0.75)
private let mint = Color(red: 0.43, green: 0.88, blue: 0.74)
private let preview = Caption(english: "Where are we going today?",
                              chinese: "我们今天去哪里？",
                              pinyin: "Wǒ men jīn tiān qù nǎ lǐ?", lagMs: 0)

struct CaptionView: View {
    @ObservedObject var session: Session
    var pinWindow: (Bool) -> Void
    @AppStorage("pin") private var pinned = true
    @AppStorage("size") private var size = 1.0
    @AppStorage("english") private var showEnglish = true
    @AppStorage("hanzi") private var showChinese = true
    @AppStorage("pinyin") private var showPinyin = true
    @AppStorage("opacity") private var opacity = 0.97
    @State private var settings = false
    @State private var history = false
    @State private var copied = false
    @State private var copyTask: Task<Void, Never>?

    private var example: Bool { session.phase == .idle }
    private var heading: String {
        if history { return "Recent · \(session.lines.count)" }
        if example { return "Preview" }
        if session.phase == .live { return "Live" }
        if session.phase == .paused { return "Paused" }
        return "Starting"
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if history {
                recent
            } else if let issue = session.issue {
                problem(issue)
            } else if let current = session.current {
                reading(current)
            } else if example {
                reading(preview)
            } else {
                waiting
            }
            if let warning = session.warning {
                Text(warning).font(.callout).foregroundStyle(amber).padding(.bottom, 8)
            }
            if session.saveFailed {
                HStack {
                    Text("Session not saved").foregroundStyle(amber)
                    Button("Retry") { session.retrySave() }
                }
            }
            footer
        }
        .background(
            LinearGradient(colors: [Color(red: 0.12, green: 0.16, blue: 0.19),
                                    Color(red: 0.064, green: 0.085, blue: 0.106)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .opacity(opacity)
        )
        .preferredColorScheme(.dark)
        .onAppear { pinWindow(pinned) }
        .onChange(of: pinned) { _, value in pinWindow(value) }
        .onChange(of: session.issue) { _, problem in if problem != nil { history = false } }
        .onChange(of: session.current?.id) { _, _ in copied = false }
    }

    private var header: some View {
        HStack(spacing: 5) {
            HStack(spacing: 8) {
                Circle().fill(session.phase == .live ? mint : amber).frame(width: 7, height: 7)
                Text(heading.uppercased()).font(.system(size: 11, weight: .bold, design: .rounded))
                    .tracking(1.5).lineLimit(1)
            }
            .foregroundStyle(session.phase == .live ? mint : amber)
            Spacer()
            if !history && session.current != nil {
                tool(copied ? "checkmark" : "doc.on.doc", "Copy current caption") {
                    guard let line = session.current else { return }
                    let board = NSPasteboard.general
                    board.clearContents()
                    board.setString([line.pinyin, line.chinese, line.english].joined(separator: "\n"), forType: .string)
                    copied = true
                    copyTask?.cancel()
                    copyTask = Task {
                        try? await Task.sleep(for: .seconds(1.3))
                        if !Task.isCancelled { copied = false }
                    }
                }
            }
            tool("clock.arrow.circlepath", history ? "Back to current caption" : "Recent captions", history) {
                history.toggle()
            }.disabled(session.lines.isEmpty)
            tool(pinned ? "pin.fill" : "pin", pinned ? "Unpin window" : "Keep above video", pinned) {
                pinned.toggle()
            }
            tool("slider.horizontal.3", "Reading settings", settings) {
                settings.toggle()
            }.popover(isPresented: $settings, arrowEdge: .bottom) { preferences }
        }
        .padding(.leading, 23).padding(.trailing, 15).frame(height: 48)
    }

    private func tool(_ icon: String, _ hint: String, _ active: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium))
                .foregroundStyle(active ? amber : muted)
                .frame(width: 29, height: 28)
                .background(active ? amber.opacity(0.12) : .clear,
                            in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(hint).accessibilityLabel(hint)
    }

    private func lines(_ caption: Caption, scale: Double) -> some View {
        VStack(alignment: .leading, spacing: 11 * scale) {
            if showPinyin {
                Text(caption.pinyin).font(.system(size: 25 * scale, weight: .medium, design: .rounded))
                    .foregroundStyle(amber).lineSpacing(3)
            }
            if showChinese {
                Text(caption.chinese).font(.system(size: 29 * scale, weight: .medium))
                    .tracking(1.2).foregroundStyle(.white).lineSpacing(3)
            }
            if showEnglish {
                Text(caption.english).font(.system(size: 17 * scale))
                    .foregroundStyle(Color(white: 0.79)).lineSpacing(2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private func reading(_ caption: Caption) -> some View {
        ViewThatFits(in: .vertical) {
            lines(caption, scale: size)
            lines(caption, scale: size * 0.88)
            lines(caption, scale: max(0.70, size * 0.76))
            ScrollView {
                lines(caption, scale: max(0.70, size * 0.76))
            }.id(caption.id)
        }
        .padding(.horizontal, 23).padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var recent: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(spacing: 15) {
                    ForEach(session.lines.reversed()) { line in
                        lines(line.caption, scale: size * 0.76)
                        Divider()
                    }
                }.padding(.horizontal, 22).padding(.vertical, 6)
            }
            HStack {
                if let item = session.lastSaved {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                }
                Spacer()
                Button("Back to captions") { history = false }.foregroundStyle(amber)
            }.buttonStyle(.plain).padding(.horizontal, 23).padding(.vertical, 10)
        }
    }

    @ViewBuilder private var waiting: some View {
        VStack(spacing: 12) {
            if session.phase == .loading || session.phase == .requesting {
                ProgressView().controlSize(.small)
                Text(session.phase == .loading ? "Preparing English and Mandarin…" : "Allow system audio access to begin.")
            } else {
                Image(systemName: "waveform").font(.system(size: 31)).foregroundStyle(amber)
                Text(session.active ? (session.hasSound ? "Listening for English…" : "Play a video with English audio.") :
                    "Start listening to resume captions.")
            }
        }
        .font(.system(size: 15)).foregroundStyle(muted)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func problem(_ message: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Label(session.needsAccess ? "Allow Mac audio" : "Listening stopped",
                      systemImage: "exclamationmark.circle").font(.headline).foregroundStyle(amber)
                Text(message).font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
                if session.needsAccess {
                    Button("Open System Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 23)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform").font(.system(size: 17, weight: .medium))
                .foregroundStyle(session.hasSound ? mint : muted)
            VStack(alignment: .leading, spacing: 3) {
                Text(session.lastSaved == nil ? session.phase.rawValue : "Session saved").font(.system(size: 13, weight: .medium))
                Text(session.phase == .live && !session.hasSound ? "Waiting for audio" : "English → Mandarin")
                    .font(.system(size: 11)).foregroundStyle(muted)
            }.lineLimit(1)
            Spacer(minLength: 0)
            Button {
                history = false
                session.toggle()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: session.active ? "stop.fill" : "play.fill").font(.system(size: 11))
                    Text(session.active ? "Stop" : "Start listening").fixedSize()
                        .font(.system(size: 13, weight: .semibold))
                }
                .padding(.horizontal, 14).frame(height: 35)
                .foregroundStyle(session.active ? .white : Color(white: 0.09))
                .background(session.active ? Color.white.opacity(0.12) : amber,
                            in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(session.phase == .finishing || session.saveFailed)
            .help("Listen to all Mac playback. No microphone or screen images.")
        }
        .padding(.horizontal, 19).frame(height: 65)
        .background(Color.black.opacity(0.10))
        .overlay(alignment: .top) { Divider() }
    }

    private var preferences: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Reading settings").font(.headline)
            HStack {
                Text("A").font(.caption)
                Slider(value: $size, in: 0.7...1.5, step: 0.1).accessibilityLabel("Text size")
                Text("A").font(.title2)
            }
            Toggle("Pinyin", isOn: $showPinyin).disabled(!showChinese && !showEnglish)
            Toggle("Chinese characters", isOn: $showChinese).disabled(!showPinyin && !showEnglish)
            Toggle("English", isOn: $showEnglish).disabled(!showChinese && !showPinyin)
            Divider()
            Text("Background opacity").font(.subheadline)
            Slider(value: $opacity, in: 0.4...1).accessibilityLabel("Background opacity")
            Toggle("Save sessions on this Mac", isOn: $session.autosave)
            Text("Only text is saved. Lantern listens to all Mac playback, including other apps.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 218).padding(18).tint(amber)
    }
}
