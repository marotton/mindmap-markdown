import SwiftUI
import AppKit

/// A one-line field that hands Return, Esc and the arrow keys to its owner. SwiftUI's
/// TextField keeps some of those for itself.
struct CommandField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    /// The field takes the keyboard each time this changes. 0 = leave the focus alone.
    var focusRequest = 1
    let onSubmit: () -> Void
    var onCancel: () -> Void = {}
    var onMove: (Int) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 14)])
        field.setAccessibilityLabel(placeholder)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 14)
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        if focusRequest != context.coordinator.focused {
            context.coordinator.focused = focusRequest
            if focusRequest != 0 { focus(field, attempts: 10) }
        }
    }

    private func focus(_ field: NSTextField, attempts: Int) {
        DispatchQueue.main.async {
            if let window = field.window { window.makeFirstResponder(field) }
            else if attempts > 0 { focus(field, attempts: attempts - 1) }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: CommandField
        var focused = 0
        init(_ parent: CommandField) { self.parent = parent }

        func controlTextDidChange(_ note: Notification) {
            if let field = note.object as? NSTextField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)): parent.onSubmit()
            case #selector(NSResponder.cancelOperation(_:)): parent.onCancel()
            case #selector(NSResponder.moveUp(_:)): parent.onMove(-1)
            case #selector(NSResponder.moveDown(_:)): parent.onMove(1)
            default: return false
            }
            return true
        }
    }
}
