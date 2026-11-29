# Plan: copy Pi's whole extension surface

Pi's addon story is its extension API: `~/.pi/extensions/*.mjs` exporting
`default function (pi) { … }` and touching `pi.*`, `ctx.*`, `ctx.ui.*`. Jackal
already runs those files through the Node sidecar in `app/plugin_host/` at
**T2-partial**, which means some of an extension's calls work and others are
stubs that fail loud. This document inventories Pi's surface, states what is
real today, and sequences the work to close every gap.

Sources of truth while implementing:

- `/opt/npm/lib/node_modules/@earendil-works/pi-coding-agent/docs/extensions.md`
  (3377 lines — the API spec, with per-event and per-method contracts).
- `…/docs/packages.md`, `…/docs/configuration.md` (loading, settings,
  `requires`).
- `dist/**` for behaviour the docs only imply (ordering, retries, coercion).
- Our side: `app/plugin_host/pi_shim.mjs` (API shim), `host.mjs` (stdin loop),
  `app/agent/plugin_bridge*.jac` (Jac bridge), `app/tui/*` (frontends).

---

## 0. What "copy the surface" means

An extension is compatible when, for every call it makes, the observable
behaviour matches Pi:

| Call class | Match means |
|------------|-------------|
| `pi.register*` | The registration is accepted, visible to the model/user, owned by the extension, and removed on unload/disable. |
| `pi.on(event, fn)` | Fired at the same point in the turn with the same payload; return values have the same effect (block, transform, terminate, replace). |
| `pi.<action>` | Same effect on session state (messages, model, thinking level, tools, labels, name). |
| `ctx.*` | Same values available; `ctx.ui.*` methods resolve the same way. |
| `ctx.ui.*` | Same interaction, same return value shapes including cancel/timeout differences. |

Two rules we keep from the current host:

1. **D21 — JS never blocks the first frame.** Extensions load concurrently with
   the session; anything slow is awaited at its own seam, never at startup.
2. **Fail loud, never silently wrong.** If a surface is not implemented, the
   call rejects with a capability error and (for `requires`) the extension
   refuses to load. Silent no-ops are the one thing we do not ship.

---

## 1. Pi's surface, grouped

### 1.1 `pi.*` methods (docs §§1567–2140)

| Group | Methods |
|-------|---------|
| Tools | `registerTool(def)`, `registerToolRenderer(resolver)`, `getActiveTools()`, `getAllTools()`, `setActiveTools(names)`, `registerProvider(name, cfg)`, `unregisterProvider(name)` |
| Commands & keys | `registerCommand(name, opts)`, `getCommands()`, `registerShortcut(combo, opts)`, `registerFlag(name, opts)` |
| Messages & entries | `sendMessage(msg, opts)`, `sendUserMessage(content, opts)`, `appendEntry(customType, data)`, `setSessionName(name)`, `getSessionName()`, `setLabel(entryId, label)` |
| Rendering | `registerMessageRenderer(customType, fn)`, `registerEntryRenderer(customType, fn)`, `registerMarkdownTransformer(fn, opts)` |
| Models | `setModel(model)`, `getThinkingLevel()`, `setThinkingLevel(level)`, `registerVirtualModel(m)`, `unregisterVirtualModel(provider, id)` |
| MCP | `registerMcpServer(name, cfg)`, `unregisterMcpServer(name)`, `getMcpServers()` |
| Runtime | `exec(cmd, args, opts)`, `getSettings()`, `events` (extension-to-extension bus) |

### 1.2 Events (docs §§427–1163)

Lifecycle: `project_trust`, `resources_discover`, `mcp_servers_change`,
`session_start`, `session_info_changed`, `session_before_switch`,
`session_before_fork`, `session_before_compact`, `session_compact`,
`session_compact_failed`, `session_before_tree`, `session_tree`,
`session_shutdown`.

Agent: `before_agent_start`, `agent_start`, `agent_end`,
`agent_before_settle`, `agent_settled`, `ui_prompt_start`, `ui_prompt_end`,
`turn_start`, `turn_end`.

Messages: `message_start`, `message_update`, `message_end`.

