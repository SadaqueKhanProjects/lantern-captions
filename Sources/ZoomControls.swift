import SwiftUI

struct ZoomControls: View {
    @Binding var size: Double

    var body: some View {
        HStack(spacing: 0) {
            tool("minus", "Zoom out (⌘−)") { size = CaptionZoom.snapped(size - 0.1) }
                .disabled(size <= CaptionZoom.range.lowerBound)
            Button { size = 1 } label: {
                Text(size, format: .percent.precision(.fractionLength(0)))
                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                    .foregroundStyle(size == 1 ? .white : amber)
                    .frame(minWidth: 42, minHeight: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Reset caption zoom")
            .accessibilityValue(Text(size, format: .percent))
            .help("Reset to 100% (⌘0)")
            tool("plus", "Zoom in (⌘+)") { size = CaptionZoom.snapped(size + 0.1) }
                .disabled(size >= CaptionZoom.range.upperBound)
        }
        .background(.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 7))
    }
}
