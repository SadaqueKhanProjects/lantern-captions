import SwiftUI

/// Both windows follow one mode, with independent sidebar preferences.
struct ReadingPreferences: DynamicProperty {
    @AppStorage(ReadingMode.preference) var mode = ReadingMode.initial
    @AppStorage("dictionary") private var learning = true
    @AppStorage("naturalDictionary") private var natural = false
    @AppStorage("reviewDictionary") private var reviewLearning = false
    @AppStorage("reviewNaturalDictionary") private var reviewNatural = false

    func sidebar(detached: Bool = false) -> Binding<Bool> {
        switch mode {
        case .learning: return detached ? $reviewLearning : $learning
        case .natural: return detached ? $reviewNatural : $natural
        case .immersion: return .constant(false)
        }
    }

    static func initialSidebar(detached: Bool = false) -> Bool {
        let preferences = UserDefaults.standard
        let mode = preferences.string(forKey: ReadingMode.preference).flatMap(ReadingMode.init) ?? .initial
        let learning = preferences.object(forKey: detached ? "reviewDictionary" : "dictionary") as? Bool
        let natural = preferences.bool(forKey: detached ? "reviewNaturalDictionary" : "naturalDictionary")
        return mode.dictionaryVisible(learning: learning ?? !detached, natural: natural)
    }
}

struct ModeBar: View {
    @AppStorage(ReadingMode.preference) private var mode = ReadingMode.initial

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ReadingMode.allCases, id: \.self) { choice in
                let active = choice == mode
                Button { mode = choice } label: {
                    HStack(spacing: 5) {
                        Image(systemName: choice.icon).font(.system(size: 11))
                        Text(choice.rawValue).font(.system(size: 12, weight: active ? .semibold : .medium))
                    }
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity).frame(height: 26)
                    .foregroundStyle(active ? amber : muted)
                    .background(active ? amber.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(choice.help).accessibilityLabel(choice.rawValue)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(3).background(.black.opacity(0.21), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 19).padding(.bottom, 5)
    }
}

/// Keep explanations tied to the displayed line, including after a history search.
struct StudyNote: View {
    let caption: Caption
    let scale: Double
    let order: String?
    @Binding var preferOrder: Bool

    var body: some View {
        let literal = preferOrder ? nil : caption.literal
        Group {
            if let text = literal ?? order {
                VStack(alignment: .leading, spacing: 3 * scale) {
                    let title = literal == nil ? "Word order" : "Literal meaning"
                    if order != nil && caption.literal != nil {
                        Button {
                            preferOrder.toggle()
                        } label: {
                            HStack(spacing: 6) {
                                Text(title)
                                Image(systemName: "arrow.left.arrow.right").imageScale(.small)
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(literal == nil ? "Show literal meaning" : "Show word order")
                        .help(literal == nil ? "Show the literal English meaning" : "See each word in Mandarin order")
                    } else {
                        Text(title)
                    }
                    Text(verbatim: text)
                        .font(.system(size: max(12, 14 * scale)))
                        .foregroundStyle(Color(white: 0.85))
                        .lineSpacing(2)
                        .textSelection(.enabled)
                }
                .font(.system(size: max(11, 12 * scale), weight: .semibold))
                .foregroundStyle(mint)
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    Capsule().fill(mint.opacity(0.55)).frame(width: 2)
                }
            }
        }
    }
}