Provider: `context`, `context_with_system`, `before_provider_headers`,
`before_provider_request`, `after_provider_response`, `provider_stream_event`,
`cache_warming_decision`.

Models: `model_select`, `thinking_level_select`.

Tools & shell: `tool_call`, `tool_result`, `tool_execution_start`,
`tool_execution_update`, `tool_execution_end`, `user_bash`.

Input: `input`.

Rendering: `render`, and renderer hooks (`renderCall`, `renderResult`,
`renderMessage`, `renderEntry`).

### 1.3 `ctx` and `ctx.ui` (docs §§1163–1567, 2815–3260)

`ctx`: `ui`, `mode`, `hasUI`, `cwd`, `isProjectTrusted()`,
`sessionManager`, `modelRegistry`, `model`, `thinkingLevel`, `scopedModels`,
`signal`, `isIdle()`, `abort()`, `hasPendingMessages()`, `shutdown()`,
`getContextUsage()`, `compact()`, `getSystemPrompt()`.

Command-only `ctx`: `getSystemPromptOptions()`, `waitForIdle()`,
`newSession(opts)`, `fork(entryId, opts)`, `navigateTree(targetId, opts)`,
`switchSession(path, opts)`, `reload()`.

`ctx.ui`: `select`, `confirm`, `input`, `editor`, `custom`, `notify`,
`setStatus`, `setWidget`, `setFooter`, `setHeader`, `setTitle`, `setTheme`,
`getTheme`, `getAllThemes`, `theme`, `setEditorComponent`,
`getEditorComponent`, `setEditorText`, `getEditorText`, `pasteToEditor`,
`setWorkingMessage`, `setWorkingVisible`, `setWorkingIndicator`,
`setHiddenThinkingLabel`, `setToolsExpanded`, `getToolsExpanded`,
`addAutocompleteProvider`, `onTerminalInput`.

---

## 2. Where Jackal is today

Status 2026-11-28, all of it verified by `app/plugin_host/check_surface.mjs`,
`app/plugin_host/probe_examples.mjs` and `neojac test agent ui tui` (780 tests,
83 modules):

- **api 32 (25 real, 7 declared), ctx 13/18, command_ctx 0/7, tool_ctx 1/1,
  ui 13/27** against the pinned Pi 1.6.1 manifest. Every name that is not
  implemented is listed in `UNSUPPORTED_SURFACE` with a reason and throws at the
  call: api `registerToolRenderer`, `getSettings`, `registerMcpServer`,
  `unregisterMcpServer`, `getMcpServers`, `registerVirtualModel`,
  `unregisterVirtualModel`; ctx `modelRegistry`, `signal`, `abort`, `shutdown`,
  `compact`.
- **73 of 78** published example files load (29 tools, 54 commands registered);
  the 5 failures are the two `oauth` providers, an example whose package is not
  installed, one that re-exports a type as a value (strip-only TS), and one that
  needs `registerVirtualModel`.
- **26 of 41 events** fire from the Jac side with Pi payloads and verdicts, plus
  `ui_prompt_start`/`ui_prompt_end`, which are emitted in-process because a
  round trip from inside the waiting handler would deadlock.

