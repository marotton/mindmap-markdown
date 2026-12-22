# Changelog

What this fork changes compared with the original
[binhphuong-ab/mindmap-markdown](https://github.com/binhphuong-ab/mindmap-markdown).
For the original app's own history, see its
[releases](https://github.com/binhphuong-ab/mindmap-markdown/releases).

## Unreleased

Based on the original version 1.0.4.

### Added

- Files open only if the front matter says `type: mindmap`. Other files are refused with a
  message and are not changed.
- Maps holding content the app can't keep are refused, and the message names what was found:
  code blocks (fenced or indented), tables, comments, quotes, numbered lists, divider lines or paragraphs.
- Tests for opening and saving files. Run them with `swift test`.
- This changelog.

### Changed

- Task boxes (`[ ]` and `[x]`) are kept as written. The original removes them when it opens a
  file. They show as text on the map and can't be clicked yet.
- A group of branches that includes a task is saved as a bullet list, never as headings, so
  other Markdown apps still see the tasks.

### Upgrading from the original app

- Maps saved by version 1.0.1 or earlier have no front matter. Add this to the top of the file
  before opening it:

  ```yaml
  ---
  type: mindmap
  ---
  ```
