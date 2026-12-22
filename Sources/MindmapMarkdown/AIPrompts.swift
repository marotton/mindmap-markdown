import Foundation

/// Ready-made requests that AI apps offer by name, such as /mcp__mindmap__sort_inbox in Claude Code.
struct AIPrompt {
    let name, title, description: String
    var takesTopic = false
    /// What to ask for. `place` says which map or branch it's about.
    let text: (_ place: String) -> String

    var definition: JSON {
        var arguments: [JSON] = [["name": "map", "description": "Name of the map. Leave out for the one in front.", "required": false]]
        if takesTopic { arguments.append(["name": "topic", "description": "Words of the topic to work on. Leave out for the selected one.", "required": false]) }
        return ["name": name, "title": title, "description": description, "arguments": arguments]
    }

    func message(_ arguments: JSON) -> String {
        func value(_ key: String) -> String? {
            (arguments[key] as? String).map { $0.filter { !$0.isNewline }.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        let map = value("map").map { "the mind map “\($0)”" } ?? "the mind map I have in front (get_view says which)"
        guard takesTopic else { return text(map) }
        return text((value("topic").map { "the topic “\($0)”" } ?? "the topic I have selected (get_view says which; if none is, use the whole map)") + " in " + map)
    }

    static let all = [
        AIPrompt(name: "sort_inbox", title: "Sort my brain dump", description: "Files the unsorted thoughts in a map under the branches they fit.") { place in
            """
            Sort the brain dump of \(place). Read the whole map first. Unsorted thoughts are under the branch called Inbox. Move each one under \
            the branch it fits best, with one change_map call. Make a new main branch only when three or more thoughts share a subject that has \
            none. Leave a thought in the Inbox if you can't tell where it goes, and list those for me. Keep my words as they are.
            """
        },
        AIPrompt(name: "ask_questions", title: "Ask me questions", description: "Adds questions to think about instead of answers.", takesTopic: true) { place in
            """
            Help me think about \(place). Read it, then add three to five short questions under it that I haven't answered yet, each ending in a \
            question mark. Ask about what's assumed, missing or undecided. Don't answer them.
            """
        },
        AIPrompt(name: "find_gaps", title: "Find gaps", description: "Looks for what's missing, doubled or contradictory in a map.") { place in
            """
            Check \(place) as a careful reader would. Read all of it. Look for what's missing, topics that say the same thing, topics that \
            contradict each other, and topics on the wrong branch. Tell me what you find in order of importance, naming the topics. Then \
            suggest at most seven changes with one change_map call, and give the reason for them. If the map is fine, say so and change nothing.
            """
        },
        AIPrompt(name: "make_plan", title: "Turn into a plan", description: "Turns a branch into tasks in the order to do them.", takesTopic: true) { place in
            """
            Turn \(place) into a plan I can follow. Read it, then add the steps under it as tasks (done: false), in the order to do them. Start \
            each with a verb and make it small enough for one sitting. Use what's already there, and don't invent facts, names or dates: where \
            something has to be decided first, make that a step.
            """
        },
        AIPrompt(name: "challenge", title: "Challenge this", description: "Adds the strongest arguments against an idea.", takesTopic: true) { place in
            """
            Argue against \(place). Read it and what's around it. Add up to four of the strongest objections or risks under it, each in a few \
            words with the explanation in its note. Leave out weak ones.
            """
        },
        AIPrompt(name: "review_week", title: "Weekly review", description: "Goes through open tasks and loose thoughts in all your maps.") { place in
            """
            Do a weekly review of my mind maps, starting with \(place). Use list_maps with changed_since for the last seven days, and search_maps \
            with task "open" for what's still to do. Tell me briefly: what changed, what's still open in each map, which maps have unsorted \
            thoughts, and what looks stuck. Don't change anything.
            """
        },
        AIPrompt(name: "to_map", title: "Make a map of this", description: "Turns what we've talked about, or text you give, into a new map.") { _ in
            """
            Make a new mind map from this conversation, or from the text I give next. Use create_map. Four to seven main branches, at most three \
            levels below them, and titles of up to about six words. Put explanations in notes. Where something comes from a source, put \
            its link in the topic's note. Make things to do into tasks.
            """
        },
    ]
}