| Area | State | Where |
|------|-------|-------|
| Extension discovery/load | real | `agent/impl/extensions.impl.jac`, `agent/impl/pi_extensions.impl.jac`, `plugin_host/host.mjs` |
| Session store in Pi's format | real | `agent/session_entries.jac` (v3 entries), `agent/impl/sessions_core.impl.jac` (JSONL persistence, legacy read) |
| Project trust gating (Pi model) | real | `agent/project_trust.jac`; project-local decls carry `ExtensionDecl.project` and load only after `project_trust` |
| Tools (`registerTool`, execute, cancel, updates) | real | shim `makePiApi.registerTool`, `tool_invoke`/`tool_result`/`tool_update`/`tool_cancel` |
| Commands (`registerCommand`, `getCommands`) | real | `cmd_invoke`/`cmd_result`, `/commands` |
| Shortcuts (`registerShortcut`) | real | `shortcut_invoke`/`shortcut_result` |
| Markdown transformers | real | `md_transform`/`md_transformed` |
| Providers without `oauth` | real | `registerProvider` + `PROVIDER_ROUTES` overlay |
| Message + entry renderers | real (plain data) | `render_message`/`rendered` |
| `resources_discover` (extension-contributed skills) | real | `agent/ext_resources.jac` → `load_jackal_skills(skill_paths=)` |
| `ctx.ui.select/confirm/input` | real | `ui_request`/`ui_response`/`ui_cancel`, approval-overlay queueing |
| `ctx.ui` status/footer/title | real | `ui_events` → `agent/ext_ui_state.jac` → header chips, the rule row above the prompt, and the terminal title (`setWidget`/`setHeader` still recorded only) |
| `ctx.ui.editor/custom` | rejected | shim throws |
| `ctx.ui` themes (`setTheme`/`getTheme`/`getAllThemes`) | real | Pi role names map onto `tui/theme.jac` role colours; hex/palette-index colours are converted to the nearest 256-colour index, OKLCH/OKHSL is rejected as unparsed |
| `ctx.ui` editor component + autocomplete | missing (declared) | — |
| Events | 26 of 41 wired from Jac, plus `ui_prompt_start/end` emitted in-process by the host (Pi 1.6.1) | `fire_hook` call sites listed in §3 |
| `ctx` fields | 13 of 18: `ui`, `cwd`, `hasUI`, `mode`, `model`, `thinkingLevel`, `scopedModels`, `isIdle()`, `isProjectTrusted()`, `hasPendingMessages()`, `getContextUsage()`, `getSystemPrompt()`, `sessionManager` | `agent/plugin_bridge_ctx.jac` pushes a static block on `ext_load`, a live block on every `hook_fire`/`cmd_invoke`/`tool_invoke`, and a session entry snapshot whenever it changes |
| `ctx.modelRegistry`, `signal`, `compact`, `abort`, `shutdown` | missing (declared) | `UNSUPPORTED_SURFACE.ctx` in the shim |
| `pi.exec` | real (no streaming) | shim |
| `pi.sendMessage`/`appendEntry`/`setLabel`/`setSessionName` | partial (queued traffic) | `takeTraffic`, `plugin_bridge_traffic` |
| `pi.registerVirtualModel` | missing | — |
| `pi.registerMcpServer` | missing (MCP is config-file only) | — |
| `pi.registerToolRenderer` | missing | — |
| `pi.getSettings` | partial | — |
| `pi.events` (extension bus) | local `EventEmitter` exists, cap still declared a stub | shim `state.eventBus` |
| Command-only `ctx` (`waitForIdle`, `newSession`, `fork`, `navigateTree`, `switchSession`, `reload`) | missing | — |
| `requires`/capability negotiation | real (fails loud) | shim `requireCap` |
| Pi package install (`pi install`, npm/git, `pi:` manifest) | missing | — |
| Hot reload (`/reload`) | missing | — |

### 2.1 Baseline measured against Pi 1.6.1

The reference is the installed package (`docs/`, `examples/extensions/` — 70
files — and `dist/**/types.d.ts`), not an earlier doc snapshot.

- **API surface**: `ExtensionAPI` has 74 members (41 of them `on()` overloads);
  `ExtensionContext` 18 fields, `ExtensionCommandContext` 7,
  `ExtensionToolContext` 1, `ExtensionUIContext` 28.
- **Demand** across the 70 published examples: `registerCommand` 56,
  `registerTool` 39, `exec` 19, `session_start` 26, `before_agent_start` 8,
  `sendMessage`+`sendUserMessage`+`appendEntry` 31.
- **Blockers** when the measurement was taken: `ctx.hasUI` 15,
  `ctx.sessionManager` 15, `ui.custom` 15, `ctx.mode` 14, `ctx.cwd` 10,
  `ui.theme/getTheme` 7, `ctx.model`/`ctx.modelRegistry` 6. The first five are
  now served (or, for `ui.custom`, decided unsupported), which is where the
  73/78 load figure comes from; `ctx.modelRegistry` is the largest blocker that
  is still open.
