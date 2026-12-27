import SwiftUI

enum HistoryPage: Equatable {
    case sessions
    case current
    case saved(SavedSession)
}

@MainActor
struct HistoryView: View {
    @ObservedObject var session: Session
    var popOut: ((HistoryPage) -> Void)?
    @Binding var reviewed: Caption?
    @Binding var dictionary: Bool
    let highlight: CaptionWord?
    @State private var page: HistoryPage
    @State private var loaded: [HistoryLine] = []
    @State private var removal: SavedSession?
    @State private var error: String?
    @State private var searching = false
    @State private var query = ""
    @FocusState private var focused: Bool
    @AppStorage("size") private var size = 1.0
    @AppStorage(ReadingMode.preference) private var mode = ReadingMode.initial
    @State private var revealed: UUID?

    init(session: Session, initial: HistoryPage? = nil, reviewed: Binding<Caption?>,
         dictionary: Binding<Bool>, highlight: CaptionWord?, popOut: ((HistoryPage) -> Void)? = nil) {
        self.session = session
        _reviewed = reviewed
        _dictionary = dictionary
        self.highlight = highlight
        self.popOut = popOut
        let hasSession = session.active || !session.lines.isEmpty
        _page = State(initialValue: initial ?? (hasSession ? .current : .sessions))
    }

    private var file: SavedSession? {
        if case let .saved(item) = page { return item }
        return page == .current ? session.lastSaved : nil
    }

