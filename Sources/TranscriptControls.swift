import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct TranscriptControls: View {
    @ObservedObject var session: Session
    var inline = false
    @State private var confirmClear = false

    var body: some View {
        HStack(spacing: 8) {
            if session.active {
                let count = session.review.entries.count
                Label(count == 1 ? "1 caption" : "\(count) captions", systemImage: "text.alignleft")
                    .monospacedDigit().foregroundStyle(mint)
                Spacer(minLength: 0)
                if let id = session.line?.id {
                    let flagged = session.currentFlagged
                    Button {
                        session.toggleFlag(id)
                    } label: {
                        Label(flagged ? "Flagged" : "Flag line", systemImage: flagged ? "flag.fill" : "flag")
                            .foregroundStyle(flagged ? amber : .white)
                    }
                    .help(flagged ? "Remove this flag" : "Mark this line for your agent to check")
                }
            } else {
                let previous = !session.review.entries.isEmpty
                let title = previous ? "Keep next transcript" : "Keep transcript"
                Toggle(inline ? title : title + " for review",
                       isOn: $session.keepTranscript)
                    .toggleStyle(.checkbox).tint(mint)
                    .help("Keep text from all Mac playback in memory for one session. Export after Stop, before starting again or quitting. Each caption expires after 24 hours.")
                Spacer(minLength: 0)
                if previous && session.review.wholeSession {
                    Button("Clear", role: .destructive) { confirmClear = true }
                        .foregroundStyle(muted)
                        .help("Clear this transcript from memory")
                        .alert("Clear the transcript?", isPresented: $confirmClear) {
                            Button("Cancel", role: .cancel) {}
                            Button("Clear", role: .destructive) {
                                if !session.active { session.clearHistory() }
                            }
                        } message: {
                            Text("All captions and flags in memory will be lost. Any files you exported will stay on disk.")
                        }
                } else if !inline {
                    Text("Text only").font(.system(size: 11)).foregroundStyle(muted)
                }
            }
        }
        .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
        .lineLimit(1).minimumScaleFactor(0.85)
        .padding(.horizontal, inline ? 6 : 19).frame(height: 33)
        .background(inline ? .clear : Color.black.opacity(0.08))
    }
}

@MainActor
struct ExportButton: View {
    @ObservedObject var session: Session

    private var detail: String {
        guard session.review.wholeSession else { return "JSON · One line only" }
        let entries = session.review.entries
        let count = entries.count
        let flagged = entries.lazy.filter(\.flagged).count
        let lines = count == 1 ? "1 line" : "\(count) lines"
        return flagged == 0 ? "\(lines) · JSON" : "\(lines) · \(flagged) flagged"
    }

    var body: some View {
        Button(action: chooseFile) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle").font(.system(size: 18))
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.exporting ? "Exporting…" : session.review.wholeSession ? "Export transcript" : "Export last caption")
                        .font(.system(size: 13, weight: .semibold))
                    Text(detail).font(.system(size: 11)).foregroundStyle(muted)
                }
                .lineLimit(1).minimumScaleFactor(0.85)
            }
            .foregroundStyle(mint).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Save a JSON file for agent review before starting again or quitting. Includes English even when hidden.")
    }

    private func chooseFile() {
        guard !session.exporting, !session.active else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.isExtensionHidden = false
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyy-MM-dd-HHmmss"
        panel.nameFieldStringValue = "Lantern-review-\(date.string(from: Date())).json"
        panel.title = "Export for agent review"
        panel.message = "Includes recognised text from Mac playback, alternative readings and hidden English. No audio. Check before sharing. The file stays until you delete it."
        panel.level = .modalPanel
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                try await session.exportReview(to: url)
                let alert = NSAlert()
                alert.messageText = "Review file saved"
                alert.informativeText = url.lastPathComponent
                alert.addButton(withTitle: "Done")
                alert.addButton(withTitle: "Show in Finder")
                alert.window.level = .modalPanel
                if alert.runModal() == .alertSecondButtonReturn {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            } catch {
                let alert = NSAlert()
                alert.messageText = "Couldn’t export this review"
                alert.informativeText = error is ReviewExport.Failure
                    ? "The transcript changed or expired. Try again if captions are still available."
                    : error.localizedDescription
                alert.window.level = .modalPanel
                alert.runModal()
            }
        }
    }
}