- **Phase 0 landed** (2026-11-28): `session_compact` fired under its real name
  with Pi's payload and verdicts (`{cancel:true}`, `{compaction:{summary}}`);
  `resources_discover` serves Pi's `{cwd, reason}` and consumes
  `{skillPaths, promptPaths, themePaths}`; project-local extensions are
  trust-gated with a pi-compatible `trust.json` and a loud note when skipped.
- **Context (P-B1) landed**: handler ctx carries cwd, mode, hasUI, model,
  thinkingLevel, scopedModels, isIdle(), isProjectTrusted(), hasPendingMessages(),
  getContextUsage() and getSystemPrompt(), all pushed from the Jac side — a ctx
  read never costs a round trip, and the six names we do not have are declared
  unsupported instead of returning defaults.
- **Session format adopted** (2026-11-28): transcripts are Pi's v3 JSONL —
  message/custom/custom_message/label/session_info/model_change/
  thinking_level_change/compaction entries with id/parentId — and
  `ctx.sessionManager` serves getEntries/getBranch/getTree/getLeaf*/getLabel/
  buildContextEntries/buildSessionProjection over the snapshot the Jac side
  pushes when entries change. Divergences: transcripts live at
  `<cwd>/.jackal/sessions/<id>.jsonl` rather than under the agent dir, legacy
  `.json` records are read and converted on the next save, and system prompts
  are not persisted (they are regenerated per boot from SYSTEM_PROMPT plus the
  skill catalog).
- **Extension themes landed** (2026-11-28): `setTheme`/`getTheme`/`getAllThemes`
  are real. A Pi theme object's `colors` map is projected onto the roles
  `tui/theme.jac` paints with (`accent`, `border*`, `success`, `error`,
  `warning`, `muted`, `dim`, `thinkingText`, `userMessageText`, `toolTitle`,
  `toolOutput`, `selectedBg/Text`); colours may be a 0-255 index, `#rgb`,
  `#rrggbb` (converted to the nearest 256-colour index) or `""` for the terminal
  default. OKLCH/OKHSL, unmappable roles and unknown palette names come back in
  the result and land in a transcript note — never a silent partial apply.
  Applying snapshots the baseline, so `setTheme()` with no argument restores the
  shipped palette.
- **Still wrong**: 15 events unfired. Two of them (`message_update`,
  `provider_stream_event`) are per-stream-chunk events, and one round trip per
  chunk is a trap — they need the in-process path, not the wire. Twelve need
  session/tree/MCP state we do not model yet. The `pi-tui` component ABI is a
  decided non-goal (§7). Prompt templates and theme *files* still have no
  loader, so `promptPaths`/`themePaths` from `resources_discover` are reported
  rather than honoured — an extension can restyle the UI through `setTheme`,
  just not ship a `.json` theme file yet.

---

## 3. Workstreams

Each stream is independently shippable and ends with green tests. Order is
chosen so later streams do not rewrite earlier seams.

### P-A. Event completion (biggest compatibility win per line of code)

Events are cheap: they need a call site, a payload contract, and a place to
apply the return value.

- **A1. Wire the missing lifecycle events.** `session_before_switch`,
  `session_before_fork`, `session_before_compact`/`session_compact`/
  `session_compact_failed`, `session_before_tree`/`session_tree`,
  `mcp_servers_change`, `ui_prompt_start`/`ui_prompt_end`, `turn_end`
  (already fired), `agent_before_settle`, `message_start`/`message_update`/
  `message_end`, `tool_execution_start`/`update`/`end`,
  `context_with_system`, `before_provider_headers`, `before_provider_request`,
  `after_provider_response`, `provider_stream_event`, `cache_warming_decision`,
  `render`.
- **A2. Verdict semantics.** Extend the bridge's verdict vocabulary to match
  Pi per event: `{block, reason}` (tool_call, before_provider_request),
  `{transform, text}` (input, context), `{content, isError}` (tool_result),
  `{terminate}` (agent_start), `{messages}` (context), `{headers}`
  (before_provider_headers), `{model}`/`{level}` (select events).
- **A3. Payload fidelity tests.** One fixture extension per event that echoes
  the payload back into `appendEntry`, so a mismatch shows up in the transcript;
  the test asserts the transcript.

