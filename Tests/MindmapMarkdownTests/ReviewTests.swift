import XCTest
@testable import MindmapMarkdown

@MainActor final class ReviewTests: XCTestCase {
    private func n(_ t: String, _ k: [MindNode] = []) -> MindNode { MindNode(title: t, children: k) }
    private func outline(_ n: MindNode) -> String { n.title + (n.children.isEmpty ? "" : "(" + n.children.map(outline).joined(separator: ",") + ")") }

    private func trip() -> (MindMapDocument, [String: UUID]) {
        let doc = MindMapDocument(root: n("M", [n("A", [n("a1"), n("a2")]), n("B", [n("b1")]), n("C")]))
        var ids: [String: UUID] = [:]
        func visit(_ n: MindNode) { ids[n.title] = n.id; n.children.forEach(visit) }
        visit(doc.root)
        return (doc, ids)
    }

    func testNothingChangesUntilKept() throws {
        let (doc, id) = trip(), undo = UndoManager(), before = doc.root
        let new = n("new", [n("kid")])
        doc.suggest([.add(new, parent: id["B"]!, before: id["b1"]), .edit(id["A"]!, title: "AA", note: "why", task: nil), .delete(id["C"]!)], client: "X")
        XCTAssertEqual(doc.root, before); XCTAssertEqual(outline(doc.review.draft), "M(AA(a1,a2),B(new(kid),b1))")
        XCTAssertEqual(outline(doc.review.display), "M(AA(a1,a2),B(new(kid),b1),C)", "a deleted topic stays in sight")
        XCTAssertEqual(doc.review.marks, [new.id: .added, new.children[0].id: .added, id["A"]!: .changed, id["C"]!: .removed])
        XCTAssertFalse(String(describing: try doc.snapshot(contentType: .markdownText)).contains("new"), "nor is it saved")
        let s = doc.review.suggestions
        XCTAssertEqual(s.map { $0.edit.summary(in: doc.review.display, old: doc.root) }, ["add “new” under “B”, with 1 under it", "change “A”: rename it “AA”, new note “why”", "delete “C”"])
        doc.keep([s[0].id], undo: undo)
        XCTAssertEqual(outline(doc.root), "M(A(a1,a2),B(new(kid),b1),C)"); XCTAssertEqual(doc.review.suggestions.count, 2)
        undo.undo(); XCTAssertEqual(doc.root, before)
        doc.discard(s[2].id); XCTAssertEqual(outline(doc.review.draft), "M(AA(a1,a2),B(b1),C)")
        doc.discard(nil); XCTAssertEqual(doc.review.draft, before); XCTAssertEqual(doc.review.display, before); XCTAssertTrue(doc.review.marks.isEmpty)
    }

    func testChangesToWaitingTopicsBecomePartOfThem() {
        let (doc, id) = trip(), new = n("new"), kid = n("kid")
        doc.suggest([.add(new, parent: id["A"]!, before: nil), .edit(new.id, title: "newer", note: nil, task: .done), .add(kid, parent: new.id, before: nil)], client: "X")
        XCTAssertEqual(doc.review.suggestions.count, 1); XCTAssertEqual(outline(doc.review.draft), "M(A(a1,a2,[x] newer(kid)),B(b1),C)")
        doc.suggest([.delete(kid.id)], client: "X"); XCTAssertEqual(doc.review.suggestions.count, 1)
        doc.suggest([.delete(new.id)], client: "X"); XCTAssertTrue(doc.review.suggestions.isEmpty)
        doc.suggest([.edit(id["B"]!, title: "x", note: nil, task: nil), .edit(id["B"]!, title: "y", note: "n", task: nil),
                     .move(id["C"]!, parent: id["A"]!, before: nil), .move(id["C"]!, parent: id["B"]!, before: nil),
                     .connect(id["a1"]!, to: id["b1"]!, label: "", newID: "aaaaa2"), .connect(id["a1"]!, to: id["b1"]!, label: "so", newID: "aaaaa3")], client: "X")
        XCTAssertEqual(doc.review.suggestions.count, 3)
        XCTAssertEqual(outline(doc.review.draft), "M(A(a1 [[#^aaaaa2|so]],a2),y(b1 ^aaaaa2,C))")
        doc.suggest([.disconnect(id["a1"]!, to: id["b1"]!)], client: "X"); XCTAssertEqual(doc.review.suggestions.count, 2)
    }

