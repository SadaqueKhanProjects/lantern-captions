import SwiftUI

/// Keep pronunciation and characters in one button. Only the sentence scrolls,
/// so the selected definition and the navigation controls stay within reach.
struct NaturalCaption: View {
    let guide: NaturalWords
    @Binding var selected: CaptionWord?
    let tracking: Bool
    let strip: Bool
    let scale: Double
    let showPinyin: Bool
    let showChinese: Bool
    let english: String?
    @State private var reading: CaptionWord?
    @State private var hovered: Int?

    private var focus: CaptionWord? {
        selected ?? (tracking ? reading ?? guide.steps.first?.word : guide.initial)
    }

    var body: some View {
        GeometryReader { bounds in
            let compact = bounds.size.height < 150
            let layout = strip ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                sentence(compact: compact)
                if strip, let english {
                    ScrollView {
                        VStack(spacing: 6) {
                            translation(english)
                            if let focus { definition(focus, compact: compact) }
                        }
                        .frame(maxWidth: .infinity, minHeight: bounds.size.height)
                    }
                    .frame(width: bounds.size.width * 0.38)
                } else if english != nil, let focus {
                    definition(focus, compact: compact)
                }
            }
        }
        // SwiftUI cancels this task on navigation, selection or a new caption.
        // It never delays audio capture or waits for the highlight to finish.
        .task(id: tracking && selected == nil) {
            reading = nil
            guard tracking, selected == nil else { return }
            for step in guide.steps {
                guard !Task.isCancelled else { return }
                reading = step.word
                do { try await Task.sleep(for: .milliseconds(step.milliseconds)) }
                catch { return }
            }
            // Leave a content word visible during a pause after the sentence.
            if !Task.isCancelled { reading = guide.initial }
        }
    }

    private func sentence(compact: Bool) -> some View {
        GeometryReader { bounds in
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: compact ? 4 : 9) {
                        WordRows {
                            ForEach(guide.tokens) { token in
                                pair(token).id(token.id)
                            }
                        }
                        if !strip, let english { translation(english) }
                    }
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, compact ? 10 : 17).padding(.vertical, compact ? 2 : 8)
                    .frame(maxWidth: .infinity, minHeight: bounds.size.height)
                }
                .onChange(of: focus?.id) { _, id in
                    if let id { reader.scrollTo(id) }
                }
            }
        }
    }

    private func translation(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: max(12, 19 * scale), weight: .medium))
            .foregroundStyle(Color(white: 0.94))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    private func pair(_ token: NaturalToken) -> some View {
        let active = focus?.id == token.id
        return Button {
            selected = token.word
        } label: {
            VStack(spacing: 3 * scale) {
                if showPinyin {
                    Text(verbatim: token.pinyin)
                        .font(.system(size: 21 * scale, weight: .semibold, design: .rounded))
                        .foregroundStyle(amber)
                }
                if showChinese {
                    Text(verbatim: token.characters)
                        .font(.system(size: 33 * scale, weight: .medium))
                        .foregroundStyle(active ? amber : .white)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 5).padding(.horizontal, 6)
            .background(active ? amber.opacity(0.17) : hovered == token.id ? Color.white.opacity(0.08) : .clear,
                        in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!token.hasDefinition)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityHint(token.hasDefinition ? "Hold this caption to study the word" : "")
        .onHover { inside in
            if inside && token.hasDefinition { hovered = token.id }
            else if hovered == token.id { hovered = nil }
        }
    }

    private func definition(_ word: CaptionWord, compact: Bool) -> some View {
        let label = [showChinese ? word.characters : "", showPinyin ? word.pinyin : ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        let meaning = word.meanings.first.flatMap { $0 == word.characters ? nil : $0 } ?? "No dictionary entry"
        return (Text(verbatim: label).fontWeight(.semibold).foregroundColor(amber)
                + Text(verbatim: "  —  " + meaning).foregroundColor(Color(white: 0.86)))
            .font(.system(size: compact ? 14 : max(13, 16 * scale)))
            .multilineTextAlignment(.center)
            .lineLimit(strip ? nil : compact ? 1 : 2).fixedSize(horizontal: false, vertical: true)
            .help(meaning)
            .textSelection(.enabled)
            .padding(.horizontal, 16).padding(.vertical, compact ? 4 : 7)
            .frame(maxWidth: .infinity)
            .background(Color.black.opacity(0.10))
    }
}

/// Centre each row by its actual width. A long word may wrap inside its own
/// column, but a line break can never separate its reading from its characters.
private struct WordRows: Layout {
    private let gap: CGFloat = 3

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width + gap }
        return CGSize(width: width, height: arrange(subviews, width: width, origin: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = arrange(subviews, width: bounds.width, origin: bounds.origin)
    }

    private func arrange(_ views: Subviews, width: CGFloat, origin: CGPoint?) -> CGFloat {
        var row: [(LayoutSubview, CGSize)] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var height: CGFloat = 0
        func finishRow() {
            if let origin {
                var left = origin.x + (width - x) / 2
                for (view, size) in row {
                    view.place(at: CGPoint(x: left, y: origin.y + y + height - size.height),
                               proposal: ProposedViewSize(size))
                    left += size.width + gap
                }
            }
            y += height + gap
            x = 0
            height = 0
            row.removeAll(keepingCapacity: true)
        }
        for view in views {
            var size = view.sizeThatFits(.unspecified)
            if size.width > width { size = view.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if !row.isEmpty && x + gap + size.width > width { finishRow() }
            x += (row.isEmpty ? 0 : gap) + size.width
            height = max(height, size.height)
            row.append((view, size))
        }
        if !row.isEmpty { finishRow() }
        return max(0, y - gap)
    }
}
