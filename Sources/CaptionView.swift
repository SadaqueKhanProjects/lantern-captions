import SwiftUI

let amber = Color(red: 1, green: 0.76, blue: 0.47)
let muted = Color(red: 0.67, green: 0.72, blue: 0.75)
let mint = Color(red: 0.43, green: 0.88, blue: 0.74)
private let examples = [
    Caption(english: "Can you give me a hand?", chinese: "你能帮我一下吗？",
            pinyin: "Nǐ néng bāng wǒ yī xià ma?", lagMs: 0, literal: "Can you help me for a moment?"),
    Caption(english: "It's a piece of cake.", chinese: "这太简单了！",
            pinyin: "Zhè tài jiǎn dān le!", lagMs: 0, literal: "This is so easy!"),
    Caption(english: "It's up to you.", chinese: "你决定吧。",
            pinyin: "Nǐ jué dìng ba.", lagMs: 0, literal: "You decide.", sourceLanguage: "ko"),
    Caption(english: "I'm running late.", chinese: "我快迟到了。",
            pinyin: "Wǒ kuài chí dào le.", lagMs: 0, literal: "I'm about to be late.")
].map { HistoryLine(caption: $0) }

@MainActor
struct CaptionView: View {
    @ObservedObject var session: Session
    var pinWindow: (Bool) -> Void
    var resizeDictionary: (Bool) -> Void = { _ in }
    var preferencesStore = ReadingPreferences()
    @State private var revealed: UUID?
    @State private var cursor = FeedCursor()
    @State private var searching = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var confirmClear = false
    @AppStorage("pin") private var pinned = true
    @AppStorage("size") private var size = 1.0
    @AppStorage("english") private var showEnglish = true
    @AppStorage("hanzi") private var showChinese = true
    @AppStorage("pinyin") private var showPinyin = true
    @AppStorage("opacity") private var opacity = 0.97
    @State private var settings = false
    @State private var copied = false
    @State private var copyTask: Task<Void, Never>?

    private var example: Bool { session.phase == .idle && session.lines.isEmpty }
    private var reviewing: Bool { !session.active && !session.lines.isEmpty }
    private var results: [HistoryLine] {
        example ? examples : FeedCursor.filter(session.lines, query: query, mode: preferencesStore.mode)
    }

