# TUI

Jackal's terminal UI is a differential renderer over a small planting of regions:
a two-row header, the transcript, and the prompt with its popups. Everything
below is what a user sees; `app/tui/` is the driver, `app/ui/` the framework.

## Chrome

```text
● jackal • <model>                                                          ~/proj
3 skills                                          / help • @ files • ctrl+c interrupts
```

- Row 1: the brand dot and the model. While a turn is streaming the dot becomes
  Pi's braille loader (`⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏`, one frame per 80 ms) and row 2 grows a loader
  chip — `⠹ working 12s • 3 skills` — accent glyph, muted label.
- Left of the header row 2: the skill count. There is no mode badge: jackal has
  a single mode, full access, so tools run without prompting. Interrupt with
  `ctrl+c` (or `esc` to cancel the active turn). `esc` never exits; quit with
  `/exit`, `ctrl+d` on an empty prompt, or `ctrl+c` while idle.
- Right: the cwd shortened to its last two segments (`/home/u/p` → `u/p`,
  `$HOME` → `~`), then the key hints.
- While the transcript is scrolled away from the tail, the hints are replaced by
  `↑ N • ↓ M • ctrl+end follows • shift+↑↓ lines`.

Glyphs follow Pi's vocabulary: the loader frames, `● ○ ◉` status dots, `›` for
the prompt and input cursors, `→` for the selected row, `↳` for result lines and
hints, `✓` for enabled multi-select rows, `•` between header fields, `─ │ ┌ ┐ └ ┘`
for window frames, and `…` for truncation.
- An empty transcript shows a welcome block instead: brand line, one-sentence
  intro, key hints, and `/help` `/skills` `/mcp` `/model` shortcuts.

## Transcript

Roles are shown with colour, not with an ASCII gutter:

| Role | Colour | Shape |
|------|--------|-------|
| user | light blue `109` | the message text, no gutter glyph |
| assistant | terminal default | text, markdown-rendered |
| tool call | amber `179` | `● name` + dim indented args |
| tool result | grey `245`, dim | `  ↳ summary` (or `  ↳ (empty)`) |
| skill load | magenta `141`, bold | `● skill NAME — description` + dim `SKILL.md` path |

The palette lives in `app/tui/theme.jac` (`THEME_*`), so a role's colour is one
constant away from changing. The renderer splits a line into styled spans via
`app/ui/paint_style.jac`, keyed by the transcript line's role; line numbers are
mapped back through wrapping, so colour survives long wrapped output.

Chrome uses the same palette: the brand, the prompt gate and the loader frame are
accent blue, the status row and hints are faint grey, window borders are `240`,
titles are accent bold, and a selected row is white on `238`.

### Glyphs and the working spinner

Chrome only uses icons that Pi's own TUI uses, so the two harnesses read the
same: the braille loader frames `⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏`, `●` for an idle/current dot, `○`/`◉`
for off/on states in pickers, `→` as the selection cursor,
`✓` for a toggled multi-select row, `↳` for tool output and hints, `↑`/`↓` for
scroll state, `•` as the chunk separator, `…` for truncation, and `─│┌┐└┘` for
frames.

While a turn runs, the brand dot becomes the spinner and the second header line
grows a loader chip (`⠹ working 7s`, or `waiting for approval` in approval
mode), styled the way Pi styles its loader: accent spinner, muted message. The
host loop repaints every other poll tick while the phase is not `ready`, so the
logo keeps moving even when the model sends nothing for seconds.

Long output is wrapped and measured; the viewport only materialises what fits
(plus a small overscan), and the painter trims that overscan so the last line of
a huge answer is really on screen.

## Scrolling

| Key | Action |
|-----|--------|
| `page_up` / `page_down` (also `alt+ctrl+k` / `alt+ctrl+j`) | one page |
| `shift+↑` / `shift+↓` | one line |
| `ctrl+↑` / `ctrl+shift+↑` | previous prompt (user turn starts) |
| `ctrl+↓` / `ctrl+shift+↓` | next prompt |
| `ctrl+home` | top of the transcript |
| `ctrl+end` | jump to the tail and follow new output |
| `home` / `end` | same, from an empty prompt row |
| `escape` | with an empty draft, return to the tail; otherwise quit/interrupt |

Leaving the tail detaches follow-mode; scrolling back to the bottom re-attaches
it, so a streaming answer no longer yanks the view while you read history.

## Popups and pickers

Two popup shapes sit above the prompt: the completion popup (slash commands,
`/model`, `/skill:`, `@files`) and the selector window (title row, filter row,
rows, hint row). Both share the same fuzzy ranker, and key handling is
consistent:

| Key | Action |
|-----|--------|
| `↑` / `↓` (or `ctrl+p` / `ctrl+n`) | move the selection |
| `page_up` / `page_down`, `home` / `end` | page or jump in a list |
| `tab` | complete the highlighted entry |
| `enter` | commit it (a slash command then runs) |
| `escape` | dismiss the popup; a second `escape` closes the window |
| typing | filters the list, fuzzy-ranked |

`/skills`, `/sessions`, `/checkpoints`, `/model` and friends open pickers;
`/mcp` opens a status window (`r` restarts the selected server).

Bare `/` opens the command palette with **every** command (plus `/skill:NAME`
entries), best matches first, in a scrolling window: up to 8 rows plus
a `(N/M)` position line (Pi's select-list shape), so arrowing past the eighth
row keeps scrolling rather than hiding the selection. `/model`, `/skill:` and
`/skill:NAME` complete the same way against models and skills.

## `@` file mentions

Typing `@` opens a file popup sourced from a git-aware index of the project
(`git ls-files --cached --others --exclude-standard`, so `.gitignore` is
honoured and untracked files are still visible; a filesystem walk with the same
ignore rules is the fallback outside a repository). The list is ranked with the
shared fuzzy finder, substring hits first, plus a small frecency boost for files
you have mentioned recently (`<agent-dir>/file-frecency.json`).

- `tab` / `enter` splice the highlighted path into the draft, quoting it when it
  contains spaces (`@"src/my file.md" `).
- `escape` dismisses the popup for that draft; it comes back when the token
  changes.
- `@` must start a token (beginning of the draft, or after whitespace/`(`/`"`),
  so an email address does not trigger it.
- The token is expanded into file contents at submit time, with optional line
  ranges: `@src/app.jac:10-20`.
- `/explorer` opens the same index as a multi-select picker (Space toggles) and
  formats the selection into mention tokens.

## Commands

`/help` lists everything; skills add `/skill:NAME`, and `/reload` re-scans skills
and ignore files. See [`SKILLS-AND-MCP.md`](SKILLS-AND-MCP.md) for skill
discovery and MCP server configuration.

## Tests

```bash
cd app
neojac test ui/transcript.jac   # measurement, visible window, scrolling
neojac test tui/context.jac     # file index, fuzzy file search, @ popup
neojac test tui/harness.jac     # end-to-end TUI frames through a pty emulator
neojac test tui                 # overlays, pickers, windows, preview
```
