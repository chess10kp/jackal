# TUI

Jackal's terminal UI is a differential renderer over a small planting of regions:
a two-row header, the transcript, and the prompt with its popups. Everything
below is what a user sees; `app/tui/` is the driver, `app/ui/` the framework.

## Chrome

```text
◆ jackal · <model>                                                          ~/proj
● normal · 3 skills                              / help · @ files · shift+tab mode
```

- Left of the header: product/model on row 1, the mode badge and skill count on
  row 2 (`● normal`, `◇ plan`, `◑ auto-accept`, `◉ yolo`, `◆ ask`).
- Right: the cwd shortened to its last two segments (`/home/u/p` → `u/p`,
  `$HOME` → `~`), then the key hints.
- While the transcript is scrolled away from the tail, the hints are replaced by
  `▲ N · ▼ M · ctrl+end follows · shift+↑↓ lines`.
- An empty transcript shows a welcome block instead: brand line, one-sentence
  intro, key hints, and `/help` `/skills` `/mcp` `/model` shortcuts.

## Transcript

| Role | Shape |
|------|-------|
| user | `› text` |
| assistant | text, markdown-rendered |
| tool call | `⏺ name` + `   args` |
| tool result | `  ↳ summary` (or `  ↳ (empty)`) |
| skill load | `⏺ skill NAME — description` + the `SKILL.md` path |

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
`/model`, `/skill:`, `@files`) and the selector window (`⌃ TITLE`, filter row,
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
