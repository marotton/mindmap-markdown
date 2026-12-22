import SwiftUI

/// Goes through what AI apps suggested, one change at a time.
struct ReviewBar: View {
    let suggestion: Suggestion
    let summary: String
    let place: Int             // 1 = first
    let count: Int
    /// How many were asked for together with this one.
    let groupCount: Int
    @Binding var showsList: Bool
    /// What's being typed as the reason to discard it, or `nil`.
    @Binding var why: String?
    let list: AnyView
    let step: (Int) -> Void
    let keep: () -> Void
    let discard: (String) -> Void
    let keepGroup: () -> Void
    let discardGroup: () -> Void
    let keepAll: () -> Void
    let discardAll: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if let text = why { reason(text) } else { choices }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var choices: some View {
        if count > 1 {
            HStack(spacing: 4) {
                Button { step(-1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Previous suggestion")
                Button { showsList.toggle() } label: { Text("\(place) of \(count)").monospacedDigit() }
                    .help("Show them all")
                    .popover(isPresented: $showsList, arrowEdge: .top) { list }
                Button { step(1) } label: { Image(systemName: "chevron.right") }.accessibilityLabel("Next suggestion")
            }
            .buttonStyle(.borderless)
        }
        VStack(alignment: .leading, spacing: 2) {
            Text("“\(suggestion.client)” suggests: \(summary)").lineLimit(2)
            if !suggestion.reason.isEmpty { Text(suggestion.reason).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
        }
        .frame(maxWidth: 440, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        Button("Discard") { discard("") }.help("⌥⌘⌫")
        Button("Keep", action: keep).help("⌥⌘↩")
        Menu("More") {
            Button("Discard and Say Why…") { why = "" }
            if groupCount > 1, groupCount < count {
                Divider()
                Button("Keep These \(groupCount)", action: keepGroup)
                Button("Discard These \(groupCount)", action: discardGroup)
            }
            if count > 1 {
                Divider()
                Button("Keep All \(count)", action: keepAll)
                Button("Discard All \(count)", action: discardAll)
            }
        }
        .fixedSize()
    }

    @ViewBuilder private func reason(_ text: String) -> some View {
        Text("Tell “\(suggestion.client)” why:")
        CommandField(text: Binding(get: { text }, set: { why = $0 }), placeholder: "Too long, already on the map…", onSubmit: { discard(text) }, onCancel: { why = nil })
            .frame(width: 300, height: 20)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.separator))
        Button("Cancel") { why = nil }
        Button("Discard") { discard(text) }
    }
}

/// Everything that's waiting, by request, so several can be decided in any order.
struct ReviewList: View {
    struct Row: Identifiable { let id: UUID; let summary: String }
    struct Group: Identifiable { let id: UUID; let client: String; let reason: String; let rows: [Row] }

    let groups: [Group]
    let current: UUID?
    let show: (UUID) -> Void
    let keep: ([UUID]) -> Void
    let discard: ([UUID]) -> Void

    static func groups(_ suggestions: [Suggestion], in map: MindNode, old: MindNode) -> [Group] {
        var order: [UUID] = [], some: [UUID: [Suggestion]] = [:]
        for s in suggestions { if some[s.group] == nil { order.append(s.group) }; some[s.group, default: []].append(s) }
        return order.map { id in
            let list = some[id]!
            return Group(id: id, client: list[0].client, reason: list.first { !$0.reason.isEmpty }?.reason ?? "",
                         rows: list.map { Row(id: $0.id, summary: $0.edit.summary(in: map, old: old)) })
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(group.reason.isEmpty ? group.client : "\(group.client): \(group.reason)").font(.headline).lineLimit(3)
                            Spacer(minLength: 12)
                            if group.rows.count > 1 {
                                Button("Discard \(group.rows.count)") { discard(group.rows.map(\.id)) }
                                Button("Keep \(group.rows.count)") { keep(group.rows.map(\.id)) }
                            }
                        }
                        ForEach(group.rows) { row in
                            HStack {
                                Button { show(row.id) } label: {
                                    Text(row.summary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Show it on the map")
                                Button { discard([row.id]) } label: { Image(systemName: "xmark") }.help("Discard").accessibilityLabel("Discard")
                                Button { keep([row.id]) } label: { Image(systemName: "checkmark") }.help("Keep").accessibilityLabel("Keep")
                            }
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 6).fill(row.id == current ? Color.primary.opacity(0.08) : .clear))
                        }
                    }
                }
            }
            .padding(14)
        }
        .frame(width: 480)
        .frame(maxHeight: 420)
    }
}
