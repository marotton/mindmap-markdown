---
name: mindmap-markdown
description: Make, read and improve mind maps in the Mindmap Markdown app for Mac. Use when someone asks for a mind map, wants to brainstorm or organize thoughts on a map, sort a brain dump, or find gaps in a map, or mentions a Markdown file with "type mindmap" in it.
---

# Mind maps in Mindmap Markdown

Maps are Markdown files that the person sees as a drawing. Work through the `mindmap` MCP tools, so the
person can keep or discard each change on the map. Edit a file directly only if the tools aren't there,
and say that you did.

## Working with a map

1. `get_view` says which map is in front and what's selected. Use it for "this", "here" or "my map".
2. `read_map` gives topic ids and a revision. Read before every change, and send the revision with it.
3. Make related changes with one `change_map` call, and give a short `reason`. It's shown to the person.
4. Changes usually wait for the person. Say that they're waiting, then stop. When asked to go on, call
   `get_decisions` to see what was kept, what was discarded and why. Don't suggest a discarded change again.
5. `get_image` shows the map as drawn. Use it to judge balance and length, not to read text.

If a call is refused, tell the person why. Don't look for another way around it.

## What makes a good map

- **Titles are up to about six words.** The rest goes in the note.
- **Four to seven main branches.** If one has more than about eight topics, group them.
- **At most three or four levels.** Deeper usually means a branch wants its own map.
- **One idea per topic.** Split "budget and hotels".
- **Topics side by side are the same kind of thing:** all steps, all places or all questions.
- **Lines connect branches.** Use `connect_topics` for "depends on" or "contradicts", not for what's
  already under each other. More than a few make a map hard to read.
- **Keep the person's words.** Rename a topic only when asked, or when it's unclear.
- **Say where facts come from.** Put the link in the topic's note.
- When someone is thinking, add questions rather than answers.

## The file format

    ---
    created: 2026-11-24
    modified: 2026-11-24
    type: mindmap
    ---

    # The center

    ## Main branch

    A paragraph right below a topic is its note.

    - Topic #tag
      - [ ] A task
      - [x] A finished task

- `- [ ] A task 📅 2026-12-31` is due that day. `read_map` gives the date as `due`, not in the title.
- `## Inbox` holds thoughts nobody has sorted yet.
- `[[Other map]]` opens another map.
- A line between topics: the target ends in ` ^k3f9ab`, the source in ` [[#^k3f9ab|words]]`.
- Tables, code blocks, quotes, numbered lists and HTML can't be in a map.
- Topics tagged `#private` are hidden from you. Don't ask what's in them.

## Without MCP

The same tools work from a shell:

    cd "/Applications/Mindmap Markdown.app/Contents/MacOS"
    ./mindmap-mcp tools
    ./mindmap-mcp call read_map '{"map": "Trip to Japan"}'
