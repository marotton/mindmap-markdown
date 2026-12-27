# Changelog

What this fork changes compared with the original
[binhphuong-ab/mindmap-markdown](https://github.com/binhphuong-ab/mindmap-markdown).
For the original app's own history, see its
[releases](https://github.com/binhphuong-ab/mindmap-markdown/releases).

## 1.1.3 (2026-12-26)

### Added

- **View ▸ Always Show Top Bar** keeps the top bar from hiding, and the map then starts below it. It's the same setting
  as the one in **Settings** and the palette button's menu, which now have this name too.

## 1.1.2 (2026-12-25)

### Fixed

- The app no longer opens each time an AI app starts. It opens when the AI app first uses a map. Until then the
  helper answers for it, from a private file that's updated with your settings and removed when AI access is turned off.
  After installing this version, open the app once so it can save that file.

## 1.1.1 (2026-12-23)

### Added

- **Due dates** (⇧⌘L), or end a topic with `@friday`, `@dec 31` or `@in 2 weeks`. They're shown on the map, and overdue
  tasks are marked. Saved as `📅 2026-12-31`, which the Tasks plugin for Obsidian reads too. AI apps can read and set them.
- **Tasks in all maps** (⌃⌘T) lists tasks with a due date first, by day. Tasks can be marked done there, also in maps
  that are closed.
- **Move to…** (⇧⌘K) moves topics to any branch or map by its name.
- Two more themes that follow the Mac's light or dark appearance: **Classic**, with plain text on
  colored underlines, and **Minimal**, with only words and thin gray lines. Both have a small circle
  where a topic's branches start, and clicking it folds them.
- Theme files can leave out the center's box, underline main branches, use one color for all lines and
  keep thin curves the same width.

### Fixed

- Text that wraps no longer loses its last line in themes that use the Mac's own font.

## 1.1.0 (2026-12-22)

Based on the original version 1.0.4.

### Added

- Files open only if the front matter says `type: mindmap`. Other files are refused with a
  message and are not changed.
- Maps holding content the app can't keep are refused, and the message names what was found:
  code blocks (fenced or indented), tables, comments, quotes, numbered lists, divider lines, HTML, or text that comes after a list. Paragraphs that directly
  follow a topic open as its note.
- Three themes that change how the map is drawn, not only its colors: **Signal** (the new
  default), **Hairline** and **Console**. Each follows the Mac's light or dark appearance.
- Themes are JSON files in `Sources/MindmapMarkdown/Themes`, so new ones need no code. The
  original five themes are still there and look the same.
- **Brain dump panel** (⌘B). Type thoughts in any order, then click one to file it under the
  selected topic, or drag it onto the map. New maps start here. Unfiled thoughts are saved under
  `## Inbox`; a main branch with that name shows in the panel instead of on the map.
- **Top-down and outline views**, next to the two-sided and right views (⌘1 to ⌘4).
- **Board view** (⌘5). Main branches are columns and their topics are cards you can drag.
- **Outline beside the map** (⌥⌘O), next to any other view, with the same selection on both sides.
- **Present** a map or branch full screen (⌥⌘P), with notes as speaker notes.
- **Links to a topic** (⌃⌘C) that open the map there from any app, and `[[map#^id]]` links that do too.
- **Focus** (⇧⌘F) fades everything outside the selected branch.
- **Tasks** have a checkbox you can click, and branches show progress such as 2/5. ⌘L turns a
  topic into a task and ⌘Return completes it.
- **Tasks in all maps** (⌃⌘T): a window with every task to do in the same vault or folder. Click one to
  open its map there.
- **Right-click menu** on topics: make a task, mark it done, rename, add a note or delete.
- **Tags**: `#tag` in a topic is recognized, and the filter menu shows only matching topics.
- **Saved filters** by tag, task and words. A filter can fade or hide everything else, select what it
  finds, and color it on every map.
- **Command palette** (⌘K) runs any command and jumps to any topic. The same commands are in the
  new Map menu.
- **Mermaid viewer** (⇧⌘M, or **File ▸ View Mermaid Charts…**). Shows every chart in a note, or a
  `.mmd` or `.mermaid` file, in its own window. The file is only read, and charts can't run
  scripts or use the network. Uses [Mermaid](https://mermaid.js.org) 13.0.0 (MIT), included in the app.
- **Notes** on any topic (⇧⌘N), in a panel on the right. They're saved as paragraphs under the topic.
- **Split and merge** topics: ⌥Return while renaming, and ⌘J to join a topic with the next one.
- **Fold to a level** (⌥⌘1 to ⌥⌘3), and ⌥⌘0 to show everything.
- **Links between maps.** `[[name]]` on a topic opens that map, or offers to create it (⌥⌘L).
- **Search in all your maps.** ⌘K also finds topics and notes in the other maps in the same vault
  or folder.
- **Import** from OPML and FreeMind (⇧⌘O).
- **Capture from anywhere** (⌃⌥⌘Space). Adds a thought to the brain dump of a map you choose, without
  leaving the app you're in. The shortcut can be changed or turned off in Settings.
- **Print** (⌘P), on one page.
- **Version history**, with previews. Restoring a version can be undone.
- **Lines between topics** (⌥⌘C), with optional words. Saved as Obsidian block links.
- **Copy, cut, paste and duplicate** topics. A pasted list, AI chat answer, Mermaid mind map or
  flowchart becomes topics, and copied topics paste elsewhere as a Markdown list.
- **Paste as List** (⇧⌘V) turns "milk, eggs, bread" into three topics.
- **Select several topics** with ⌘-click, ⇧-click or ⇧ and the arrow keys, and change them together.
- **Find and replace** (⌘F and ⌥⌘F) in topics and notes.
- **Move a branch to its own map**, leaving a link behind.
- **Keep or discard AI changes.** What an AI app changes waits on the map until you decide.
- **AI access** through MCP, off until you turn it on. AI apps can read, search, open, create and
  change maps, with a checkbox for each. Deleting is off at first, and asks you when it's on.
  Works with the 2026-07-28 version of MCP and older ones, and as a command.
- **AI apps can do more:** several changes in one request, search by tag, task and date, see a picture
  of a map, add loose thoughts, and hear which changes you kept or discarded and why. They also get
  ready-made requests, and maps to pick with `@`.
- **More ways to decide on AI changes:** a list grouped by request, keeping or discarding a whole
  request, the AI app's reason for each change, and a reason back. Version History names the AI app.
- **Private topics.** AI apps can't see topics tagged `#private`, or maps with `ai: false` at the top.
- **One-click setup** for Claude Desktop, a skill for Claude Code, and your own instructions for AI apps.
- **PDF and OPML export**, next to PNG. OPML includes the inbox.
- **Settings** (⌘,) for the theme, light or dark, the view, the file protections above and the
  existing window options. The protections are on unless you turn them off.
- Tests for opening and saving files. Run them with `swift test`.
- This changelog, and a README rewritten for this version with pictures of all eight themes.

### Changed

- The default theme is Signal instead of Aurora. A theme you already picked stays.
- Task boxes (`[ ]` and `[x]`) are kept as written. The original removes them when it opens a
  file.
- A group of branches that includes a task is saved as a bullet list, never as headings, so
  other Markdown apps still see the tasks.

### Fixed

- The Mermaid viewer no longer shows an example inside an indented code block as a chart.
- The brain dump panel's text box is no longer hidden when the tab bar is showing. The top bar
  also stays visible while the mouse is over the tabs.
- Titles with unusual line breaks, such as text pasted from Word, no longer make a map that can't be
  opened again. Files with Windows line endings keep their paragraphs.
- Files with more than one title, or a list above the title, are refused instead of rearranged.
- Changes to a map without a window, from capture or AI apps, are kept in Version History and use the
  file's own name and creation date.
- Cancelling a new topic under one an AI app suggested no longer removes the suggestion, and a suggested
  thought is shown in its panel, so the keyboard keeps working.
- **Privacy with AI apps:** `ai: false` works with a comment after it, a branch moved out of a private
  place stays private, words on a line to a private topic are left out, and private maps aren't named.
- AI apps get an answer if the app closes during a request, are recognized after reconnecting, and can
  see what you decided after a map is renamed.
- Files ending in `.markdown` work in links, search and the task list, and with AI apps.
- Selecting a topic that's out of view, with the arrow keys or from search, scrolls to it.

### Upgrading from the original app

- Maps saved by version 1.0.1 or earlier have no front matter. Add this to the top of the file
  before opening it:

  ```yaml
  ---
  type: mindmap
  ---
  ```