    func testKeepingOneBringsWhatItNeeds() {
        var (doc, id) = trip()
        let new = n("new")
        doc.suggest([.add(new, parent: id["B"]!, before: nil), .edit(id["C"]!, title: "CC", note: nil, task: nil), .move(id["a1"]!, parent: new.id, before: nil)], client: "X")
        doc.keep([doc.review.suggestions[2].id], undo: nil)
        XCTAssertEqual(outline(doc.root), "M(A(a2),B(b1,new(a1)),C)"); XCTAssertEqual(doc.review.suggestions.count, 1)

        // Deleting a branch after a topic was moved out of it must not delete that topic.
        (doc, id) = trip()
        doc.suggest([.move(id["a1"]!, parent: id["B"]!, before: nil), .delete(id["A"]!)], client: "X")
        doc.keep([doc.review.suggestions[1].id], undo: nil)
        XCTAssertEqual(outline(doc.root), "M(B(b1,a1),C)")

        // A second move can't replace the first when something in between depends on it.
        (doc, id) = trip()
        doc.suggest([.move(id["a1"]!, parent: id["M"]!, before: nil), .move(id["A"]!, parent: id["a1"]!, before: nil), .move(id["a1"]!, parent: id["C"]!, before: nil)], client: "X")
        XCTAssertEqual(outline(doc.review.draft), "M(B(b1),C(a1(A(a2))))"); XCTAssertEqual(doc.review.suggestions.count, 3)
        doc.keep([doc.review.suggestions[1].id], undo: nil); XCTAssertEqual(outline(doc.root), "M(B(b1),C,a1(A(a2)))")
    }

    func testKeepingOneLeavesUnrelatedOnesWaiting() {
        let (doc, id) = trip()
        doc.suggest([.edit(id["B"]!, title: "BB", note: nil, task: nil), .move(id["a1"]!, parent: id["M"]!, before: nil),
                     .delete(id["C"]!), .move(id["A"]!, parent: id["a1"]!, before: nil)], client: "X")
        doc.keep([doc.review.suggestions[3].id], undo: nil)
        XCTAssertEqual(outline(doc.root), "M(B(b1),C,a1(A(a2)))", "only the move it needs comes along")
        XCTAssertEqual(doc.review.suggestions.map(\.edit.topic), [id["B"]!, id["C"]!])
    }

    func testThePersonsOwnWork() {
        let (doc, id) = trip(), new = n("new"), other = n("other")
        doc.suggest([.add(new, parent: id["B"]!, before: nil), .add(other, parent: id["C"]!, before: nil), .delete(id["a2"]!)], client: "X")
        doc.adopt([id["C"], nil], undo: nil); XCTAssertEqual(doc.review.suggestions.count, 3, "the topic it's under isn't suggested")
        doc.adopt([new.id], undo: nil); XCTAssertEqual(outline(doc.root), "M(A(a1,a2),B(b1,new),C)")
        doc.adopt([id["a2"]], undo: nil); XCTAssertEqual(doc.review.suggestions.count, 2, "working on a topic doesn't delete it")
        doc.apply("", undo: nil) { _ = $0.remove(id["C"]!) }
        XCTAssertEqual(doc.review.suggestions.count, 1, "a suggestion under a deleted topic is dropped")
        doc.apply("", undo: nil) { $0.update(id["B"]!) { $0.collapsed = true } }
        doc.suggest([.add(n("late"), parent: id["B"]!, before: nil)], client: "X")
        XCTAssertTrue(doc.review.display.find(id["B"]!)!.collapsed); doc.keep(doc.review.suggestions.map(\.id), undo: nil)
        XCTAssertEqual(outline(doc.root), "M(A(a1),B(b1,new,late))"); XCTAssertTrue(doc.review.suggestions.isEmpty)
    }

    func testRandomSuggestions() {
        var random = SystemRandomNumberGenerator(), made = 0
        for round in 0..<400 {
            let (doc, _) = trip(), before = doc.root
            for step in 0..<8 {
                let all = Array(doc.review.draft.allIDs)
                func any() -> UUID { all.randomElement(using: &random)! }
                let edit: MapEdit
                switch Int.random(in: 0..<7, using: &random) {
                case 0, 1: edit = .add(n("n\(step)", Bool.random() ? [n("k\(step)")] : []), parent: any(), before: any())
                case 2: edit = .edit(any(), title: "e\(step)", note: Bool.random() ? "n" : nil, task: nil)
                case 3: edit = .move(any(), parent: any(), before: any())
                case 4: edit = .delete(any())
                case 5: edit = .connect(any(), to: any(), label: "", newID: Connection.newID())
                default: edit = .disconnect(any(), to: any())
                }
                var goal = doc.review.draft
                guard edit.apply(to: &goal) else { continue }
                goal.tidyConnections(previous: before)
                doc.suggest([edit], client: "X"); made += 1
                XCTAssertEqual(doc.review.draft, goal, "round \(round)"); XCTAssertEqual(doc.root, before)
                XCTAssertTrue(doc.review.display.allIDs.isSuperset(of: goal.allIDs))
            }
            let draft = doc.review.draft
            if round % 3 == 0 { doc.discard(nil); XCTAssertEqual(doc.review.display, before) }
            else if round % 3 == 1 { doc.keep(doc.review.suggestions.map(\.id), undo: nil); XCTAssertEqual(doc.root.allIDs, draft.allIDs); XCTAssertEqual(outline(doc.root), outline(draft)) }
            else {
                while let s = doc.review.suggestions.randomElement(using: &random) {
                    let left = doc.review.suggestions.count, kept = doc.root
                    if Bool.random() { doc.keep([s.id], undo: nil) } else { doc.discard(s.id); XCTAssertEqual(doc.root, kept) }
                    XCTAssertLessThan(doc.review.suggestions.count, left)
                }
                XCTAssertEqual(doc.review.display, doc.root)
            }
        }
        XCTAssertGreaterThan(made, 1000)
    }
}
