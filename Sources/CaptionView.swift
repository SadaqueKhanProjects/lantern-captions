import SwiftUI

let amber = Color(red: 1, green: 0.76, blue: 0.47)
let muted = Color(red: 0.67, green: 0.72, blue: 0.75)
let mint = Color(red: 0.43, green: 0.88, blue: 0.74)
private let previewLine = HistoryLine(caption: Caption(
    english: "I'm running late.", chinese: "我快迟到了。",
    pinyin: "Wǒ kuài chí dào le.", lagMs: 0, literal: "I'm about to be late."
))

@MainActor
struct CaptionView: View {
    @ObservedObject var session: Session
    var pinWindow: (Bool) -> Void
    var resizeDictionary: (Bool) -> Void = { _ in }
    @ObservedObject var dock: SubtitleDock
    var preferencesStore = ReadingPreferences()
    @State private var showPlacement = false
    @State private var more = false
    @State private var dictionaryPopup = false
    private var fitted: Bool { dock.active }
    @State private var revealed: UUID?
    @AppStorage("pin") private var pinned = true
    @AppStorage(CaptionZoom.key) private var size = 1.0
    @GestureState private var magnification = 1.0
    private var zoom: Double { CaptionZoom.bounded(size * magnification) }
    @AppStorage("english") private var showEnglish = true
    @AppStorage("hanzi") private var showChinese = true
    @AppStorage("pinyin") private var showPinyin = true
    @AppStorage("followWords") private var followWords = true
    @AppStorage("opacity") private var opacity = 0.97
    @State private var settings = false
    @State private var showGuide = false
    @State private var guideTopic = MandarinGuide.Topic.tones
    @State private var showProblem = false
    @State private var copied = false
    @State private var copyTask: Task<Void, Never>?

    private var example: Bool { session.phase == .idle && session.line == nil }
    private var exportable: Bool { !session.active && !session.review.entries.isEmpty }
    private var reviewing: Bool { exportable || (!session.active && session.line != nil) }
    private var standby: Bool { session.phase == .live && session.inactivity == .standby }
    private var showsTranscriptControls: Bool {
        !session.active || (session.review.wholeSession && session.phase == .live)
    }

    var body: some View {
        let line = example ? previewLine : session.line
        let sidebar = preferencesStore.sidebar()
        GeometryReader { window in
            // A temporary dictionary keeps narrow players readable without
            // overwriting the user's normal sidebar preference.
            let floating = fitted && PanelLayout.compactStrip(width: window.size.width)
            let dictionary = floating ? $dictionaryPopup : sidebar
            let mode = preferencesStore.mode
            VStack(spacing: 0) {
                DictionaryLayout(caption: mode == .immersion ? nil : line?.caption,
                                 lookup: mode.needsDictionary(sidebar: dictionary.wrappedValue, english: showEnglish),
                                 visible: floating ? .constant(false) : sidebar,
                                 popup: $dictionaryPopup, fitted: fitted, zoom: zoom,
                                 followingLive: session.followingLive, hold: session.holdCaption) { study, selection in
                    GeometryReader { bounds in
                        panel(line, study: study, selection: selection, bounds: bounds.size)
                    }
                }
                if fitted {
                    SubtitleControls(session: session, mode: preferencesStore.$mode, size: $size,
                                     dictionary: dictionary, more: $more,
                                     width: window.size.width, title: headerTitle(strip: true),
                                     warning: dock.waiting, restore: toggleFit) {
                        stripTools
                    } action: {
                        listenButton(small: true)
                    }
                }
            }
            .onChange(of: floating) { _, _ in dictionaryPopup = false }
        }
        .popover(isPresented: $showPlacement) {
            VideoWindowPicker(dock: dock)
        }
        .onChange(of: fitted) { _, _ in showPlacement = false }
        .simultaneousGesture(
            MagnifyGesture()
                .updating($magnification) { value, scale, _ in scale = value.magnification }
                .onEnded { value in size = CaptionZoom.snapped(size * value.magnification) }
        )
        .background(lanternBackground.opacity(opacity))
        .preferredColorScheme(.dark)
        // Anchor to the entire panel so the guide opens beside the dictionary and captions.
        .popover(isPresented: $showGuide, arrowEdge: .trailing) {
            MandarinGuide(topic: $guideTopic) { showGuide = false }
        }
        .onAppear { pinWindow(pinned) }
        .onChange(of: preferencesStore.sidebar().wrappedValue) { _, value in resizeDictionary(value) }
        .onChange(of: preferencesStore.mode) { _, _ in
            dictionaryPopup = false
            revealed = nil
        }
        .onChange(of: pinned) { _, value in pinWindow(value) }
        .onChange(of: line?.id) { _, _ in
            copyTask?.cancel()
            copied = false
            revealed = nil
        }
    }