Seams: `agent/impl/{session_lifecycle,session_turn,llm_loop,llm_transport,
compaction,sessions,checkpoints,session_config}.impl.jac`,
`plugin_bridge_hooks.impl.jac`.

### P-B. `ctx` completion

- **B1.** Build one `makeCtx(...)` in the shim used by every handler, carrying
  `cwd`, `hasUI`, `mode`, `isProjectTrusted()`, `signal`, `isIdle()`,
  `hasPendingMessages()`, `getContextUsage()`, `getSystemPrompt()`, `abort()`,
  `shutdown()`, `compact()`, `sessionManager` (JIDs, entries, labels),
  `model`/`thinkingLevel`/`scopedModels`/`modelRegistry` (read-through).
- **B2.** Jac side supplies those values on `ext_load` (a capability/state
  block) and refreshes them on `host_status`/state-change traffic, so a ctx
  read never round-trips per call.
- **B3.** Command-only ctx methods become request kinds: `ctx_wait_idle`,
  `ctx_new_session`, `ctx_fork`, `ctx_navigate_tree`, `ctx_switch_session`,
  `ctx_reload`, each answered by the Jac session manager. `fork`/`switchSession`
  need the session-format work below.

Seams: shim `makeCtx`, `plugin_bridge_host`/`plugin_bridge_io`,
`sessions.jac`, `checkpoints.jac`.

### P-C. `ctx.ui` completion (the visible half)

Split by rendering needs:

- **C1. Text-only surfaces (cheap, no new widgets).** `setStatus`, `setFooter`,
  `setTitle`, `setWorkingMessage`, `setWorkingVisible`, `setHiddenThinkingLabel`,
  `notify(level)`, `setToolsExpanded`/`getToolsExpanded`. Jac side gains a
  `ui_state` map on `LiveShell`; the TUI already has a status row, a header, a
  toast queue and a loader chip (§`docs/TUI.md`), so this is wiring plus
  precedence rules (extension status composes with the busy chip; extension
  footer replaces the hint row only while set).
- **C2. Widgets.** `setWidget(id, lines|fn, {placement})` renders in the
  transcript footer band; `custom`/`editor` stay rejected until C4.
  Extension-supplied `fn` must be ticked at most 10 Hz and never block input.
- **C3. Themes and editor.**
  `setTheme/getTheme/getAllThemes/theme` map onto `tui/theme.jac` role colours
  (extension themes are `{role: colour}` overrides layered over `THEME_*`).
  `setEditorComponent/getEditorComponent/setEditorText/getEditorText/
  pasteToEditor` map onto `ui/editor.jac`; a custom component is a Pi `pi-tui`
  component today, so we accept a *line renderer* subset and reject the rest.
- **C4. `ui.custom` and `ui.editor` dialogs.** Full `pi-tui` component support
  needs a component ABI over the wire (JS renders lines + handles keys). Phase
  after C1–C3; needs the `ui_request` lease work from
  [`PLUGIN-UI-ROUNDTRIP-PLAN.md`](PLUGIN-UI-ROUNDTRIP-PLAN.md) generalised to
  long-lived dialogs.
- **C5. Autocomplete and terminal input.** `addAutocompleteProvider` plugs into
  `ui/fuzzy.jac` ranking (`@` mentions and `/` palette already have providers);
  `onTerminalInput` gets a raw-key tap before the normalizer.

### P-D. Rendering surfaces

- **D1. `registerEntryRenderer`** — parallel to message renderers but keyed by
  custom entry type; `render`/`renderEntry` hook per Pi's contract.
- **D2. `registerToolRenderer`** — replaces `format_tool_call`/
  `format_tool_result` output for matched tools. Jac seam: the transcript
  painter asks the bridge for lines before falling back to the default
  formatter, with a bounded, cached result (render never blocks a frame).
- **D3. `render` hook** — last chance to rewrite any transcript line; must stay
  pure (we call it on the paint path, off the input thread).

### P-E. State and registry surfaces

- **E1. `pi.events`** — extension-to-extension bus; local `EventEmitter` in the
  host is sufficient (same process), so this is nearly free, plus `requires`
  entries so extensions can declare dependencies.
