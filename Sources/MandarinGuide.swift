import SwiftUI

/// An offline reference, independent of the current caption and the audio session.
struct MandarinGuide: View {
    enum Topic: String, CaseIterable {
        case tones = "Tones"
        case order = "Word order"
        case questions = "Questions"
        case particles = "Particles"
    }

    @Binding var topic: Topic
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "book.closed").foregroundStyle(mint)
                Text("Mandarin essentials").font(.system(size: 15, weight: .semibold))
                Spacer()
                tool("xmark", "Close Mandarin guide", action: close)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.top, 10).padding(.bottom, 8)
            Picker("Topic", selection: $topic) {
                ForEach(Topic.allCases, id: \.self) { topic in
                    Text(topic.rawValue).tag(topic)
                }
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch topic {
                    case .tones: tones
                    case .order: wordOrder
                    case .questions: questions
                    case .particles: particles
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 10)
            }
            .id(topic) // A new topic starts at the top, even after scrolling the previous one.
            .scrollBounceBehavior(.basedOnSize)
        }
        .font(.system(size: 13))
        .foregroundStyle(.white)
        .padding(.horizontal, 17).padding(.bottom, 8)
        .frame(width: 372, height: 412)
        .background(lanternBackground)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var tones: some View {
        heading("Follow each curve with your voice.")
        VStack(spacing: 0) {
            tone(.first, "High and level", "mā", "妈", "mum")
            tone(.second, "Rising", "má", "麻", "hemp")
            tone(.third, "Low dip", "mǎ", "马", "horse")
            tone(.fourth, "Falling", "mà", "骂", "scold")
            tone(.neutral, "Neutral, light", "ma", "吗", "question")
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        VStack(alignment: .leading, spacing: 6) {
            heading("Listen for the third tone")
            Text("In speech it often stays low. When two third tones meet, the first usually rises.")
            HStack(spacing: 8) {
                Text("你好").font(.system(size: 17))
                pronunciation("nǐ hǎo")
                Image(systemName: "arrow.right").foregroundStyle(muted).accessibilityLabel("sounds like")
                pronunciation("ní hǎo")
                Text("hello").foregroundStyle(muted)
            }
        }
    }

    @ViewBuilder private var wordOrder: some View {
        heading("Time and place usually come before the verb.")
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                part("Who", "wǒ", "我", "I")
                part("When", "jīntiān", "今天", "today")
                part("Where", "zài jiā", "在家", "at home")
                part("Action", "kàn", "看", "read")
                part("What", "shū", "书", "books")
            }
            Text("I’m reading at home today.")
        }
        .padding(.vertical, 10)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        Text("You can also start with the time.")
        Divider()
        heading("不 for a choice, 没 for what didn’t happen")
        HStack {
            example("我不去。", "Wǒ bù qù.", "I’m not going.")
            Spacer()
            example("我没去。", "Wǒ méi qù.", "I didn’t go.")
        }
        Text("Before a fourth tone, 不 (bù) sounds like bú.").foregroundStyle(muted)
    }

    @ViewBuilder private var questions: some View {
        heading("Add 吗 (ma) for a yes or no answer.")
        example("你喝茶吗？", "Nǐ hē chá ma?", "Do you drink tea?")
        Divider()
        heading("Put the question word where the answer goes.")
        example("你喝什么？", "Nǐ hē shénme?", "What do you drink?")
        example("我喝茶。", "Wǒ hē chá.", "I drink tea.")
        Divider()
        heading("Ask with a verb and its negative.")
        example("你去不去？", "Nǐ qù bu qù?", "Are you going or not?")
    }

    @ViewBuilder private var particles: some View {
        particle("了 (le) can signal a change.", "下雨了。", "Xià yǔ le.", "It’s started raining.")
        Divider()
        particle("过 (guo) marks a past experience.", "我看过。", "Wǒ kàn guo.", "I’ve seen it before.")
        Divider()
        particle("吧 (ba) softens a suggestion.", "走吧。", "Zǒu ba.", "Let’s go.")
        Divider()
        particle("呢 (ne) can return a question.", "你呢？", "Nǐ ne?", "What about you?")
    }

    private func particle(_ note: String, _ hanzi: String, _ pinyin: String, _ english: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            heading(note)
            example(hanzi, pinyin, english)
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).fontWeight(.semibold).foregroundStyle(mint)
    }

    private func pronunciation(_ pinyin: String) -> some View {
        Text(pinyin).font(.system(size: 15, weight: .medium, design: .rounded)).foregroundStyle(amber)
    }

    private func example(_ hanzi: String, _ pinyin: String, _ english: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                Text(hanzi).font(.system(size: 18))
                pronunciation(pinyin)
            }
            Text(english).foregroundStyle(muted)
        }.accessibilityElement(children: .combine)
    }

    private func part(_ role: String, _ pinyin: String, _ hanzi: String, _ meaning: String) -> some View {
        VStack(spacing: 6) {
            Text(role).font(.system(size: 12)).foregroundStyle(muted)
            pronunciation(pinyin)
            Text(hanzi).font(.system(size: 19))
            Text(meaning).font(.system(size: 12))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func tone(_ pitch: Pitch, _ description: String, _ pinyin: String,
                      _ hanzi: String, _ meaning: String) -> some View {
        HStack(spacing: 7) {
            Text(pitch.rawValue).foregroundStyle(muted).frame(width: 12)
            pitch.contour.frame(width: 32, height: 18).foregroundStyle(mint).accessibilityHidden(true)
            Text(description)
            Spacer(minLength: 0)
            pronunciation(pinyin).frame(width: 32)
            Text(hanzi).font(.system(size: 18)).frame(width: 24)
            Text(meaning).foregroundStyle(muted).frame(width: 58, alignment: .leading)
        }
        .frame(minHeight: 34)
        .accessibilityElement(children: .combine)
    }
}

/// A dot indicates a light syllable whose pitch depends on the preceding tone.
private enum Pitch: String {
    case first = "1", second = "2", third = "3", fourth = "4", neutral = ""

    @ViewBuilder var contour: some View {
        if self == .neutral {
            Circle().frame(width: 5, height: 5)
        } else {
            Path { path in
                switch self {
                case .first:
                    path.move(to: CGPoint(x: 2, y: 2))
                    path.addLine(to: CGPoint(x: 30, y: 2))
                case .second:
                    path.move(to: CGPoint(x: 2, y: 12))
                    path.addQuadCurve(to: CGPoint(x: 30, y: 2), control: CGPoint(x: 14, y: 13))
                case .third:
                    path.move(to: CGPoint(x: 2, y: 10))
                    path.addCurve(to: CGPoint(x: 30, y: 5), control1: CGPoint(x: 14, y: 19),
                                  control2: CGPoint(x: 20, y: 19))
                case .fourth:
                    path.move(to: CGPoint(x: 2, y: 2))
                    path.addLine(to: CGPoint(x: 30, y: 16))
                case .neutral: break
                }
            }
            .stroke(style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
    }
}