    private func panel(_ line: HistoryLine?, study: CaptionStudy?, selection: Binding<CaptionWord?>,
                       bounds: CGSize) -> some View {
        let compact = bounds.height < 355
        let strip = fitted || PanelLayout.inlineControls(bounds)
        let controls = strip ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        return VStack(spacing: 0) {
            if !fitted {
                header(showZoom: bounds.width >= 550, strip: strip).frame(height: strip ? 40 : compact ? 34 : 44)
                if !strip { ModeBar() }
            }
            if let line {
                CurrentCaption(line: line, scale: zoom * 0.88, study: study, selected: selection, strip: strip,
                               revealed: $revealed, preview: example,
                               tracking: followWords && session.followingLive && session.phase == .live,
                               delete: session.delete)
                    .id(line.id)
                if !fitted, let issue = session.issue {
                    HStack {
                        Text(issue).font(.callout).foregroundStyle(amber).lineLimit(2)
                        Button("Details") { showProblem = true }
                            .popover(isPresented: $showProblem) {
                                problem(issue).frame(width: 345, height: 260).padding(.vertical, 16)
                            }
                    }
                    .padding(.horizontal, 18)
                    .onDisappear { showProblem = false }
                }
            } else if let issue = session.issue {
                problem(issue)
            } else {
                waiting
            }
            if !fitted {
                if let warning = session.warning {
                    Text(warning).font(.callout).foregroundStyle(amber).padding(.bottom, 8)
                }
                controls {
                    if session.showsCaptionNavigation {
                        CaptionNavigationBar(session: session)
                            .frame(width: strip ? 280 : nil)
                    }
                    if showsTranscriptControls {
                        TranscriptControls(session: session, inline: strip)
                            .frame(width: strip ? 216 : nil)
                    }
                    footer(compact: compact, strip: strip)
                }
                .background(strip ? Color.black.opacity(0.10) : .clear)
                .overlay(alignment: .top) {
                    if strip { Rectangle().fill(.white.opacity(0.10)).frame(height: 0.5) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .disabled(session.exporting)
    }

    private func headerTitle(strip: Bool) -> String {
        if example { return "Preview" }
        if (strip || preferencesStore.mode == .natural), preferencesStore.mode != .immersion, showEnglish,
           let source = session.line?.caption.englishTranslationSource {
            return "From \(source)"
        }
        if exportable { return statusTitle }
        if session.phase == .live && !session.followingLive { return "Reviewing" }
        return "Current caption"
    }

    private func header(showZoom: Bool, strip: Bool) -> some View {
        let title = headerTitle(strip: strip)
        return HStack(spacing: 3) {
            if strip { ModeBar(inline: true).frame(width: 284).padding(.trailing, 10) }
            Group {
                if exportable && session.stoppedForInactivity {
                    Text(statusTitle).foregroundStyle(amber)
                } else {
                    ViewThatFits(in: .horizontal) {
                        Label(title, systemImage: "captions.bubble").fixedSize()
                        Text(title)
                    }
                }
            }
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(muted)
            .lineLimit(1).minimumScaleFactor(0.8)
            if strip || preferencesStore.mode == .natural, let line = session.line {
                ViewThatFits(in: .horizontal) {
                    Text(line.timestamp, format: .dateTime.hour().minute().second())
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(muted)
                        .padding(.leading, 4)
                    Color.clear.frame(width: 0, height: 0)
                }
                .layoutPriority(-1)
            }
            Spacer(minLength: 0)
            if showZoom {
                ZoomControls(size: $size).padding(.trailing, 5)
                tool(fitIcon, fitTitle, fitted, action: toggleFit)
            }
            if !fitted && preferencesStore.mode != .immersion && !preferencesStore.sidebar().wrappedValue {
                tool("sidebar.left", "Show dictionary") { preferencesStore.sidebar().wrappedValue = true }
            }
            if let id = session.line?.id {
                if exportable {
                    let flagged = session.currentFlagged
                    tool(flagged ? "flag.fill" : "flag", flagged ? "Remove flag" : "Flag displayed line for review", flagged) {
                        session.toggleFlag(id)
                    }
                }
                tool(copied ? "checkmark" : "doc.on.doc", "Copy current caption") {
                    guard let caption = session.current, caption.id == id else { return }
                    copyCaption(caption, mode: preferencesStore.mode, revealed: revealed)
                    copied = true
                    copyTask?.cancel()
                    copyTask = Task {
                        try? await Task.sleep(for: .seconds(1.3))
                        if !Task.isCancelled { copied = false }
                    }
                }
                tool("trash", "Remove current caption from Lantern and future exports") { session.delete(id) }
            }
            tool("book.closed", "Mandarin essentials", showGuide) {
                more = false
                showGuide.toggle()
            }
            tool(pinned ? "pin.fill" : "pin", pinned ? "Unpin window" : "Keep above video", pinned) {
                pinned.toggle()
            }
            tool("slider.horizontal.3", "Reading settings", settings) {
                settings.toggle()
            }.popover(isPresented: $settings, arrowEdge: .bottom) { preferences }
        }
        .padding(.leading, 18).padding(.trailing, 12)
    }

    private var accessHelp: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button("Open System Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
            }
            .controlSize(.small)
            Text("Already enabled?").font(.headline)
            Text("Find this copy of Lantern, save any review and quit with ⌘Q. In Settings, remove only Lantern with − and add the same app with +. Turn it on, then reopen Lantern and start listening.")
                .font(.callout).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var waiting: some View {
        VStack(spacing: 12) {
            if session.phase == .loading || session.phase == .requesting {
                ProgressView().controlSize(.small)
                Text(session.phase == .loading ? "Preparing captions…" : "Connecting to Mac audio…")
            } else {
                Image(systemName: standby ? "moon" : "waveform").font(.system(size: 31)).foregroundStyle(amber)
                if session.phase == .finishing {
                    Text("Finishing captions…")
                } else if session.checkIn?.reason == .hourly {
                    Text("Choose Keep listening to continue.")
                } else if standby {
                    Text("Resume your video to continue.")
                } else if session.active {
                    Text(session.hasSound ? "Listening for dialogue…" : "Play a video to begin.")
                    Text("Auto-detects English, Korean and Mandarin.")
                        .font(.callout).foregroundStyle(muted)
                } else if exportable {
                    Text("Your transcript is ready to export.")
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
                Label(session.needsAccess ? "Check Mac audio access" : "Listening stopped",
                      systemImage: "exclamationmark.circle").font(.headline).foregroundStyle(amber)
                Text(message).font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if session.needsAccess { accessHelp }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 23)
        }
    }

    private var statusTitle: String {
        if example { return "Auto-detect" }
        if !session.active && session.stoppedForInactivity { return "Missed check-in" }
        if reviewing { return "Stopped" }
        if session.phase == .live {
            switch session.inactivity {
            case .listening: break
            case .waiting: return "Waiting for audio"
            case .standby: return "Standby"
            }
        }
        return session.phase.rawValue
    }

    private var statusDetail: String {
        if example { return "English, Korean, Mandarin" }
        if reviewing { return "Clears on next start" }
        if session.stoppedForInactivity { return "No check-in response" }
        if session.phase == .live {
            if session.checkIn?.reason == .hourly { return "Confirm to keep listening" }
            if standby { return "Resumes when audio returns" }
            if session.review.wholeSession { return "Keeping transcript" }
            return session.line == nil ? "English, Korean, Mandarin" : "Rewind up to \(Session.rewindLimit) captions"
        }
        return "Clears on quit or in 24h"
    }

    private var listeningAction: (title: String, help: String) {
        if session.active { return ("Stop", "Finish the final caption and enable export.") }
        if reviewing { return ("New session", "Clears the previous session when listening starts. Export first to keep a copy.") }
        return ("Start listening", "Listen to all Mac playback. No microphone or screen images.")
    }

    private func footer(compact: Bool, strip: Bool) -> some View {
        HStack(spacing: 8) {
            if exportable {
                ExportButton(session: session)
            } else {
                Image(systemName: standby ? "moon.fill" : "waveform").font(.system(size: 17, weight: .medium))
                    .foregroundStyle(standby ? amber : session.hasSound ? mint : muted)
                VStack(alignment: .leading, spacing: 3) {
                    Text(statusTitle)
                        .font(.system(size: 13, weight: .medium)).minimumScaleFactor(0.8)
                    Text(statusDetail)
                        .font(.system(size: 11)).foregroundStyle(muted).minimumScaleFactor(0.85)
                        .lineLimit(example ? 2 : 1)
                }.lineLimit(1)
            }
            Spacer(minLength: 0)
            listenButton(small: false)
        }
        .padding(.horizontal, 19).frame(height: compact ? 45 : 65)
        .background(strip ? .clear : Color.black.opacity(0.10))
        .overlay(alignment: .top) { if !strip { Divider() } }
    }

    private var fitTitle: String { fitted ? "Restore window" : "Fit below video" }
    private var fitIcon: String { fitted ? "rectangle.expand.vertical" : "rectangle.bottomthird.inset.filled" }

    private func toggleFit() {
        settings = false
        more = false
        if fitted { dock.restore() }
        else { showPlacement = true }
    }

    private func listenButton(small: Bool) -> some View {
        Button {
            session.toggle()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: session.active ? "stop.fill" : "play.fill").font(.system(size: 11))
                Text(listeningAction.title).fixedSize()
                    .font(.system(size: small ? 12 : 13, weight: .semibold))
            }
            .padding(.horizontal, small ? 10 : 14).frame(height: small ? 28 : 35)
            .foregroundStyle(session.active ? .white : Color(white: 0.09))
            .background(session.active ? Color.white.opacity(0.12) : amber,
                        in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(session.phase == .finishing)
        .help(listeningAction.help)
    }

    private var stripTools: some View {
        VStack(spacing: 6) {
            header(showZoom: false, strip: false).frame(height: 36)
            if dock.waiting {
                Text("Waiting for room below the video. Shorten the window or restore Lantern.")
                    .foregroundStyle(amber).padding(.horizontal)
            }
            if let issue = session.issue { problem(issue).frame(height: 175) }
            if let warning = session.warning { Text(warning).foregroundStyle(amber).padding(.horizontal) }
            if showsTranscriptControls {
                TranscriptControls(session: session)
            }
            footer(compact: true, strip: false)
            if dock.paired {
                HStack {
                    Button("Restore window", action: toggleFit)
                    Spacer()
                    Button("Minimize") { more = false; dock.panel?.miniaturize(nil) }
                    Button("Quit Lantern") { NSApp.terminate(nil) }
                }
                .controlSize(.small).padding(.horizontal, 18).padding(.bottom, 6)
            }
        }
        .padding(.vertical, 5)
        .frame(width: 385)
    }

    private var preferences: some View {
        ScrollView {
            preferenceControls
        }
        .frame(width: 298, height: min(540, (NSScreen.main?.visibleFrame.height ?? 700) - 70))
        .scrollBounceBehavior(.basedOnSize)
    }

    private var preferenceControls: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Reading settings").font(.headline)
            HStack {
                Text("Caption zoom")
                Spacer()
                ZoomControls(size: $size)
            }
            Slider(value: $size, in: CaptionZoom.range, step: 0.1).accessibilityLabel("Caption zoom")
            Button(action: toggleFit) {
                Label(fitTitle, systemImage: fitIcon).frame(maxWidth: .infinity)
            }
            if preferencesStore.mode == .immersion {
                Text("Immersion shows Chinese and pinyin. Reveal English for one caption at a time.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Toggle("Pinyin", isOn: $showPinyin).disabled(!showChinese && !showEnglish)
                Toggle("Chinese characters", isOn: $showChinese).disabled(!showPinyin && !showEnglish)
                Toggle("English", isOn: $showEnglish).disabled(!showChinese && !showPinyin)
                if preferencesStore.mode == .natural {
                    Toggle("Follow words", isOn: $followWords)
                    Text("Highlight Mandarin words at the phrase’s estimated pace. Click a word to hold the sentence.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider()
            Text("Background opacity").font(.subheadline)
            Slider(value: $opacity, in: 0.4...1).accessibilityLabel("Background opacity")
            Divider()
            Label("Transcript privacy", systemImage: "clock").font(.headline)
            if session.migrationFailed {
                Text("Some older transcript files couldn’t be cleared.").font(.caption).foregroundStyle(amber)
            }
            Text("Revisit the last \(Session.rewindLimit) captions while listening. Stop keeps only the latest unless you chose to keep the transcript. Export before restarting or quitting. Captions expire after 24 hours.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Standby starts after 5 quiet minutes. Playback wakes Lantern. After 10 quiet minutes or every hour, unanswered check-ins stop listening in 60 seconds.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Lantern hears all Mac playback. JSON exports include hidden English and alternative readings. Saved files stay until you delete them. Audio is never saved.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 256).padding(18).tint(amber)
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
    let order: String?
    let mandarinColumn: CGFloat?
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
        let hasMandarin = showPinyin || showChinese || mode == .immersion
        let columns = mandarinColumn != nil && hasMandarin && (englishVisible || mode == .immersion)
        let gap = (mandarinColumn == nil ? 10 : 4) * scale
        let layout = columns ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
                             : AnyLayout(VStackLayout(alignment: .leading, spacing: gap))
        return layout {
            if hasMandarin {
                VStack(alignment: mandarinColumn == nil ? .leading : .center, spacing: gap) {
                    if showPinyin || mode == .immersion {
                        emphasized(caption.pinyin, highlight?.pinyinRange).font(.system(size: 25 * scale, weight: .medium, design: .rounded))
                            .foregroundStyle(amber).lineSpacing(3).textSelection(.enabled)
                    }
                    if showChinese || mode == .immersion {
                        emphasized(caption.chinese, highlight?.characterRange).font(.system(size: 29 * scale, weight: .medium))
                            .tracking(1.2).foregroundStyle(.white).lineSpacing(3).textSelection(.enabled)
                    }
                }
                .multilineTextAlignment(mandarinColumn == nil ? .leading : .center)
                .frame(maxWidth: .infinity, alignment: mandarinColumn == nil ? .leading : .center)
                .frame(width: columns ? mandarinColumn : nil)
            }
            if englishVisible || mode == .immersion {
                VStack(alignment: .leading, spacing: gap) {
                    if englishVisible {
                        Text(caption.english).font(.system(size: max(12, 17 * scale)))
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
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