- **E2. `registerVirtualModel`/`unregisterVirtualModel`** — models that exist
  only while an extension is loaded; they appear in `/model` (catalog overlay)
  and route through the extension (its `stream` callback) instead of HTTP.
- **E3. `registerMcpServer`** — runtime MCP registration into
  `session_config`'s server map (config files already merge); unload stops the
  client. Ties into `mcp_servers_change`.
- **E4. `getSettings`** — expose the merged settings map read-only; `setLabel`,
  `setSessionName`, `sendMessage`/`appendEntry` gain Pi's option shapes
  (`{deliverAs}`, `{customType}`), and entries become addressable by id so
  `setLabel` works.
- **E5. `pi.exec` streaming/`{timeout, signal, cwd, env}`** — finish the option
  surface; return `{stdout, stderr, code}` like Pi.

### P-F. Package + process surface

- **F1. Pi package loading.** `pi install` (npm/git) layout and
  `packages.md` resolution, so an installed Pi package's extensions load
  unchanged; `package.json` deps resolved next to the extension (already
  supported by Node module resolution in the host).
- **F2. Trust and sandboxing.** `project_trust` gates project-local extensions;
  per-extension `requires` check; extension path allow-list and a
  `JACKAL_EXTENSION_SANDBOX` root.
- **F3. Hot reload.** `pi.reload()` and file watching: unload extension,
  drop its tools/commands/renderers/status/widgets, reload, keep the session.

---

## 4. Protocol changes

The wire protocol is `Envelope`-based and currently v1 (`app/agent/protocol.jac`).
All new kinds are additive; `host_hello` advertises `caps` and `compat`, and the
Jac side checks them before enabling a seam.

New/changed kinds:

| Kind | Direction | Payload |
|------|-----------|---------|
| `state_snapshot` | Jac → host | ctx values: `cwd`, `has_ui`, `mode`, `trusted`, `model`, `thinking_level`, `scoped_models`, `context_usage`, `session` |
| `ctx_request` / `ctx_reply` | host ⇄ Jac | command-ctx methods (`ctx_fork`, `ctx_new_session`, …); child correlation |
| `ui_state` | host → Jac | text-only `ctx.ui` updates: status/footer/header/title/working/tools-expanded |
| `ui_widget` | host → Jac | widget id, `placement`, lines or a tick handle |
| `ui_theme` | host → Jac | role→colour overrides, plus `reset` |
| `ui_dialog_open` / `ui_dialog_key` / `ui_dialog_close` | both | long-lived `custom`/`editor` components (C4) |
| `render_request` / `render_reply` | Jac → host | ask renderers for lines (tool/entry/message), with `deadline_ms` |
| `ext_state` | Jac → host | per-extension enable/disable, labels, session id changes |
| `ext_event` | host ⇄ host | `pi.events` bus (local only; never crosses the wire) |

Rules: parent correlation never reused for a child; a `render_request` that
misses its deadline falls back to the default renderer (frames never wait);
`ui_state` is coalesced per frame.

---

## 5. Milestones

| Milestone | Streams | Exit criteria | Status |
|-----------|---------|---------------|--------|
| M1 "events complete" | P-A | All Pi events fire with matching payloads; verdict tests per event; `compat: T3-events`. | **26 of 41**, plus the two in-process UI-prompt events. Missing list in §2.1. |
| M2 "ctx complete" | P-B | A fixture extension that reads every `ctx` field and calls every ctx method runs clean; command ctx round-trips (`fork`/`switch`/`reload`). | **13 of 18**; command ctx not started. `signal`/`abort`/`shutdown`/`compact` need the ctx-request round trip (`ctx_request`/`ctx_reply`). |
| M3 "chrome from JS" | P-C1/C2 | `setStatus`/`setFooter`/`setWidget`/`setTitle` visible in the TUI and tested in `tui/*.test.jac`; status composes with the busy chip. | **Done** for status/footer/title (header chips, rule row, terminal title). `setWidget`/`setHeader` are recorded only. |
| M4 "renderers" | P-D | Tool/entry/message renderers replace default output; paint never blocks; fallback on timeout. | **Partial**: message and entry renderers are real and plain-data; `registerToolRenderer` and the `render` hook are not wired. |
| M5 "themes + editor" | P-C3 | Extension theme overrides role colours; editor text APIs work; custom components rejected with a precise error. | **Themes done.** Editor text APIs and `set/getEditorComponent` are not; custom components are rejected (non-goal). |
| M6 "registries" | P-E | `pi.events`, virtual models (in `/model`), runtime MCP servers, settings, labels. | **Partial**: the labels plumb through the session entries; the bus, virtual models, runtime MCP and `getSettings` are declared unsupported. |
| M7 "packages + trust" | P-F | A real `pi install`ed package loads unmodified; trust prompt gates project extensions; reload works. | **Trust done**; packaging, `pi install` and `/reload` are not started. |

