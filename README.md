<div align="center">

# Mindmap Markdown

**Mind maps for your Mac, saved as simple text files.**

<img src="docs/images/editor.webp" alt="A mind map titled Trip to Japan with four colored branches, task checkboxes and tags. A panel on the left lists three thoughts to arrange." width="900">

Free, open source and offline. macOS 14 Sonoma or later.

[Install](#install) · [Shortcuts](#shortcuts) · [Themes](#themes) · [What's different from the original](CHANGELOG.md)

</div>

> [!NOTE]
> This is a fork of [binhphuong-ab/mindmap-markdown](https://github.com/binhphuong-ab/mindmap-markdown),
> which built the original app. The original treats any Markdown note as a map, and saving one
> removes things a map can't hold. This version refuses those files instead, and adds the
> features below.

## What it does

- **Maps are plain Markdown.** Open them in Obsidian, a text editor or anywhere else.
- **Dump first, arrange later.** Type thoughts in any order, then file each one with a click.
- **Capture from anywhere.** A shortcut adds a thought to your map without leaving the app you're in.
- **Five views.** Two-sided, right, top-down, outline and a Kanban board.
- **Map and outline side by side.** Work in either one, and the other follows.
- **Present.** Go through a map full screen, with your notes to yourself.
- **Links to a topic** that work from any app.
- **Tasks and tags.** Clickable checkboxes, progress on each branch, and filtering by `#tag`.
- **Every task in one list.** See what's left to do in all your maps, by due date, and check it off there.
- **Notes.** Keep longer text on any topic, out of the way until you want it.
- **Lines between topics.** Connect ideas on different branches, with words on the line if you like.
- **Links.** `[[Another map]]` on a topic opens that map with a click.
- **Saved filters.** Find topics by tag, task or words, and color them on every map.
- **Focus.** Fade everything except the branch you're working on.
- **Paste anything.** A list, an AI chat's answer or a Mermaid chart becomes topics.
- **Find and replace** in topics and notes.
- **Keyboard first.** Every command is in the command palette (**⌘K**).
- **Ten themes.** Five of them follow your Mac's light or dark appearance.
- **Safe with your other notes.** It only opens files marked as mind maps.
- **AI access, if you want it.** Let AI apps read and change your maps through MCP, with a checkbox for
  each thing they may do. Off until you turn it on.
- **Mermaid viewer.** See the charts in any note without changing it.
- **Import** OPML and FreeMind, and **export** PNG, PDF or OPML.

## Install

There's no download for this version, so you build it yourself. It takes a few minutes.

1. Open **Terminal** and install Apple's free developer tools, if you don't have them:

   ```bash
   xcode-select --install
   ```

2. Get the code, then build and install the app:

   ```bash
   git clone https://github.com/marotton/mindmap-markdown.git
   cd mindmap-markdown
   ./build.sh
   ```

3. Open **Mindmap Markdown** from your Applications folder.

**To update,** quit the app, then run `git pull && ./build.sh` in the same folder.

The original project offers a [ready-made download](https://github.com/binhphuong-ab/mindmap-markdown/releases/latest),
but it doesn't have the file protection or the other features described here. Both apps have the
same name, so installing one replaces the other.

## Your first map

1. **Empty your head.** A new map opens with the brain dump panel ready. Type a thought, press
   **Return**, and keep going.
2. **Name the map.** Click *Central Idea* in the middle, type a name and press **Return**.
3. **Add a branch.** Press **Tab**, type, and press **Return**. Press **Return** again to add
   another one beside it, or **Tab** to go a level deeper.
4. **File your thoughts.** Select a branch, then click a thought in the panel to add it there.
5. **Save** with **⌘S**.

## Shortcuts

### Editing

| To do this | Press |
|---|---|
| Add a topic under the selected one | **Tab** |
| Add a topic beside the selected one | **Return** |
| Rename the selected topic | Start typing, or press **F2** |
| Finish typing | **Return**, or **Tab** to also add a topic under it |
| Cancel typing | **Esc** |
| Delete a topic and everything under it | **Delete** |
| Move a topic up or down in its list | **⌘↑** or **⌘↓** |
| Make a task, or remove its checkbox | **⌘L** |
| Mark a task done or not done | **⌘Return** |
| Set or change a due date | **⇧⌘L**, or end the topic with `@friday` |
| Move topics to any branch or map by its name | **⇧⌘K** |
| Read or write the topic's note | **⇧⌘N** |
| Split a topic in two while renaming it | **⌥Return** at the split |
| Merge a topic with the next one | **⌘J** |
| Copy, cut or paste topics | **⌘C**, **⌘X** or **⌘V** |
| Paste "milk, eggs, bread" as three topics | **⇧⌘V** |
| Duplicate a topic | **⌘D** |
| Copy a link to a topic | **⌃⌘C** |
| Select several topics | **⇧↑** or **⇧↓**, or **⌘A** for all |
| Find | **⌘F**, then **⌘G** and **⇧⌘G** |
| Find and replace | **⌥⌘F** |
| Draw a line to another topic | **⌥⌘C**, then click the other topic |
| Undo or redo | **⌘Z** or **⇧⌘Z** |

### Brain dump

| To do this | Press |
|---|---|
| Show or hide the panel | **⌘B** |
| Add a thought | **⇧⌘D** |
| Add a thought from any app | **⌃⌥⌘Space** |
| Go back to the map from the panel's text box | **Esc** |
| Move the selected topic back to the panel | **⇧⌘I** |

### Getting around

| To do this | Press |
|---|---|
| Find any command, or a topic in any of your maps | **⌘K** |
| See the tasks to do in all your maps | **⌃⌘T** |
| Open the map a topic links to | **⌥⌘L** |
| Move between topics | **Arrow keys** |
| Fold or unfold a topic | **Space** |
| Show only 1, 2 or 3 levels | **⌥⌘1** to **⌥⌘3** |
| Show every level | **⌥⌘0** |
| Focus on the selected branch | **⇧⌘F** |
| Clear the selection | **Esc** |
| Two-sided view | **⌘1** |
| Right view | **⌘2** |
| Top-down view | **⌘3** |
| Outline view | **⌘4** |
| Board view | **⌘5** |
| Show or hide the outline beside the map | **⌥⌘O** |
| Move a card to the next column | **⌘←** or **⌘→** |
| Present the map | **⌥⌘P** |
| Zoom in or out | **⌘=** or **⌘-** |
| Actual size | **⌘0** |
| Zoom to fit | **⌘9** |

### Files and app

| To do this | Press |
|---|---|
| New map, open, save | **⌘N**, **⌘O**, **⌘S** |
| Import OPML or FreeMind | **⇧⌘O** |
| Print | **⌘P** |
| View the Mermaid charts in a note | **⇧⌘M** |
| Settings | **⌘,** |

### Mouse and trackpad

| To do this | Do this |
|---|---|
| Rename a topic | Double-click it |
| Select several topics | **⌘**-click each one, or **⇧**-click for everything in between |
| Move a topic to another branch | Drag it onto the new parent |
| Complete a task | Click its checkbox |
| Make a task, mark it done, set a due date, rename, add a note, move or delete | Right-click the topic |
| Open a linked map | Click the arrow icon on the topic |
| Open a note | Click the lines icon on the topic, or rest the mouse on it to read |
| Fold or unfold | Click the small bubble at the end of the topic |
| File a thought | Click it in the panel, or drag it onto a topic |
| Delete a thought | Right-click it in the panel |
| Zoom | Pinch |

## Themes

Change the theme in **Settings** (**⌘,**) or from the palette button in the top bar.

**Signal**, **Hairline**, **Console**, **Classic** and **Minimal** change the type, lines and shapes as well as the colors.
They follow your Mac's light or dark appearance, or you can pick one in Settings.

| | Light | Dark |
|---|---|---|
| **Signal**<br>The default. One flat color per branch. | <img src="docs/images/theme-signal-light.webp" alt="Signal theme in light mode, with solid colored branches and smooth curves" width="380"> | <img src="docs/images/theme-signal-dark.webp" alt="Signal theme in dark mode, with pastel branches on near-black" width="380"> |
| **Hairline**<br>Thin lines, no branch boxes, one red. | <img src="docs/images/theme-hairline-light.webp" alt="Hairline theme in light mode, with thin right-angle red lines on white" width="380"> | <img src="docs/images/theme-hairline-dark.webp" alt="Hairline theme in dark mode, with thin right-angle red lines on black" width="380"> |
| **Console**<br>Monospaced type and square connectors. | <img src="docs/images/theme-console-light.webp" alt="Console theme in light mode, with monospaced text in outlined boxes" width="380"> | <img src="docs/images/theme-console-dark.webp" alt="Console theme in dark mode, with monospaced text in outlined boxes" width="380"> |
| **Classic**<br>Plain text on colored underlines. | <img src="docs/images/theme-classic-light.webp" alt="Classic theme in light mode, with every topic on a colored underline and small circles where branches open" width="380"> | <img src="docs/images/theme-classic-dark.webp" alt="Classic theme in dark mode, with every topic on a bright underline" width="380"> |
| **Minimal**<br>Just words and thin gray lines. | <img src="docs/images/theme-minimal-light.webp" alt="Minimal theme in light mode, with plain text and thin gray curves on white" width="380"> | <img src="docs/images/theme-minimal-dark.webp" alt="Minimal theme in dark mode, with plain text and thin gray curves on dark gray" width="380"> |

In Classic and Minimal, click the small circle on a topic to fold it.

The five themes from the original app each have one fixed look:

| | |
|---|---|
| <img src="docs/images/theme-aurora.webp" alt="Aurora theme: a purple center with bright branches on pale blue" width="430"><br>**Aurora**: bright and colorful | <img src="docs/images/theme-midnight.webp" alt="Midnight theme: glowing branches on dark blue" width="430"><br>**Midnight**: always dark |
| <img src="docs/images/theme-paper.webp" alt="Paper theme: muted branches on warm cream" width="430"><br>**Paper**: warm and muted | <img src="docs/images/theme-ocean.webp" alt="Ocean theme: blue and green branches on pale blue" width="430"><br>**Ocean**: blues and greens |
| <img src="docs/images/theme-blossom.webp" alt="Blossom theme: pink and coral branches on soft pink" width="430"><br>**Blossom**: pinks and corals | |

A theme is one JSON file, so you can add your own without writing code. Put it in
`Sources/MindmapMarkdown/Themes` and rebuild. The format is in the
[design notes](design-system/MASTER.md).

## Features in more detail

**Brain dump.** Thoughts you haven't filed are saved in the map under `## Inbox`. The panel opens
by itself when a map has some waiting. A main branch named "Inbox" that has topics under it shows
in the panel, not on the map.

**Capture from anywhere.** Press **⌃⌥⌘Space** in any app, type a thought and press **Return**. It goes
to the brain dump of one map, which you choose the first time. The app has to be running, but it
doesn't come to the front. Change the shortcut or the map in Settings.

**Views.** Every view shows the same map, so you can switch at any time. This is top-down:

<img src="docs/images/view-top-down.webp" alt="The same map in the top-down view, with each branch as a column of topics" width="760">

**Board.** Main branches are columns, the topics under them are cards, and what's under those is
listed on the card. Drag a card to another column or place, or drag a column by its heading. It's the
same map, so moving a card moves the topic everywhere.

<img src="docs/images/view-board.webp" alt="A map shown as a board with three columns, To do, Doing and Done, and cards with checkboxes" width="760">

**Outline beside the map.** **⌥⌘O** shows the outline on the right, next to any other view. Select, type,
drag or fold on either side and the other one follows. The arrow keys and zoom are for the side you
clicked last. Drag the line between them to change the width.

**Present.** **⌥⌘P** shows the whole map, then each branch, full screen. Use the arrow keys, the space
bar or a click to go on, and **Esc** to stop. Notes are for you: with a second display they're
shown there, with the time and what comes next, and **N** shows them on the slide. **Map ▸ Present Selected
Branch** starts from one branch.

**Links to a topic.** **⌃⌘C** copies a link that opens this map at that topic, from Reminders, a note
or an email. **Copy Obsidian Link to Topic** makes one for your notes, such as `[[Trip#^link-ab12cd|Museum]]`.
The first link adds a short ID to the topic in the file, so the link keeps working when you rename or
move the topic. If you move the file itself, the link finds it only while it's in **File ▸ Open Recent**.

**Tasks.** A branch with tasks under it shows how many are done, such as 2/4.

**Due dates.** End a topic with `@` and a day, such as `Pay rent @friday`, `@dec 31` or `@in 2 weeks`, and it
becomes a task due that day. **⇧⌘L** or a right-click sets, changes or removes the date, and so does clicking it on
the map. Overdue tasks are marked. The file has the date as `📅 2026-12-31`, which the Tasks plugin for Obsidian
reads too.

**Tasks in all maps.** **⌃⌘T** opens a window with every task to do in the maps in the same vault or folder. Those
with a due date come first: overdue, today, the next 7 days and later. The others are listed by map. Click a checkbox,
or press **⌘Return**, to mark a task done, even if its map is closed. It stays in the list until you come back to the window,
in case you change your mind. Click a task, or press **Return**, to open its map there. Type to look for words, a `#tag`,
a map's name or a date. Open maps count as they are on screen, and files that iCloud hasn't downloaded are left out.

**Notes.** A note is saved as ordinary paragraphs under its topic, so other Markdown apps show it
too. If a line in a note would mean something else in Markdown, such as `- like this`, the app saves
it with a backslash in front so it stays part of the note.

**Links.** Type `[[name]]` in a topic, or `[[name|other words]]` to show something else. The app looks
next to the current map first, then through the rest of your Obsidian vault, or the map's folder if
it isn't in a vault. If there's no such map it offers to create one. `[[folder/name]]` works too. A link to an ordinary note
opens it in Obsidian or shows it in the Finder.

**Several topics at once.** With more than one selected, you can move, delete, copy or duplicate
them, or make them tasks and mark them done.

**Copy and paste.** Pasting adds topics under the selected one. Lists, headings, checkboxes and
indented lines keep their levels, and other text becomes notes, so an AI chat's answer can go
straight onto the map. A Mermaid mind map or flowchart becomes topics and lines. Copied topics paste
into other apps as a Markdown list. The Map menu also copies the whole map as Markdown or Mermaid.

**Paste as List.** **⇧⌘V** makes a topic of each thing in a list on one line. It splits at tabs, or else at
semicolons, or else at commas, but not inside brackets or quotes, or in a number such as 1,000.

**Find and replace.** Looks in topics and notes. Words inside a `[[link]]` are found but not
replaced, because that would change where the link goes.

**Move to…** **⇧⌘K** moves the selected topics to another branch, or to another map in the same vault or folder. Type
part of its name and press **Return**. Moving to another map adds the topics there first, and removes them here only if
that worked. Undo brings them back here, but leaves the ones in the other map. Lines to topics that stay behind are removed,
and topics that were private stay private.

**Move a branch to its own map.** Select it and choose **Map ▸ Move Branch to New Map…**. The branch
goes into a new file, and the topic left behind links to it. Undo brings the branch back, but leaves
the new file.

**Lines between topics.** Press **⌥⌘C** and click another topic. The Map menu can put words on a
line or remove it. A line is saved as an Obsidian block link: the topic it points to ends in an ID
such as `^k3f9ab`, and the one it starts from ends in `[[#^k3f9ab]]`. The app hides both. In
Obsidian the link works when it points to a bullet, but not to a heading.

**Search.** **⌘K** also looks at topics and notes in your other maps, in the same vault or folder.
Files that iCloud hasn't downloaded are left out.

**Tags and filters.** Type `#tag` in any topic, then choose it from the filter button. **New Filter…**
there combines tags, tasks and words, such as tasks to do tagged `#buy`. One saved filter does three
things: it fades or hides everything else, selects what it finds so you can change it all together,
and gives matching topics a color on every map. A key in the corner shows what the colors mean. Filters
are kept in the app, so your files don't change.

**Folding.** Folding changes only the view, so a map always opens with everything showing.

**Top bar.** It hides after three seconds. Move the mouse to the top of the window to bring it
back, or choose **View ▸ Always Show Top Bar** to keep it there. The map then starts below it.

**Mermaid charts.** **File ▸ View Mermaid Charts…** draws every ` ```mermaid ` chart in a note, or a
`.mmd` or `.mermaid` file. The file is only read, and the charts can't use the network.

**Import.** **File ▸ Import OPML or FreeMind…** makes a new map from the file, with its notes and tasks.
Colors, icons and pictures aren't brought over.

**Export.** Use the share button. OPML opens in most outliners and mind map apps.

**Print.** **⌘P** prints the map as you see it, on one page, in light colors.

**Version history.** **Map ▸ Version History…** shows the versions your Mac has kept, with a preview
and what has changed since. Restoring one brings back its topics and notes, keeps the lines at the
top of the file as they are now, and can be undone. Versions stay on the Mac that made them.

## AI access

Any AI app that supports [MCP](https://modelcontextprotocol.io) can use your maps: Claude, ChatGPT's
Codex, LM Studio, Cursor and others.

1. Turn on **Settings ▸ AI Access**, and choose the folder of maps to share.
2. Connect your AI app:
   - **Claude Desktop:** click **Connect**, then quit and reopen Claude.
   - **Claude Code or Codex:** click **Copy Command** and paste it in Terminal. **Install Skill** also
     teaches Claude Code what makes a good map.
   - **Anything else:** click **Copy Settings** and add that to the app's MCP settings.

| Checkbox | Tools it allows | At first |
|---|---|---|
| Read and search maps | `list_maps`, `read_map`, `search_maps`, `get_view`, `get_image`, `get_link`, `get_decisions` | On |
| Open maps and change the view | `open_map` | On |
| Create maps | `create_map` | On |
| Add topics | `add_topics`, `capture` | On |
| Edit and move topics | `edit_topic`, `move_topic`, `connect_topics` | On |
| Delete topics | `delete_topics` | Off |
| Move maps to the Trash | `trash_map` | Off |

`change_map` makes several changes at once, all or none, using whichever of adding, editing and
deleting you allow. `withdraw_changes` takes back changes you haven't decided on.

**Ready-made requests.** AI apps that support MCP prompts list these: sort my brain dump, ask me
questions, find gaps, turn into a plan, challenge this, weekly review and make a map of this. In
Claude Code they're commands, such as `/mcp__mindmap__sort_inbox`. You can also type `@` there to
pick a map.

- **Only what you share.** AI apps can use maps in the shared folder and maps you have open. Files
  that aren't marked as maps can't be reached.
- **You keep or discard each change.** Changes to topics wait on the map with a dashed outline, and
  topics to be deleted are crossed out. A bar at the bottom goes through them: **⌥⌘↩** keeps one and
  **⌥⌘⌫** discards it. Nothing is saved until you keep it, and closing the map discards the rest. If
  you edit a suggested topic, that keeps it. Click the count, such as "1 of 4", for a list of
  everything that's waiting, grouped by request. A closed map opens when there's something to decide. If
  opening maps is turned off, closed maps can't be changed.
- **Ask me first** covers creating maps and moving them to the Trash. It can be always, before
  deleting (the usual setting), or never. If you turn off keeping and discarding in Settings, it
  covers changes to topics too, and they're made right away. If you
  don't answer in 50 seconds, the answer is no.
- **The AI app hears what you decided.** Choose **More ▸ Discard and Say Why…** to tell it the reason.
- **Private topics stay private.** Tag a topic `#private` and AI apps can't see it or anything under
  it. To hide a whole map, tag its center or add `ai: false` to the lines at the top of the file.
- **Your own instructions.** Type them in Settings and every AI app gets them when it connects.
- **Filters work for AI apps too.** Ask for what's in one of your saved filters by its name.
- **You can see it later.** Version History says which AI app changed a version.
- **You can undo it.** Anything you keep is one undo step.
- **Nothing is overwritten by accident.** A change is refused if the map is different from what the
  AI app last read.
- Unless it runs entirely on your Mac, an AI app sends what it reads to the company behind it.

The app doesn't have to be open. It opens in the background when an AI app first uses a map, not when the AI app starts.

The same tools work as a command, for scripts and for AI apps that prefer one:

```bash
cd "/Applications/Mindmap Markdown.app/Contents/MacOS"
./mindmap-mcp tools
./mindmap-mcp call read_map '{"map": "Trip to Japan"}'
```

## The file format

A map is a Markdown file made of headings and bullets, with `type: mindmap` at the top:

```markdown
---
created: 2026-11-24
modified: 2026-11-24
type: mindmap
---

# Trip to Japan

## Before you go

- [x] Renew passport
- [ ] Rail pass #buy

## Tokyo

- Shibuya crossing

  Go at dusk. This paragraph is a note.

  - The view from above
```

- The `#` heading is the center, `##` headings are main branches, and bullets go under them.
- A paragraph right below a topic, before anything under it, is that topic's note. Leave a blank
  line above it, and indent it to match when the topic is a bullet.
- You can write a map by hand or have a script do it.
- Other lines you add at the top, such as `tags`, are kept.

**Files it won't open.** Saving rewrites the whole file from the map, so the app refuses a file
that isn't marked `type: mindmap`. It also refuses one with content a map can't hold: code blocks,
tables, comments, HTML, quotes, numbered lists, divider lines, or text that comes after a list. The
message says what it found, and the file isn't changed. You can turn these checks off in Settings, but then saving an
ordinary note can remove parts of it.

## Questions

**Where are my maps saved?**
Wherever you choose. They're ordinary `.md` files, so iCloud Drive, Dropbox or an Obsidian vault
all work.

**Is anything uploaded?**
The app doesn't use the network. If you turn on AI access, the AI app you connect may send what it
reads to the company behind it.

**Can I open an existing note as a map?**
Yes, if it holds only headings, bullets and paragraphs that can be notes. Add `type: mindmap` to the block at the top first.

**Why did my file get renamed?**
By default the file is named after the center of the map. If other notes link to your maps, turn
off **Settings ▸ Rename the file when the central topic changes**.

**Does it run on Intel Macs?**
It should build on one, but this version has only been tested on Apple silicon.

## For developers

```bash
./build.sh               # build and install to /Applications
./build.sh --no-install  # build "Mindmap Markdown.app" in this folder
swift test               # run the tests (needs Xcode)
```

<details>
<summary>How maps are saved</summary>

- `created` is kept from the file, `modified` is the day of the save, and `type` is always `mindmap`.
- Main branches are `##` headings and their sub-branches `###`, but only in a group where at least
  one topic has others under it. A group with a task, or with only single topics, is a bullet list.
- Everything deeper is a nested list with two-space indents. There's no limit on depth.
- `*` and `+` bullets are read and saved as `-`.
- [Markmap](https://markmap.js.org) can open these files, and its `<!-- markmap: fold -->` marks
  are read but not saved.

</details>

<details>
<summary>Code layout</summary>

| File | What it does |
|---|---|
| `MindNode.swift` | The map as a tree, and edits to it |
| `Topic.swift` | Tasks, tags, progress, focus and inbox, read from topic titles |
| `MarkdownCodec.swift` | Converts between Markdown and the tree |
| `MapFileCheck.swift` | Decides whether a file is safe to open |
| `MindMapDocument.swift` | Opening, saving and undo |
| `Theme.swift`, `Themes/` | Loads themes, one JSON file each |
| `MindLayout.swift` | Measures text and places topics for every view |
| `MapCanvas.swift` | Draws the map |
| `ContentView.swift` | The editor: selection, keyboard, zoom, drag and toolbar |
| `MapCommand.swift` | One command list for the Map menu, shortcuts and palette |
| `InboxPanel.swift` | The brain dump panel |
| `NotePanel.swift`, `NoteText.swift` | The note panel, and how notes are saved |
| `EditorField.swift`, `CommandField.swift` | Text fields that hand special keys to the app |
| `Preferences.swift` | The Settings window and its General tab |
| `Exporter.swift` | PNG, PDF, OPML and printing |
| `MapLink.swift`, `MapOpener.swift` | `[[links]]`, and opening other maps |
| `OutlineText.swift`, `TopicClipboard.swift` | Turns pasted lists and Mermaid into topics, and copies them |
| `TextFinder.swift` | Find and replace |
| `Connection.swift`, `BranchMover.swift` | Lines between topics, and moving topics to a new or another map |
| `DueDate.swift`, `OpenTasks.swift` | Due dates, and the window with the tasks in all maps |
| `MapEdit.swift`, `ReviewBar.swift` | Changes from AI apps that wait for you to keep or discard them |
| `MapLibrary.swift` | Finds and searches the other maps |
| `MapImporter.swift` | Reads OPML and FreeMind |
| `Capture.swift` | Adding a thought from any app |
| `MapStore.swift`, `OpenMaps.swift` | Safe changes to closed and open maps from outside the editor |
| `AIAccess.swift`, `AITools.swift` | What AI apps may do, and the tools they get |
| `TopicFilter.swift`, `SavedFilter.swift` | Finds topics by words, tags and tasks, and the saved filters |
| `ReviewLog.swift` | What you decided about AI changes, for AI apps and Version History |
| `AIPrompts.swift`, `AISetup.swift`, `Skill/` | Ready-made requests, connecting AI apps, and the skill |
| `MCPSession.swift`, `AIServer.swift` | The MCP protocol, the private socket, the permission box and the settings |
| `Sources/mindmap-mcp/` | The small program AI apps start. It passes messages to the app |
| `Presentation.swift` | Presenting a map, and the speaker notes |
| `TopicLink.swift` | Links that open a map at a topic |
| `VersionHistory.swift` | Browsing and restoring earlier versions |
| `MermaidCharts.swift`, `MermaidViewer.swift` | Finds charts in a note and draws them |
| `Mermaid/` | Mermaid 13.0.0, unmodified from npm, with its license |
| `FileNameSync.swift` | Keeps the file name equal to the center of the map |
| `ChromeAutoHider.swift` | Hides and shows the top bar |
| `MindmapMarkdownApp.swift` | App startup, menus and windows |
| `LaunchUntitledGuard.swift` | Stops an empty window from flashing at launch |

View state lives in `EditorUIState` instead of `@State`, because the macOS 27 SDK's `@State` needs
the full Xcode to build.

</details>

## Credits and license

The original app is by [binhphuong-ab](https://github.com/binhphuong-ab). Charts are drawn by
[Mermaid](https://github.com/mermaid-js/mermaid).

[MIT License](LICENSE). Mermaid has [its own MIT license](Sources/MindmapMarkdown/Mermaid/LICENSE).