    var body: some View {
        let lines = results
        let focus = cursor.active(in: lines)?.caption
        DictionaryLayout(caption: focus, visible: preferencesStore.sidebar()) { word in
            panel(lines, focus: focus, word: word)
        }
        .background(lanternBackground.opacity(opacity))
        .preferredColorScheme(.dark)
        .onAppear { pinWindow(pinned) }
        .onChange(of: preferencesStore.sidebar().wrappedValue) { _, value in resizeDictionary(value) }
        .onChange(of: preferencesStore.mode) { _, mode in
            revealed = nil
            if mode == .immersion { query = "" }
        }
        .onChange(of: pinned) { _, value in pinWindow(value) }
        .onChange(of: focus?.id) { _, id in
            copied = false
            if revealed != id { revealed = nil }
        }
        .onChange(of: session.lines.count) { _, _ in
            cursor.reconcile(in: lines)
            if session.lines.isEmpty && searching { finishSearch() }
        }
        .onChange(of: session.phase) { _, phase in
            if phase == .live {
                confirmClear = false
                finishSearch()
            }
        }
        .onChange(of: query) { _, _ in cursor.latest() }
        .alert("Clear all captions?", isPresented: $confirmClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) { session.clearHistory() }
        } message: {
            Text("This removes all sentences in the window. Listening settings won’t change.")
        }
    }

    private func panel(_ lines: [HistoryLine], focus: Caption?, word: CaptionWord?) -> some View {
        VStack(spacing: 0) {
            header(lines, focus: focus)
            ModeBar()
            if searching { searchBar(lines.count) }
            if !lines.isEmpty {
                CaptionFeed(lines: lines, scale: size * 0.88, highlight: word,
                            cursor: $cursor, revealed: $revealed, preview: example, delete: session.delete)
                if let issue = session.issue {
                    Text(issue).font(.callout).foregroundStyle(amber)
                        .lineLimit(2).padding(.horizontal, 18).help(issue)
                    if session.needsAccess { accessButton }
                }
            } else if searching && !query.isEmpty {
                Text("No matching captions").foregroundStyle(muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let issue = session.issue {
                problem(issue)
            } else {
                waiting
            }
            if let warning = session.warning {
                Text(warning).font(.callout).foregroundStyle(amber).padding(.bottom, 8)
            }
            footer
        }
    }

    private func header(_ lines: [HistoryLine], focus: Caption?) -> some View {
        HStack(spacing: 3) {
            if cursor.following {
                Label(example ? "Preview" : "Captions", systemImage: "captions.bubble")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
            } else {
                Button {
                    cursor.latest()
                } label: {
                    Label("Latest", systemImage: "arrow.down.to.line")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 9).frame(height: 26)
                        .foregroundStyle(mint).background(mint.opacity(0.12), in: Capsule())
                }.buttonStyle(.plain).help("Jump to the latest caption and follow new speech")
            }
            Spacer(minLength: 0)
            if lines.count > 1 {
                tool("chevron.up", "Previous sentence") { cursor.move(-1, in: lines) }
                    .disabled(focus?.id == lines.first?.id)
                tool("chevron.down", "Next sentence") { cursor.move(1, in: lines) }
                    .disabled(focus?.id == lines.last?.id)
            }
            if !session.lines.isEmpty {
                tool("magnifyingglass", "Search captions", searching) {
                    if searching { finishSearch() }
                    else { searching = true; searchFocused = true }
                }
            }
            if preferencesStore.mode != .immersion && !preferencesStore.sidebar().wrappedValue {
                tool("sidebar.left", "Show dictionary") { preferencesStore.sidebar().wrappedValue = true }
            }
            if let focus, !example {
                tool(copied ? "checkmark" : "doc.on.doc", "Copy selected caption") {
                    copyCaption(focus, mode: preferencesStore.mode, revealed: revealed)
                    copied = true
                    copyTask?.cancel()
                    copyTask = Task {
                        try? await Task.sleep(for: .seconds(1.3))
                        if !Task.isCancelled { copied = false }
                    }
                }
            }
            tool(pinned ? "pin.fill" : "pin", pinned ? "Unpin window" : "Keep above video", pinned) {
                pinned.toggle()
            }
            tool("slider.horizontal.3", "Reading settings", settings) {
                settings.toggle()
            }.popover(isPresented: $settings, arrowEdge: .bottom) { preferences }
        }
        .padding(.leading, 18).padding(.trailing, 12).frame(height: 44)
    }

    private func searchBar(_ count: Int) -> some View {
        HStack(spacing: 8) {
            TextField(preferencesStore.mode == .immersion ? "Chinese or pinyin" : "English, Chinese or pinyin", text: $query)
                .textFieldStyle(.roundedBorder).focused($searchFocused).onExitCommand { finishSearch() }
            Text(String(count)).monospacedDigit().foregroundStyle(muted)
            tool("xmark", "Close search") { finishSearch() }
        }
        .padding(.horizontal, 18).padding(.bottom, 5)
    }

    private func finishSearch() {
        query = ""
        searching = false
        cursor.latest()
    }

    private var accessButton: some View {
        Button("Open System Settings") {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    @ViewBuilder private var waiting: some View {
        VStack(spacing: 12) {
            if session.phase == .loading || session.phase == .requesting {
                ProgressView().controlSize(.small)
                Text(session.phase == .loading ? "Preparing captions…" : "Allow system audio access to begin.")
            } else {
                Image(systemName: "waveform").font(.system(size: 31)).foregroundStyle(amber)
                if session.active {
                    Text(session.hasSound ? "Listening for dialogue…" : "Play a video to begin.")
                    Text("Lantern automatically detects English or Korean.")
                        .font(.callout).foregroundStyle(muted)
                } else {
                    Text("Start listening to begin a new session.")
                }
            }
        }
        .font(.system(size: 15)).foregroundStyle(muted)
        .multilineTextAlignment(.center).padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func problem(_ message: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Label(session.needsAccess ? "Allow Mac audio" : "Listening stopped",
                      systemImage: "exclamationmark.circle").font(.headline).foregroundStyle(amber)
                Text(message).font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
                if session.needsAccess { accessButton }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 23)
        }
    }

    private var statusTitle: String {
        if example { return "Auto-detect" }
        if reviewing { return session.stoppedForInactivity ? "Missed check-in" : "Stopped" }
        return session.phase.rawValue
    }

    private var statusDetail: String {
        if example { return "English or Korean" }
        if reviewing { return "Clears on next start" }
        if session.stoppedForInactivity { return "No check-in response" }
        if session.phase == .live && !session.hasSound { return "Waiting for audio" }
        return "Clears on quit or in 24h"
    }

    private var listeningAction: (title: String, help: String) {
        if session.active { return ("Stop", "Stop listening and keep captions for review.") }
        if reviewing { return ("New session", "Clear these captions when the new session starts listening.") }
        return ("Start listening", "Listen to all Mac playback. No microphone or screen images.")
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform").font(.system(size: 17, weight: .medium))
                .foregroundStyle(session.hasSound ? mint : muted)
            VStack(alignment: .leading, spacing: 3) {
                Text(statusTitle)
                    .font(.system(size: 13, weight: .medium)).minimumScaleFactor(0.8)
                Text(statusDetail)
                    .font(.system(size: 11)).foregroundStyle(muted).minimumScaleFactor(0.85)
            }.lineLimit(1)
            Spacer(minLength: 0)
            Button {
                if example { cursor.latest() }
                session.toggle()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: session.active ? "stop.fill" : "play.fill").font(.system(size: 11))
                    Text(listeningAction.title).fixedSize()
                        .font(.system(size: 13, weight: .semibold))
                }
                .padding(.horizontal, 14).frame(height: 35)
                .foregroundStyle(session.active ? .white : Color(white: 0.09))
                .background(session.active ? Color.white.opacity(0.12) : amber,
                            in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(session.phase == .finishing)
            .help(listeningAction.help)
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
            if preferencesStore.mode == .immersion {
                Text("Immersion shows Chinese and pinyin. Reveal English for one caption at a time.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Toggle("Pinyin", isOn: $showPinyin).disabled(!showChinese && !showEnglish)
                Toggle("Chinese characters", isOn: $showChinese).disabled(!showPinyin && !showEnglish)
                Toggle("English", isOn: $showEnglish).disabled(!showChinese && !showPinyin)
            }
            Divider()
            Text("Background opacity").font(.subheadline)
            Slider(value: $opacity, in: 0.4...1).accessibilityLabel("Background opacity")
            Divider()
            Label("Temporary captions", systemImage: "clock").font(.headline)
            if session.migrationFailed {
                Text("Some older transcript files couldn’t be cleared.").font(.caption).foregroundStyle(amber)
            }
            if !session.lines.isEmpty {
                Button("Clear all captions…") { settings = false; confirmClear = true }
            }
            Text("Stop to review. Captions clear when a new session starts, when you quit or after 24 hours, whichever comes first.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Every hour, confirm within 60 seconds to keep listening.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Lantern hears playback from all Mac apps. Audio stays in memory.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 218).padding(18).tint(amber)
    }
}

let lanternBackground = LinearGradient(colors: [Color(red: 0.12, green: 0.16, blue: 0.19),
                                    Color(red: 0.064, green: 0.085, blue: 0.106)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)

@MainActor
func copyCaption(_ line: Caption, mode: ReadingMode, revealed: UUID?) {
    let board = NSPasteboard.general
    board.clearContents()
    board.setString(mode.copyText(line, revealed: revealed), forType: .string)
}

func tool(_ icon: String, _ hint: String, _ active: Bool = false,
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

struct CaptionText: View {
    let caption: Caption
    let scale: Double
    let englishVisible: Bool
    @Binding var revealed: UUID?
    var highlight: CaptionWord? = nil
    @AppStorage(ReadingMode.preference) private var mode = ReadingMode.initial
    @State private var order: String?
    @State private var preferOrder = false

    private func emphasized(_ text: String, _ span: NSRange?) -> Text {
        guard let span, let range = Range(span, in: text) else { return Text(verbatim: text) }
        return Text(verbatim: String(text[..<range.lowerBound]))
            + Text(verbatim: String(text[range])).foregroundColor(mint).underline()
            + Text(verbatim: String(text[range.upperBound...]))
    }

    @AppStorage("hanzi") private var showChinese = true
    @AppStorage("pinyin") private var showPinyin = true

    var body: some View {
        text(scale)
        .task(id: mode == .learning && englishVisible ? caption.id : nil) {
            guard mode == .learning && englishVisible else { return }
            if let words = try? await MandarinDictionary.shared.words(for: caption), !Task.isCancelled {
                order = StudyGloss.wordOrder(words)
            }
        }
    }

    private func text(_ scale: Double) -> some View {
        VStack(alignment: .leading, spacing: 10 * scale) {
            if showPinyin || mode == .immersion {
                emphasized(caption.pinyin, highlight?.pinyinRange).font(.system(size: 25 * scale, weight: .medium, design: .rounded))
                    .foregroundStyle(amber).lineSpacing(3).textSelection(.enabled)
            }
            if showChinese || mode == .immersion {
                emphasized(caption.chinese, highlight?.characterRange).font(.system(size: 29 * scale, weight: .medium))
                    .tracking(1.2).foregroundStyle(.white).lineSpacing(3).textSelection(.enabled)
            }
            if englishVisible {
                Text(caption.english).font(.system(size: 17 * scale))
                    .foregroundStyle(Color(white: 0.79)).lineSpacing(2).textSelection(.enabled)
            }
            if mode == .learning && englishVisible {
                StudyNote(caption: caption, scale: scale, order: order, preferOrder: $preferOrder)
            } else if mode == .immersion {
                Button {
                    revealed = englishVisible ? nil : caption.id
                } label: {
                    Label(englishVisible ? "Hide English" : "Show English", systemImage: englishVisible ? "eye.slash" : "eye")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .foregroundStyle(mint).background(mint.opacity(0.1), in: Capsule())
                }.buttonStyle(.plain)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