After M7 the host advertises `compat: "T5-full"` and `HOST_CAPS` matches Pi's
documented surface one-for-one.

---

## 6. Compatibility harness (how we prove it)

1. **Surface manifest test.** Generate a manifest of Pi's documented
   `pi.*`/`ctx.*`/`ctx.ui.*` names from `extensions.md` and assert every name
   exists on the shim (implemented or explicitly `unsupported`). This makes
   silent gaps impossible — a doc bump fails the test.
2. **Golden extensions.** Port Pi's own example extensions (the ones the docs
   reference) into `app/plugin_host/fixtures/` with a recorded transcript;
   run them under both Pi and Jackal and diff the transcripts.
3. **Capability honesty.** `requires` must name only real caps; the manifest
   test also asserts `HOST_CAPS` ⊇ every cap a fixture declares.
4. **No-block regression.** Extend `e2e/` with a fixture whose extension
   sleeps in `registerTool` and in `session_start`; first frame must still
   land inside the existing budget (D21).

---

## 7. Non-goals (decided 2026-11-28)

- **The `pi-tui` component ABI.** `ui.custom`, `ui.editor`,
  `setEditorComponent`/`getEditorComponent` and the component-returning forms of
  `setFooter`/`setHeader`/`setWidget` are a documented non-goal: they would mean
  shipping a component protocol (render lines, consume keys, `dispose`) over the
  sidecar wire and reimplementing `pi-tui`'s layout and focus model. Those names
  stay in `UNSUPPORTED_SURFACE` with a precise error, so an extension that needs
  them fails at the call rather than rendering something wrong. Everything
  data-shaped (`{role: colour}` themes, status/footer/title text, plain-line
  widgets and renderers) is in scope and implemented.
- Pi's remote-execution tool transport (`Remote Execution` in the docs) — we
  keep in-process/stdio tools.
- Extension OAuth flows (`registerProvider({oauth})`): still fails loud; the
  login flow belongs to `/login`.
- Reproducing Pi's `@mariozechner/*` legacy import aliases beyond what module
  resolution already gives us.

---

## 7a. Native Jac extensions fail fast on JavaScript

An extension written (or ported) in Jac is meant to compile in with no Node at
all. Anything that reaches the JS value model or a Node/npm runtime breaks that,
so the native path **refuses the whole extension** rather than degrading:

- `import from js { js_array, js_truthy, js_method, js_item, js_promise, ... }`
  — the JS value model; needs Node linked in.
- `node:*` (or a bare Node builtin) — links Node into the binary.
- an npm package — links that runtime in.
- `@earendil-works/pi-tui` and Pi's own runtime packages — a non-goal (§7); the
  harness supplies `pi`/`ctx`, an extension imports nothing from Pi.

Two scripts enforce it:

```bash
scripts/port-extension.sh <file.ts|dir> [outdir]  # port, then gate; keeps nothing on refusal
python3 scripts/jac-extension-gate.py <file.jac|dir>   # the gate on its own
```

`port-extension.sh` ports into a scratch directory, runs the gate on the output,
and only moves the result into place if it passes — so a refused extension leaves
no half-working artifact behind. Measured against Pi 1.6.1's examples, its
answer is currently "no" almost everywhere, because `neojac port` still emits
`import from js { ... }` for closures, methods and truthiness: of the 70
published examples, 39 port to Jac after naming the anonymous default export,
and the ones that port still import the JS value model. That is the upstream
porter gap (§8), not a reason to weaken the rule.

