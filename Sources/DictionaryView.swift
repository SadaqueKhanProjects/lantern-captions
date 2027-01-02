import SwiftUI

/// A single lookup serves both the word buttons and the sidebar. The binding
/// belongs to one caption ID, including when two consecutive lines sound alike.
struct DictionaryLayout<Content: View>: View {
    let caption: Caption?
    let lookup: Bool
    @Binding var visible: Bool
    @Binding var popup: Bool
    let fitted: Bool
    let zoom: Double
    let followingLive: Bool
    var hold: (UUID) -> Void
    @ViewBuilder var content: (CaptionStudy?, Binding<CaptionWord?>) -> Content
    @State private var study: CaptionStudy?
    @State private var selection: (id: UUID, word: CaptionWord)?

    private var selected: Binding<CaptionWord?> {
        let id = caption?.id
        return Binding {
            selection?.id == id ? selection?.word : nil
        } set: { word in
            guard let id, let word else { selection = nil; return }
            selection = (id, word)
            hold(id)
        }
    }

    var body: some View {
        // Closing the popup can stop a lookup without clearing the held word.
        let lookupID = lookup ? caption?.id : nil
        let current = study?.matching(lookupID)
        HStack(spacing: 0) {
            if visible {
                GeometryReader { bounds in
                    DictionaryView(hasCaption: caption != nil, study: current,
                                   visible: $visible, selected: selected, zoom: zoom,
                                   compact: bounds.size.height < PanelLayout.regularHeight, header: !fitted)
                }
                .id(caption?.id)
                .frame(width: PanelLayout.dictionaryWidth)
                .background(Color.black.opacity(0.18))
                .overlay(alignment: .trailing) { Divider() }
            }
            content(current, selected)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .popover(isPresented: $popup) {
            DictionaryView(hasCaption: caption != nil, study: current, visible: $popup,
                           selected: selected, zoom: zoom, compact: false)
                .frame(width: 280, height: 300)
        }
        .task(id: lookupID) {
            study = nil
            guard lookup, let caption else { return }
            let result = await CaptionStudy(caption: caption)
            if !Task.isCancelled { study = result }
        }
        .onChange(of: caption?.id) { _, _ in selection = nil }
        .onChange(of: followingLive) { _, live in
            // Returning to the newest caption need not change the caption ID.
            if live { selection = nil }
        }
    }
}

private struct DictionaryView: View {
    let hasCaption: Bool
    let study: CaptionStudy?
    @Binding var visible: Bool
    @Binding var selected: CaptionWord?
    private var words: [CaptionWord]? { study?.words }
    @State private var hovered: Int?
    let zoom: Double
    let compact: Bool
    var header = true

    var body: some View {
        VStack(spacing: 0) {
            if header {
                HStack(spacing: 8) {
                    Image(systemName: "book").foregroundStyle(mint)
                    Text("Dictionary").font(.system(size: 14, weight: .semibold))
                    if let count = words?.count, count > 0 {
                        Text("\(count)").font(.caption.monospacedDigit()).foregroundStyle(muted)
                    }
                    Spacer()
                    tool("sidebar.left", "Hide dictionary") { visible = false }
                }
                .frame(height: compact ? 38 : 48).padding(.leading, 16).padding(.trailing, 10)
                Divider()
            }
            if !hasCaption {
                hint("Word meanings will appear here with the caption.")
            } else if study != nil && words == nil {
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
            if !compact, let words, !words.isEmpty {
                Divider()
                Text(selected == nil ? "Select a word to highlight it" : "Select again to clear")
                    .font(.system(size: 11)).foregroundStyle(muted).frame(height: 30)
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).foregroundStyle(muted).multilineTextAlignment(.center)
            .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func reading(_ word: CaptionWord, scale: Double, active: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            if !word.pinyin.isEmpty {
                Text(word.pinyin).font(.system(size: 16 * scale, weight: .semibold, design: .rounded))
                    .foregroundStyle(amber)
            }
            Text(word.characters).font(.system(size: 17 * scale, weight: .medium))
                .foregroundStyle(active ? mint : .white)
        }
    }

    @ViewBuilder private func disclosure(_ word: CaptionWord, active: Bool) -> some View {
        if word.meanings.count > 1 {
            Image(systemName: active ? "chevron.up" : "chevron.down")
                .font(.system(size: 10, weight: .medium)).foregroundStyle(muted)
        }
    }

    @ViewBuilder private func meaning(_ word: CaptionWord, scale: Double, active: Bool) -> some View {
        if word.meanings.first != word.characters {
            Text(word.meanings.first ?? "No dictionary entry")
                .foregroundStyle(Color(white: 0.87)).lineLimit(active ? nil : 2)
                .font(.system(size: 13.5 * scale))
        }
    }

    private func row(_ word: CaptionWord) -> some View {
        let active = selected?.id == word.id
        let scale = min(1.28, max(0.9, zoom))
        return Button {
            selected = active ? nil : word
        } label: {
            VStack(alignment: .leading, spacing: compact ? 2 : 4) {
                ViewThatFits(in: .horizontal) {
                    if compact {
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            reading(word, scale: scale, active: active)
                            meaning(word, scale: scale, active: active)
                                .fixedSize()
                            Spacer(minLength: 0)
                            disclosure(word, active: active)
                        }
                    }
                    VStack(alignment: .leading, spacing: compact ? 2 : 4) {
                        HStack {
                            reading(word, scale: scale, active: active)
                            Spacer(minLength: 0)
                            disclosure(word, active: active)
                        }
                        meaning(word, scale: scale, active: active)
                    }
                }
                if active, word.meanings.count > 1 {
                    Text(word.meanings.dropFirst().prefix(4).joined(separator: "  ·  "))
                        .font(.system(size: 12.5 * scale)).foregroundStyle(muted).lineSpacing(2)
                        .padding(.top, 2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, compact ? 3 : 8).padding(.horizontal, 10)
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
