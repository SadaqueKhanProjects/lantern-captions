import SwiftUI

let amber = Color(red: 1, green: 0.76, blue: 0.47)
let muted = Color(red: 0.67, green: 0.72, blue: 0.75)
let mint = Color(red: 0.43, green: 0.88, blue: 0.74)
private let preview = Caption(english: "I'm running late.", chinese: "我快迟到了。",
                              pinyin: "Wǒ kuài chí dào le.", lagMs: 0, literal: "I'm about to be late.")

struct CaptionView: View {
    @ObservedObject var session: Session
    var pinWindow: (Bool) -> Void
    var openHistory: (HistoryPage) -> Void
    var resizeDictionary: (Bool) -> Void = { _ in }
    var preferencesStore = ReadingPreferences()
    @State private var revealed: UUID?
    @State private var reviewed: Caption?
    @AppStorage("pin") private var pinned = true
    @AppStorage("size") private var size = 1.0
    @AppStorage("english") private var showEnglish = true
    @AppStorage("hanzi") private var showChinese = true
    @AppStorage("pinyin") private var showPinyin = true
    @AppStorage("opacity") private var opacity = 0.97
    @State private var settings = false
    @State var history = false
    @State private var discard = false
    @State private var copied = false
    @State private var copyTask: Task<Void, Never>?

    private var example: Bool { session.phase == .idle }
    private var studyCaption: Caption? {
        if history { return reviewed }
        if session.issue != nil { return nil }
        return example ? preview : session.current
    }

    var body: some View {
        DictionaryLayout(caption: studyCaption, visible: preferencesStore.sidebar(), history: history) { word in
            panel(word)
        }
        .background(lanternBackground.opacity(opacity))
        .preferredColorScheme(.dark)
        .onAppear { pinWindow(pinned) }
        .onChange(of: preferencesStore.sidebar().wrappedValue) { _, value in resizeDictionary(value) }
        .onChange(of: preferencesStore.mode) { _, _ in revealed = nil }
        .onChange(of: pinned) { _, value in pinWindow(value) }
        .onChange(of: history) { _, active in
            revealed = nil
            if !active { reviewed = nil }
        }
        .onChange(of: session.issue) { _, problem in if problem != nil { history = false } }
        .onChange(of: session.current?.id) { _, _ in copied = false; revealed = nil }
    }