The costs behind the rule, measured here:

| build | wall | peak RSS | binary |
|---|---|---|---|
| pure-Jac native extension | 1.5 s | 369 MB | 1.35 MB |
| the same program with one JS import | 95 s | 1850 MB | 141 MB |

So a native extension is cheap by construction, and the moment it needs
JavaScript it is not a native extension any more — it is a `.ts` extension and
belongs in `app/plugin_host/`, a separate process that links nothing into the
harness.

---

## 7b. A native extension host (no Node, same wire)

`native/ext_host.jac` is a Jac extension host: the `pi` facade an extension
calls (`registerTool`, `registerCommand`, `on`, providers, shortcuts, flags,
session name, messages/entries, `exec`, `setModel`, `setThinkingLevel`), a
`ctx`/`ui` value for handlers, and the JSON-lines protocol the Node sidecar
already speaks — `host_hello`, `ext_load` → `ext_loaded`, `cmd_invoke` →
`cmd_result`, `hook_fire` → `hook_done`, `tool_invoke` → `tool_result`,
`host_goodbye`. Verified end to end against `native/examples/hello.jac`:

```
$ printf '<ext_load>\n<cmd_invoke>\n<hook_fire>\n<tool_invoke>\n<host_goodbye>\n' | ./hello_ext
ext_loaded  tools: [say]  commands: [hi]
cmd_result  "hi  bob"
hook_done   verdict {"systemPrompt": "be brief"}
tool_result "hello jackal"
```

`scripts/build-native-ext.sh <ext.jac>` builds one, after the JavaScript gate
(§7a): gate → require a top-level `activate(pi)` → **concatenate host +
extension into one file** → `neojac build` under the memory cap. Measured:
**5.4 s, 4.9 MB**.

Why one file matters — the same host compiled three ways:

| shape | binary |
|---|---|
| single file (host + extension concatenated) | **4.9 MB** |
| host importing the extension as a local `.jac` module | **125 MB** |
| anything with a Node/npm link | 141 MB |

The 125 MB is not Node: `import from "./x.jac"` takes neojac's multi-module
path, which falls back to the interpreted runtime. Inside a proper project
(`jac.toml` + `archwire.jac`) modules compile natively, but an extension binary
is not a project, so the build script concatenates instead. Keep a native
extension to a single file with no imports beyond the stdlib.

What is not there yet: the harness still spawns the sidecar only
(`ensure_node_host`). Spawning a native binary is a `host_kind = "native"`
branch beside it — `_node_alive`, `dispose_bridge`, `host_status` and
`maybe_reap_idle` all key off `host_kind`, and the protocol needs no change at
all. That is the next commit; until then the native host is exercised by the
binary-level protocol test above.

---

## 8. Landed so far, and what is next

Landed, each with tests (see §2.1 for what it changed):

1. Surface manifest + `check_surface.mjs` (P-0): every documented name is either
   real or declared unsupported, and the manifest pins Pi 1.6.1.
2. Project trust, `resources_discover` skill paths, `session_compact` verdicts.
3. Handler `ctx` (P-B1): static block on load, live block per call, 13 of 18
   fields.
4. Session storage in Pi's format (P-E labels, entry ids/parentIds) and
   `ctx.sessionManager` (P-B2).
5. `ctx.ui` themes (P-C3).

Next, in order:

1. `registerToolRenderer` + the `render` hook (P-D) — the last large data-shaped
   surface. Needs a paint-path deadline with a documented fallback so a slow
   extension cannot stall a frame.
2. `pi install` / package decls / `pi:` manifest (P-F1). Without it the API is
   compatible but distribution is not; the probe already proved extension entry
   files must be staged outside `node_modules` for Node 22's strip-only loader.
3. `registerVirtualModel` (P-E2) and runtime MCP registration (P-E3) — two small
   registries that unblock one example each.
4. `ctx.modelRegistry` (P-B2) — the largest remaining *read* blocker, followed by
   the `ctx_request`/`ctx_reply` pair that `signal`/`abort`/`shutdown`/`compact`
   and the command ctx all need.
