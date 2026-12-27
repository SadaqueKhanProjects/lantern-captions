import SwiftUI

private struct SentenceFrames: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// macOS 14's ScrollView has no SwiftUI scroll-phase callback. Listen only to
/// this column's native scroll gestures, never the independently scrolling dictionary.
private struct FeedScrollEvents: NSViewRepresentable {
    var onScroll: () -> Void

    final class Observer: NSView {
        var onScroll: (() -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            guard window != nil, let scroll = enclosingScrollView else { return }
            for event in [NSScrollView.willStartLiveScrollNotification, NSScrollView.didLiveScrollNotification,
                          NSScrollView.didEndLiveScrollNotification] {
                center.addObserver(self, selector: #selector(moved), name: event, object: scroll)
            }
            // A traditional mouse wheel can move the clip without a gesture phase.
            center.addObserver(self, selector: #selector(wheelMoved), name: NSView.boundsDidChangeNotification,
                               object: scroll.contentView)
        }
        @objc private func wheelMoved() {
            if NSApp.currentEvent?.type == .scrollWheel { onScroll?() }
        }
        @objc private func moved() { onScroll?() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Observer { Observer() }
    func updateNSView(_ view: Observer, context: Context) { view.onScroll = onScroll }
}

@MainActor
struct CaptionFeed: View {
    let lines: [HistoryLine]
    let scale: Double
    let highlight: CaptionWord?
    @Binding var cursor: FeedCursor
    @Binding var revealed: UUID?
    let preview: Bool
    var delete: (UUID) -> Void

    @AppStorage(ReadingMode.preference) private var mode = ReadingMode.initial
    @AppStorage("english") private var showEnglish = true
    @State private var frames: [UUID: CGRect] = [:]
    @State private var lastGesture: ContinuousClock.Instant?
    @State private var scrollTask: DispatchWorkItem?
    private var focused: UUID? { cursor.selection ?? lines.last?.id }

    var body: some View {
        GeometryReader { viewport in
            let height = viewport.size.height
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(lines) { line in
                            sentence(line)
                                .background {
                                    GeometryReader { row in
                                        Color.clear.preference(key: SentenceFrames.self,
                                            value: [line.id: row.frame(in: .named("captions"))])
                                    }
                                }
                                .id(line.id)
                        }
                    }
                    .background {
                        FeedScrollEvents {
                            scrollTask?.cancel()
                            lastGesture = .now
                            focusVisible(frames, height: height)
                        }
                    }
                }
                .coordinateSpace(name: "captions")
                .onPreferenceChange(SentenceFrames.self) { next in
                    frames = next
                    if let lastGesture, lastGesture.duration(to: .now) < .milliseconds(180) {
                        focusVisible(next, height: height)
                    } else if cursor.following, let id = lines.last?.id, let end = next[id] {
                        // Keep the pinyin in view if a sentence is taller than the window.
                        // Word-order explanations can change a row's height after arrival.
                        if end.height > height + 1 ? abs(end.minY) > 1 : end.maxY > height + 1 {
                            align(reader, height: height)
                        }
                    }
                }
                .onChange(of: lines.last?.id, initial: true) { _, _ in
                    if cursor.following { align(reader, height: height) }
                }
                .onChange(of: cursor.jump) { _, _ in
                    lastGesture = nil
                    align(reader, height: height)
                }
                .onChange(of: viewport.size) { _, _ in align(reader, height: height) }
                .onDisappear { scrollTask?.cancel() }
            }
        }
    }

    private func focusVisible(_ positions: [UUID: CGRect], height: CGFloat) {
        var next = cursor
        next.scroll(frames: positions, height: height, first: lines.first?.id, last: lines.last?.id)
        if next.selection != cursor.selection { cursor = next }
    }

    private func align(_ reader: ScrollViewProxy, height: CGFloat) {
        scrollTask?.cancel()
        guard let id = focused else { return }
        let following = cursor.following
        let work = DispatchWorkItem {
            scrollTask = nil
            let tall = (frames[id]?.height ?? 0) > height + 1
            reader.scrollTo(id, anchor: tall ? .top : (following ? .bottom : .center))
        }
        scrollTask = work
        DispatchQueue.main.async(execute: work)
    }

    private func sentence(_ line: HistoryLine) -> some View {
        let active = focused == line.id
        let english = mode.englishVisible(enabled: showEnglish, caption: line.id, revealed: revealed)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Button {
                    select(line.id)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: active ? "book.fill" : "book")
                        if preview {
                            Text("Example")
                        } else {
                            Text(line.timestamp, format: .dateTime.hour().minute().second())
                                .monospacedDigit()
                        }
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(active ? mint : muted)
                }
                .buttonStyle(.plain)
                .help("Study this sentence")
                .accessibilityLabel("Study " + line.caption.chinese)
                .accessibilityAddTraits(active ? .isSelected : [])
                if english && line.caption.sourceLanguage == "ko" {
                    Text("From Korean")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(muted)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(muted.opacity(0.10), in: Capsule())
                        .help("The English line is translated from Korean audio.")
                }
                Spacer()
                if active && cursor.following {
                    Text("Latest").font(.system(size: 11, weight: .medium)).foregroundStyle(muted)
                        .accessibilityHidden(true)
                }
            }
            CaptionText(caption: line.caption, scale: scale, englishVisible: english, revealed: $revealed,
                        highlight: active ? highlight : nil)
        }
        .padding(.horizontal, 13).padding(.vertical, 12)
        .background(active ? mint.opacity(0.065) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .overlay(alignment: .leading) {
            if active {
                Capsule().fill(mint).frame(width: 3).padding(.vertical, 13)
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { select(line.id) })
        .contextMenu {
            Button("Copy caption") { copyCaption(line.caption, mode: mode, revealed: revealed) }
            if !preview {
                Button("Remove caption", role: .destructive) { delete(line.id) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 3)
    }

    private func select(_ id: UUID) {
        lastGesture = nil
        scrollTask?.cancel()
        cursor.study(id)
    }
}
