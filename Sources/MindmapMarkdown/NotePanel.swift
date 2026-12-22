import SwiftUI
import AppKit

/// The note of the selected topic, in the panel on the right.
struct NotePanel: View {
    let title: String?          // nil when nothing is selected
    @Binding var text: String
    let focusRequest: Int
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title.map { $0.isEmpty ? "Untitled topic" : $0 } ?? "Note").font(.headline).lineLimit(2)
                Spacer()
                Button("Done", action: close)
            }
            .padding(12)
            Divider()
            if title == nil {
                Text("Select a topic to read or write its note.").foregroundStyle(.secondary).padding(12)
                Spacer()
            } else {
                NoteEditor(text: $text, focusRequest: focusRequest, onCancel: close)
            }
        }
    }
}

/// A plain text view. Its own undo is off because the map's undo covers notes too.
struct NoteEditor: NSViewRepresentable {
    @Binding var text: String
    let focusRequest: Int
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = false
        view.drawsBackground = false
        view.font = .systemFont(ofSize: 14)
        view.textColor = .labelColor
        view.textContainerInset = NSSize(width: 8, height: 12)
        // Notes are Markdown, so typing shouldn't swap in curly quotes or long dashes.
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.setAccessibilityLabel("Note")
        view.string = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.string != text { view.string = text }
        if context.coordinator.focused != focusRequest {
            context.coordinator.focused = focusRequest
            DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoteEditor
        var focused = 0
        init(_ parent: NoteEditor) { self.parent = parent }

        func textDidChange(_ note: Notification) {
            if let view = note.object as? NSTextView { parent.text = view.string }
        }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
            parent.onCancel()
            return true
        }
    }
}
