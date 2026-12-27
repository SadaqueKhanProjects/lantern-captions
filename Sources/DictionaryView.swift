import SwiftUI

let dictionaryWidth: CGFloat = 230

/// Keep the reading position and word selection independent in each window.
struct DictionaryLayout<Content: View>: View {
    let caption: Caption?
    @Binding var visible: Bool
    let history: Bool
    @ViewBuilder var content: (CaptionWord?) -> Content
    @State private var selection: CaptionWord?
    @State private var selectionID: UUID?

    var body: some View {
        HStack(spacing: 0) {
            if visible {
                DictionaryView(caption: caption, visible: $visible, selected: $selection, history: history)
                    .id(caption?.id)
                    .frame(width: dictionaryWidth)
                    .background(Color.black.opacity(0.18))
                    .overlay(alignment: .trailing) { Divider() }
            }
            content(visible && selectionID == caption?.id ? selection : nil)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: caption?.id, initial: true) { _, id in
            selection = nil
            selectionID = id
        }
        .onChange(of: visible) { _, _ in selection = nil }
    }
}

private struct DictionaryView: View {
    let caption: Caption?
    @Binding var visible: Bool
    @Binding var selected: CaptionWord?
    let history: Bool
    @State private var words: [CaptionWord]?
    @State private var hovered: Int?
    @State private var failed = false
    @AppStorage("size") private var size = 1.0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "book").foregroundStyle(mint)
                Text("Dictionary").font(.system(size: 14, weight: .semibold))
                if let count = words?.count, count > 0 {
                    Text("\(count)").font(.caption.monospacedDigit()).foregroundStyle(muted)
                }
                Spacer()
                tool("sidebar.left", "Hide dictionary") { visible = false }
            }
            .frame(height: 48).padding(.leading, 16).padding(.trailing, 10)
            Divider()
            if caption == nil {
                hint(history ? "Choose a session, then click the book beside a caption." : "Word meanings will appear here with the caption.")
            } else if failed {
                hint("Dictionary unavailable. Reinstall Lantern to restore it.")
            } else if let words {
                if words.isEmpty {
                    hint("No words in this caption.")
                } else {
                    ScrollViewReader { reader in
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(words) { word in
                                    row(word)
                                        .overlay(alignment: .bottom) { Divider().padding(.horizontal, 10) }
                                }
                            }.padding(.horizontal, 6).padding(.vertical, 4)
                        }
                        .onChange(of: selected?.id) { _, id in
                            if let id { reader.scrollTo(id) }
                        }
                    }
                }
            } else {
                Spacer()
                ProgressView().controlSize(.small)
                Spacer()
            }
            if let words, !words.isEmpty {
                Divider()
                Text(selected == nil ? "Select a word to highlight it" : "Select again to clear")
                    .font(.system(size: 11)).foregroundStyle(muted).frame(height: 30)
            }
        }
        .task {
            guard let caption else { return }
            do {
                let items = try await MandarinDictionary.shared.words(for: caption)
                if !Task.isCancelled { words = items }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).foregroundStyle(muted).multilineTextAlignment(.center)
            .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ word: CaptionWord) -> some View {
        let active = selected?.id == word.id
        let scale = min(1.28, max(0.9, size))
        return Button {
            selected = active ? nil : word
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    if !word.pinyin.isEmpty {
                        Text(word.pinyin).font(.system(size: 16 * scale, weight: .semibold, design: .rounded))
                            .foregroundStyle(amber)
                    }
                    Text(word.characters).font(.system(size: 17 * scale, weight: .medium))
                        .foregroundStyle(active ? mint : .white)
                    Spacer(minLength: 0)
                    if word.meanings.count > 1 {
                        Image(systemName: active ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .medium)).foregroundStyle(muted)
                    }
                }
                if word.meanings.first != word.characters {
                    Text(word.meanings.first ?? "No dictionary entry")
                        .foregroundStyle(Color(white: 0.87)).lineLimit(active ? nil : 2)
                        .font(.system(size: 13.5 * scale))
                }
                if active, word.meanings.count > 1 {
                    Text(word.meanings.dropFirst().prefix(4).joined(separator: "  ·  "))
                        .font(.system(size: 12.5 * scale)).foregroundStyle(muted).lineSpacing(2)
                        .padding(.top, 2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 8).padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(active ? mint.opacity(0.13) : hovered == word.id ? Color.white.opacity(0.06) : .clear,
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([word.characters, word.pinyin, word.meanings.first ?? ""].joined(separator: ", "))
        .accessibilityAddTraits(active ? .isSelected : [])
        .onHover { over in
            if over { hovered = word.id } else if hovered == word.id { hovered = nil }
        }
    }
}

/// A detached review starts compact. Its book buttons can open a separate dictionary
/// without hiding the live dictionary in the main window.
struct HistoryPanel: View {
    @ObservedObject var session: Session
    let initial: HistoryPage
    var resize: (Bool) -> Void
    var preferences = ReadingPreferences()
    @State private var reviewed: Caption?

    var body: some View {
        let sidebar = preferences.sidebar(detached: true)
        DictionaryLayout(caption: reviewed, visible: sidebar, history: true) { word in
            VStack(spacing: 0) {
                ModeBar().padding(.top, 10)
                HistoryView(session: session, initial: initial, reviewed: $reviewed, dictionary: sidebar, highlight: word)
            }
        }
        .background(lanternBackground).preferredColorScheme(.dark)
        .onChange(of: sidebar.wrappedValue) { _, value in resize(value) }
    }
}