    private func panel(_ word: CaptionWord?) -> some View {
        VStack(spacing: 0) {
            header
            ModeBar()
            if history {
                HistoryView(session: session, reviewed: $reviewed, dictionary: preferencesStore.sidebar(), highlight: word) { page in
                    openHistory(page)
                    history = false
                }
            } else if let issue = session.issue {
                problem(issue)
            } else if let current = session.current {
                reading(current, word)
            } else if example {
                reading(preview, word)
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
                    Button("Discard…") { discard = true }
                }
                .padding(.bottom, 8)
                .alert("Discard unsaved captions?", isPresented: $discard) {
                    Button("Cancel", role: .cancel) {}
                    Button("Discard", role: .destructive) { session.clear() }
                } message: {
                    Text("All captions from this session will be lost.")
                }
            }
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 5) {
            Picker("View", selection: $history) {
                Text("Current").tag(false)
                Text("History").tag(true)
            }
            .labelsHidden().pickerStyle(.segmented).frame(width: 164)
            Spacer(minLength: 0)
            if preferencesStore.mode != .immersion && !preferencesStore.sidebar().wrappedValue {
                tool("sidebar.left", "Show dictionary") { preferencesStore.sidebar().wrappedValue = true }
            }
            if !history {
                if let line = session.current {
                    tool(copied ? "checkmark" : "doc.on.doc", "Copy current caption") {
                        copyCaption(line, mode: preferencesStore.mode, revealed: revealed)
                        copied = true
                        copyTask?.cancel()
                        copyTask = Task {
                            try? await Task.sleep(for: .seconds(1.3))
                            if !Task.isCancelled { copied = false }
                        }
                    }
                } else if example {
                    ViewThatFits(in: .horizontal) {
                        Text("Preview").fixedSize()
                        Image(systemName: "eye").help("Preview")
                    }.font(.callout).foregroundStyle(muted)
                }
            }
            tool(pinned ? "pin.fill" : "pin", pinned ? "Unpin window" : "Keep above video", pinned) {
                pinned.toggle()
            }
            tool("slider.horizontal.3", "Reading settings", settings) {
                settings.toggle()
            }.popover(isPresented: $settings, arrowEdge: .bottom) { preferences }
        }
        .padding(.leading, 23).padding(.trailing, 15).frame(height: 48)
    }

    private func reading(_ caption: Caption, _ word: CaptionWord?) -> some View {
        CaptionText(caption: caption, scale: size, revealed: $revealed, highlight: word, fit: true)
            .id(caption.id)
            .padding(.horizontal, 23).padding(.vertical, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    private var statusDetail: String {
        if session.stoppedForInactivity { return "No check-in response" }
        if let saved = session.lastSaved {
            return ByteCountFormatter.string(fromByteCount: Int64(saved.bytes), countStyle: .file) + " · Text file"
        }
        if session.phase == .live && !session.hasSound { return "Waiting for audio" }
        return session.autosave ? "Auto-save on" : "Auto-save off"
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform").font(.system(size: 17, weight: .medium))
                .foregroundStyle(session.hasSound ? mint : muted)
            VStack(alignment: .leading, spacing: 3) {
                Text(session.lastSaved == nil ? (example ? "English → Mandarin" : session.phase.rawValue) : "Session saved")
                    .font(.system(size: 13, weight: .medium)).minimumScaleFactor(0.8)
                Text(statusDetail)
                    .font(.system(size: 11)).foregroundStyle(muted)
            }.lineLimit(1)
            Spacer(minLength: 0)
            Button {
                if !session.active { history = false }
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
            Toggle("Save sessions on this Mac", isOn: $session.autosave)
            Text("Every hour, confirm within 60 seconds to keep listening.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Stop or quit to save a text file. Lantern hears all Mac playback, including other apps.")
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
    @Binding var revealed: UUID?
    var highlight: CaptionWord? = nil
    var fit = false
    @AppStorage(ReadingMode.preference) private var mode = ReadingMode.initial
    @State private var order: String?
    @State private var preferOrder = false

    private func emphasized(_ text: String, _ span: NSRange?) -> Text {
        guard let span, let range = Range(span, in: text) else { return Text(verbatim: text) }
        return Text(verbatim: String(text[..<range.lowerBound]))
            + Text(verbatim: String(text[range])).foregroundColor(mint).underline()
            + Text(verbatim: String(text[range.upperBound...]))
    }

    @AppStorage("english") private var showEnglish = true
    @AppStorage("hanzi") private var showChinese = true
    @AppStorage("pinyin") private var showPinyin = true

    var body: some View {
        Group {
            if fit {
                ViewThatFits(in: .vertical) {
                    text(scale)
                    text(scale * 0.88)
                    text(max(0.70, scale * 0.76))
                    ScrollView { text(max(0.70, scale * 0.76)) }
                }
            } else {
                text(scale)
            }
        }
        .task(id: mode == .learning && showEnglish ? caption.id : nil) {
            guard mode == .learning && showEnglish else { return }
            if let words = try? await MandarinDictionary.shared.words(for: caption), !Task.isCancelled {
                order = StudyGloss.wordOrder(words)
            }
        }
    }

    private func text(_ scale: Double) -> some View {
        let english = mode.englishVisible(enabled: showEnglish, caption: caption.id, revealed: revealed)
        return VStack(alignment: .leading, spacing: 10 * scale) {
            if showPinyin || mode == .immersion {
                emphasized(caption.pinyin, highlight?.pinyinRange).font(.system(size: 25 * scale, weight: .medium, design: .rounded))
                    .foregroundStyle(amber).lineSpacing(3).textSelection(.enabled)
            }
            if showChinese || mode == .immersion {
                emphasized(caption.chinese, highlight?.characterRange).font(.system(size: 29 * scale, weight: .medium))
                    .tracking(1.2).foregroundStyle(.white).lineSpacing(3).textSelection(.enabled)
            }
            if english {
                Text(caption.english).font(.system(size: 17 * scale))
                    .foregroundStyle(Color(white: 0.79)).lineSpacing(2).textSelection(.enabled)
            }
            if mode == .learning && english {
                StudyNote(caption: caption, scale: scale, order: order, preferOrder: $preferOrder)
            } else if mode == .immersion {
                Button {
                    revealed = english ? nil : caption.id
                } label: {
                    Label(english ? "Hide English" : "Show English", systemImage: english ? "eye.slash" : "eye")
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
