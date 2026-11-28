# Extension UI state (`ctx.ui.setStatus` / `setFooter` / `setTitle`)

A Pi extension can dress the session chrome:

```ts
export default function (pi) {
  pi.on("session_start", async (_event, ctx) => {
    ctx.ui.setStatus("index", "indexing 42 files");  // per-extension slot
    ctx.ui.setFooter("shift+tab switches model");     // one line, whole session
    ctx.ui.setTitle("reviewing PR 812");              // terminal title prefix
  });
}
```

Empty string clears a slot (`setStatus("index", "")`), which is how Pi's
extensions remove a spinner or a count when their work finishes.

## Where it shows

| Call | Surface |
|------|---------|
| `setStatus(key, text)` | appended to header line 2 after the skill count: `2 skills • indexing 42 files`; two or more extensions are labelled (`alpha: ready • index: indexing 42 files`) and ordered by key |
| `setFooter(text)` | right-aligned on the rule row directly above the prompt: `────── shift+tab switches model `; the plain rule comes back when the footer is cleared |
| `setTitle(text)` | prefix of the terminal title, `reviewing PR 812 — mock`; the default `Jackal — <model>` returns when cleared |

`setWidget` and `setHeader` are still recorded only (see
[`EXTENSION-SURFACE-PLAN.md`](EXTENSION-SURFACE-PLAN.md) P-C2).

## The path

1. The sidecar records each call with its owning extension id:
   `{ method: "setStatus", args: ["indexing 42 files"], owner: "chrome" }`.
2. Every reply that carries `ui_events` (hook results, command results, tool
   results) is absorbed by `absorb_ui_events` in `agent/ext_ui_state.jac` — the
   shim never needs to know about the frontend.
3. `tui/core` reads `ext_status_text()` / `ext_footer_text()` when it builds the
   header and prompt rows, and `tui/shell` applies `ext_title_text()` once per
   tick (only when it changes).
4. `boot_tui` calls `reset_ext_ui`, so a restart starts clean; the CLI/REPL
   ignores the state.

Because the state lives beside the session rather than in a window, it survives
turns, popups, and overlays; the busy chip keeps precedence on line 2, so
`⠹ working 3s • 2 skills • indexing 42 files` still reads left to right.

## Tests

```bash
cd app
neojac test agent/ext_ui_state.jac   # formatting, clearing, owner precedence,
                                     # and a real extension exercising all three
                                     # calls through the node host
neojac test tui/core.jac             # header chip, footer row, terminal title
```
