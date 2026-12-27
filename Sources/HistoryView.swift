import SwiftUI

enum HistoryPage: Equatable {
    case sessions
    case current
    case recent(UUID)
}

@MainActor
struct HistoryView: View {
    @ObservedObject var session: Session
    var popOut: ((HistoryPage) -> Void)?
    @Binding var reviewed: Caption?
    @Binding var dictionary: Bool
    let highlight: CaptionWord?
    @State private var page: HistoryPage
    @State private var removal: UUID?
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

    // Only hold a session ID. Both windows read the same live collection, so a
    // deleted or expired transcript immediately disappears in the other window.
    private var recentID: UUID? {
        if case let .recent(id) = page { return id }
        return page == .current ? session.latestID : nil
    }

    private var lines: [HistoryLine] {
        let source: [HistoryLine]
        switch page {
        case .sessions: return []
        case .current: source = session.lines
        case let .recent(id): source = session.recent.first { $0.id == id }?.lines ?? []
        }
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
        .onChange(of: mode) { _, _ in
            revealed = nil
            if mode == .immersion { query = "" }
        }
        .onChange(of: page) { _, _ in revealed = nil }
        .onChange(of: session.recent.map(\.id), initial: true) { _, ids in
            if let removal, !ids.contains(removal) { self.removal = nil }
            if case let .recent(id) = page, !ids.contains(id) { showLibrary() }
        }
        .onChange(of: session.latestID, initial: true) { _, id in
            // Keep the stopped transcript open when the main panel starts listening again.
            if page == .current, let id { page = .recent(id) }
        }
        .onChange(of: !session.active && session.lines.isEmpty, initial: true) { _, endedEmpty in
            if endedEmpty && page == .current { showLibrary() }
        }
        .alert("Delete this session?", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), presenting: removal) { id in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                session.delete(id)
                showLibrary()
            }
        } message: { id in
            if let item = session.recent.first(where: { $0.id == id }) {
                Text("This removes all captions from \(date(item.started)). This can’t be undone.")
            }
        }
    }

    private func showLibrary() {
        reviewed = nil
        revealed = nil
        page = .sessions
        query = ""
        searching = false
    }

    private func date(_ started: Date) -> String {
        started.formatted(date: .abbreviated, time: .standard)
    }

    private func captionCount(_ count: Int) -> String {
        count == 1 ? "1 caption" : "\(count) captions"
    }

    private var retention: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Clears on quit or after 24 hours, whichever comes first.")
                .foregroundStyle(muted)
            if session.migrationFailed {
                Label("Some older files couldn’t be cleared.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(amber)
            }
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 8)
    }

    @ViewBuilder private var popOutButton: some View {
        if let popOut {
            tool("rectangle.on.rectangle", "Open History in a separate window") { popOut(page) }
        }
    }

    private func deleteButton(_ id: UUID) -> some View {
        tool("trash", "Delete session") { removal = id }
    }

    private var library: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Sessions").font(.headline)
                Spacer()
                popOutButton
            }
            .frame(height: 36)
            retention
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    if session.active {
                        Button { page = .current } label: {
                            HStack {
                                Label("This session", systemImage: "waveform").foregroundStyle(mint)
                                Spacer()
                                Text(captionCount(session.lines.count)).foregroundStyle(muted)
                                Image(systemName: "chevron.right")
                            }
                            .frame(height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider()
                    } else if session.recent.isEmpty {
                        Text("No recent sessions").font(.headline).padding(.top, 20)
                        Text("Start listening to see captions here.")
                            .foregroundStyle(muted).multilineTextAlignment(.center).padding(.vertical, 6)
                    }
                    ForEach(session.recent, id: \.id) { item in
                        let id = item.id
                        HStack {
                            Button { page = .recent(id) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "clock").font(.title2).foregroundStyle(amber)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(date(item.started)).font(.system(size: 13, weight: .medium))
                                        Text(captionCount(item.lines.count)).font(.callout).foregroundStyle(muted)
                                    }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help("Read transcript")
                            deleteButton(id)
                        }
                        .padding(.vertical, 10)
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
                    if let recentID { deleteButton(recentID) }
                    popOutButton
                }
                .lineLimit(1).frame(height: 36).padding(.horizontal, 17)
                retention.padding(.horizontal, 19)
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
            .onChange(of: [results.first?.id, results.last?.id], initial: true) { _, _ in
                // Expiry removes captions from the front while live speech appends at the end.
                if let revealed, !results.contains(where: { $0.id == revealed }) { self.revealed = nil }
                if reviewed == nil || !results.contains(where: { $0.id == reviewed?.id }) {
                    reviewed = (page == .current && query.isEmpty ? results.last : results.first)?.caption
                }
            }
            .onChange(of: query) { _, _ in reviewed = results.first?.caption }
        }
    }
}