    private var lines: [HistoryLine] {
        let source = page == .current ? session.lines : loaded
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return source }
        return source.filter { line in
            if mode == .immersion {
                return [line.caption.chinese, line.caption.pinyin].contains {
                    $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                }
            }
            return line.matches(term)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if page == .sessions { library } else { transcript }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            session.refresh()
            if case let .saved(item) = page { show(item) }
        }
        .onChange(of: mode) { _, _ in
            revealed = nil
            if mode == .immersion { query = "" }
        }
        .onChange(of: page) { _, _ in revealed = nil }
        .onChange(of: session.saved) { _, files in
            if case let .saved(item) = page, !files.contains(item) { showLibrary() }
        }
        .onChange(of: session.lastSaved, initial: true) { _, saved in
            // Keep reviewing this transcript if another session starts in the main panel.
            if page == .current, let saved {
                loaded = session.lines
                page = .saved(saved)
            }
        }
        .onChange(of: !session.active && session.lines.isEmpty) { _, endedEmpty in
            if endedEmpty && page == .current { showLibrary() }
        }
        .alert("Delete this session?", isPresented: presented($removal), presenting: removal) { item in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                do {
                    try session.delete(item)
                    showLibrary()
                } catch {
                    self.error = "The file may have changed or moved. Check it in Finder and try again."
                    session.refresh()
                }
            }
        } message: { item in
            Text("The text file from \(date(item)) will be permanently deleted. This can’t be undone.")
        }
        .alert("History unavailable", isPresented: presented($error), presenting: error) { _ in
            Button("OK") {}
        } message: { message in Text(message) }
    }

    private func presented<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    private func showLibrary() {
        reviewed = nil
        page = .sessions
        query = ""
        searching = false
        loaded = []
        session.refresh()
    }

    private func show(_ item: SavedSession) {
        do {
            loaded = try session.read(item)
            page = .saved(item)
        } catch {
            showLibrary()
            self.error = "Couldn’t read this transcript. Use Show in Finder to check the text file."
        }
    }

    private func date(_ item: SavedSession) -> String {
        item.started.formatted(date: .abbreviated, time: .standard)
    }

    private func storage(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    @ViewBuilder private var popOutButton: some View {
        if let popOut {
            tool("rectangle.on.rectangle", "Open History in a separate window") { popOut(page) }
        }
    }

    private func fileActions(_ item: SavedSession) -> some View {
        HStack(spacing: 4) {
            tool("folder", "Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
            tool("trash", "Delete session") { removal = item }
        }
    }

    private var library: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Sessions").font(.headline)
                Spacer()
                if !session.saved.isEmpty {
                    Text(storage(session.saved.reduce(0) { $0 + $1.bytes }) + " total")
                        .font(.callout).foregroundStyle(muted)
                }
                popOutButton
            }
            .frame(height: 36)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    if session.active || (!session.lines.isEmpty && session.lastSaved == nil) {
                        Button { page = .current } label: {
                            HStack {
                                Label(session.active ? "This session" : "Unsaved session", systemImage: "waveform")
                                    .foregroundStyle(mint)
                                Spacer()
                                Text("\(session.lines.count) captions").foregroundStyle(muted)
                                Image(systemName: "chevron.right")
                            }
                            .frame(height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                    if session.listFailed {
                        Text("Couldn’t load saved sessions.").padding(.top, 12)
                        Button("Try again") { session.refresh() }.padding(.top, 6)
                    } else if session.saved.isEmpty {
                        Text("No saved sessions yet").font(.headline).padding(.top, 20)
                        Text(session.autosave ? "Stop listening to save the captions here." :
                            "Turn on saving in Reading settings to keep future sessions.")
                            .foregroundStyle(muted).multilineTextAlignment(.center).padding(.vertical, 6)
                    }
                    ForEach(session.saved) { item in
                        HStack {
                            Button { show(item) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "doc.text").font(.title2).foregroundStyle(amber)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(date(item)).font(.system(size: 13, weight: .medium))
                                        Text("Text file · \(storage(item.bytes))").font(.callout).foregroundStyle(muted)
                                    }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help("Read transcript")
                            fileActions(item)
                        }
                        .padding(.vertical, 12)
                        Divider()
                    }
                }
            }
        }
        .padding(.horizontal, 19)
    }

    private var transcript: some View {
        let results = lines
        return ScrollViewReader { reader in
            VStack(spacing: 0) {
                HStack(spacing: 5) {
                    Button { showLibrary() } label: {
                        Label("Sessions", systemImage: "chevron.left").foregroundStyle(amber)
                    }.buttonStyle(.plain)
                    Spacer(minLength: 0)
                    Button {
                        reviewed = results.last?.caption
                        reader.scrollTo("end", anchor: .bottom)
                    } label: {
                        Label("Latest", systemImage: "arrow.down").foregroundStyle(muted)
                    }.buttonStyle(.plain).disabled(results.isEmpty)
                    tool("magnifyingglass", "Search captions", searching) {
                        searching.toggle()
                        if searching { focused = true } else { query = "" }
                    }
                    if let file { fileActions(file) }
                    popOutButton
                }
                .lineLimit(1).frame(height: 36).padding(.horizontal, 17)
                if searching {
                    HStack {
                        TextField(mode == .immersion ? "Chinese or pinyin" : "English, Chinese or pinyin", text: $query)
                            .textFieldStyle(.roundedBorder).focused($focused)
                            .onExitCommand { searching = false; query = "" }
                        Text("\(results.count)").monospacedDigit().foregroundStyle(muted)
                    }.padding(.horizontal, 18).padding(.bottom, 8)
                }
                Divider()
                if results.isEmpty {
                    Text(query.isEmpty ? "Captions will appear here." : "No matches in this session.")
                        .foregroundStyle(muted).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(results) { line in
                                let reading = dictionary && reviewed?.id == line.id
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(line.timecode).font(.system(size: 12, design: .monospaced))
                                            .foregroundStyle(mint)
                                        Spacer()
                                        if mode != .immersion {
                                            tool(reading ? "book.fill" : "book", "Look up this caption", reading) {
                                                reviewed = line.caption
                                                dictionary = true
                                            }
                                        }
                                        tool("doc.on.doc", "Copy caption") {
                                            copyCaption(line.caption, mode: mode, revealed: revealed)
                                        }
                                    }
                                    CaptionText(caption: line.caption, scale: size * 0.76, revealed: $revealed,
                                                highlight: reading ? highlight : nil)
                                        .padding(.bottom, 14)
                                    Divider()
                                }
                                .padding(.top, 6)
                            }
                            Color.clear.frame(height: 1).id("end")
                        }.padding(.horizontal, 21)
                    }
                    .onAppear {
                        // Only jump on entry. New speech must not displace a reader scrolling back.
                        if page == .current {
                            DispatchQueue.main.async { reader.scrollTo("end", anchor: .bottom) }
                        }
                    }
                    .onChange(of: query) { _, _ in
                        if let first = results.first { reader.scrollTo(first.id, anchor: .top) }
                    }
                }
            }
            .onChange(of: results.last?.id, initial: true) { _, _ in
                // Retain the phrase being studied while incoming speech extends the transcript.
                if reviewed == nil || !results.contains(where: { $0.id == reviewed?.id }) {
                    reviewed = (page == .current && query.isEmpty ? results.last : results.first)?.caption
                }
            }
            .onChange(of: query) { _, _ in reviewed = results.first?.caption }
        }
    }
}
