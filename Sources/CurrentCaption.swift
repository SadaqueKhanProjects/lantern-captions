import SwiftUI

/// The parent keys this view by caption ID so each phrase starts at the top
/// with its own text selection, reading notes and dictionary highlight.
@MainActor
struct CurrentCaption: View {
    let line: HistoryLine
    let scale: Double
    let study: CaptionStudy?
    @Binding var selected: CaptionWord?
    let strip: Bool
    @Binding var revealed: UUID?
    let preview: Bool
    let tracking: Bool
    var delete: (UUID) -> Void

    @AppStorage(ReadingMode.preference) private var mode = ReadingMode.initial
    @AppStorage("english") private var showEnglish = true
    @AppStorage("hanzi") private var showChinese = true
    @AppStorage("pinyin") private var showPinyin = true

    private var natural: NaturalWords? {
        guard mode == .natural, showChinese || showPinyin, let words = study?.words else { return nil }
        let guide = NaturalWords(caption: line.caption, words: words)
        return guide.tokens.isEmpty ? nil : guide
    }

    var body: some View {
        let english = mode.englishVisible(enabled: showEnglish, caption: line.id, revealed: revealed)
        Group {
            if let natural {
                NaturalCaption(guide: natural, selected: $selected, tracking: tracking, strip: strip,
                               scale: scale, showPinyin: showPinyin, showChinese: showChinese,
                               english: english ? line.caption.english : nil)
            } else {
                // Keep the raw lines visible if lookup fails or older readings
                // cannot be paired reliably. Never drop unmatched source text.
                GeometryReader { bounds in
                    // Allow for the two outer and inner insets and the column gap.
                    let usable = max(0, bounds.size.width - 2 * (12 + 13) - 24)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            if !strip {
                                HStack(spacing: 7) {
                                    Image(systemName: "book.fill")
                                    if preview {
                                        Text("Example")
                                    } else {
                                        Text(line.timestamp, format: .dateTime.hour().minute().second())
                                            .monospacedDigit()
                                    }
                                    if english, let source = line.caption.englishTranslationSource {
                                        Text("From \(source)")
                                            .foregroundStyle(muted)
                                            .padding(.horizontal, 7).padding(.vertical, 2)
                                            .background(muted.opacity(0.10), in: Capsule())
                                            .help("The English line is translated from \(source) audio.")
                                    }
                                }
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(mint)
                            }
                            CaptionText(caption: line.caption, scale: scale, englishVisible: english,
                                        revealed: $revealed, highlight: selected, order: study?.order,
                                        mandarinColumn: strip ? usable * 0.58 : nil)
                        }
                        .padding(.horizontal, 13).padding(.vertical, strip ? 5 : 14)
                        .frame(minHeight: strip ? max(0, min(120, bounds.size.height - 4)) : nil)
                        .background(mint.opacity(0.065), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(alignment: .leading) {
                            Capsule().fill(mint).frame(width: 3).padding(.vertical, 14)
                        }
                        .padding(.horizontal, 12).padding(.vertical, strip ? 2 : 5)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button("Copy caption") { copyCaption(line.caption, mode: mode, revealed: revealed) }
            if !preview {
                Button("Remove caption", role: .destructive) { delete(line.id) }
            }
        }
    }
}
