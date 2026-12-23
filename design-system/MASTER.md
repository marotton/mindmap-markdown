# Design system

The look of this app, chosen 2026-12-21. Read this before changing anything visual.

## Direction: Signal

Fast and precise. One flat color per branch, crisp type, smooth but exact curves, and no
decoration. The map is the interface; controls stay quiet around it.

**Avoid:** whiteboard-style sticky notes and toolbars, purple gradients, glow and glass
effects, fake paper, and the themes, stickers or icon style of other mind map apps.

## Themes are data

Each theme is one JSON file in `Sources/MindmapMarkdown/Themes`. Views never name a theme or
hold a map color, font, corner or line width of their own. Adding a theme means adding a file.

| Key | Meaning |
|---|---|
| `formatVersion` | Always `1` for now |
| `type` | Font family, size and weight for `root`, `branch` and `topic`. `system` and `monospaced` are the Apple fonts |
| `corners` | Corner radius for `root`, `branch` and `topic` |
| `lines` | Widths, and `shape`: `curve`, `even` (a curve that keeps its width) or `elbow`. `color`: `branch`, or `neutral` to draw them all in the palette's `line` color. Left out, it's `branch` |
| `rootStyle` | `filled`, `underline` or `text`. Left out, it's `filled` |
| `branchStyle` | `gradient`, `solid`, `text` or `underline` |
| `topicStyle` | `underline`, `plain` or `boxed` |
| `foldDots` | `true` puts a small circle where a topic's branches start. Clicking it folds them |
| `light`, `dark` | Colors. With both, the map follows the Mac's appearance. With one, it is fixed |

Rules every theme keeps:

- Layout measures the theme's own font, so text never overlaps.
- Selection, finished tasks, faded branches and the drop target stay recognizable.
- New themes need text contrast of at least 4.5 to 1. The five original themes predate this
  rule and are left as their author made them.

## Signal values

| | Light | Dark |
|---|---|---|
| Background | `#FAFAF8` | `#191A1F` |
| Text | `#1B1C21` | `#F1F1EE` |
| Muted text | `#5F616A` | `#A5A7B0` |
| Branches | `#1F4FD1` `#B93815` `#0B6F67` `#855600` `#8A2F74` | `#8CAEFF` `#FF9A78` `#5FD0C4` `#F3C04F` `#EB9ED6` |

Type is Avenir Next: center 20 bold, main branch 16 semibold, topic 14.5 medium.
Corners 10, 9 and 6. Lines 3.5 and 2.

## Behavior

- Fading takes 0.18 seconds and is off when Reduce Motion is on.
- Panels and menus use standard Mac controls, so they feel native in every theme.
- Every action has a keyboard route and appears in the command palette.
