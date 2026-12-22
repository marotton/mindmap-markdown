import SwiftUI

/// Goes through what AI apps suggested, one change at a time.
struct ReviewBar: View {
    let suggestion: Suggestion
    let summary: String
    let place: Int             // 1 = first
    let count: Int
    let step: (Int) -> Void
    let keep: () -> Void
    let discard: () -> Void
    let keepAll: () -> Void
    let discardAll: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if count > 1 {
                HStack(spacing: 4) {
                    Button { step(-1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Previous suggestion")
                    Text("\(place) of \(count)").monospacedDigit()
                    Button { step(1) } label: { Image(systemName: "chevron.right") }.accessibilityLabel("Next suggestion")
                }
                .buttonStyle(.borderless)
            }
            Text("“\(suggestion.client)” suggests: \(summary)").lineLimit(2).frame(maxWidth: 440, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button("Discard", action: discard).help("⌥⌘⌫")
            Button("Keep", action: keep).help("⌥⌘↩")
            if count > 1 {
                Menu("All") {
                    Button("Keep All \(count)", action: keepAll)
                    Button("Discard All \(count)", action: discardAll)
                }
                .fixedSize()
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        .accessibilityElement(children: .contain)
    }
}
