import SwiftUI

/// The brain dump: type thoughts in any order, then click each one to file it on the map.
struct InboxPanel: View {
    let items: [MindNode]
    var found: UUID? = nil
    /// Label of the topic a click files under.
    let target: String
    let theme: Theme
    /// Height of the title bar, toolbar and tab bar, which the panel runs under.
    let topBar: CGFloat
    @Binding var draft: String
    let focusRequest: Int
    let add: () -> Void
    let file: (UUID) -> Void
    let delete: (UUID) -> Void
    let leave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CommandField(text: $draft, placeholder: "Add a thought", focusRequest: focusRequest,
                         onSubmit: add, onCancel: leave)
                .frame(height: 20)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(theme.background[0]))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.accent, lineWidth: 1.5))
                .padding(.bottom, 16)

            if items.isEmpty {
                Text("Empty your head here. Press Return after each thought and arrange them later.")
                    .font(.callout).foregroundStyle(theme.muted)
            } else {
                Text("To arrange").font(.callout.weight(.semibold)).foregroundStyle(theme.muted)
                    .padding(.bottom, 2)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(items) { item in row(item) }
                        }
                    }
                    .onChange(of: found, initial: true) { _, id in if let id { proxy.scrollTo(id, anchor: .center) } }
                }
                Text("Click a thought to add it under “\(target)”, or drag it onto the map.")
                    .font(.callout).foregroundStyle(theme.muted).padding(.top, 10)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, topBar + 12)
        .padding(.bottom, 14)
        .frame(width: 236)
        .foregroundStyle(theme.text)
        .background(theme.line.opacity(0.35))
        .overlay(alignment: .trailing) { Rectangle().fill(theme.line).frame(width: 1) }
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
    }

    private func row(_ item: MindNode) -> some View {
        Button { file(item.id) } label: {
            HStack(alignment: .firstTextBaseline) {
                Text(item.title).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                if item.descendantCount > 0 {
                    Text("+\(item.descendantCount)").font(.caption).foregroundStyle(theme.muted)
                }
            }
            .padding(.vertical, 8)
            .background {
                if item.id == found { RoundedRectangle(cornerRadius: 6).fill(theme.accent.opacity(0.14)).padding(.horizontal, -6) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .draggable(item.id.uuidString)
        .accessibilityAddTraits(item.id == found ? .isSelected : [])
        .contextMenu {
            Button("Add Under “\(target)”") { file(item.id) }
            Button("Delete", role: .destructive) { delete(item.id) }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
    }
}
