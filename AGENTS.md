# Jackal — Agent onboarding (read this first)

Jac-native terminal coding agent.

> **Native-first (current truth):** the all-Jac harness under `app/` **is**
> Jackal — a native agent loop, a custom differential TUI (`app/tui/` LiveShell
> + the Osprey OSP framework, a NeoJac package), and a Pi-compatible Node sidecar for JavaScript
> extensions (`app/plugin_host/`). It is compiled with **neojac 0.8.4** in the
> neojac 0.5 project format: declarations in `*.jac`, bodies in
> `impl/*.impl.jac`, cross-module imports in `app/archwire.jac`. The old
> TypeScript runtime is gone; `tui/js2jac/` is an active conversion workstream.
> See [`docs/DEV-VM.md`](docs/DEV-VM.md) for the current build/test status.

---

## You are in the development VM

- This checkout is `/data/home/repos/jackal` (`~/repos/jackal`) on the
  **jackal-extra-1** Instabox machine. Commands run here directly — there is
  no `instabox ssh`/`exec` wrapper in the loop.
- Machine: 4 vCPU / 8 GiB (facts in `~/MACHINE.md`). Cap parallel builds and
  tests; run `app/e2e/` serially.
- Persistent scratch space: `/data/workspace`.
- Installed: Node 22, OpenSSL headers, neojac 0.8.4 at `~/.local/bin/neojac`.
  **No** `jac`, `./jac`, `vendor/jac`, or Zig — the vendored-compiler workflow
  is historical (`docs/VENDOR-JAC.md`).
- GitHub credentials may not be configured on a fresh box; check before
  push/pull.

---

## Rules for agents working in this repo

1. **Commit** after each feature or bugfix (unless the user says otherwise).
   Add explicit paths; this tree has carried unrelated working-tree changes.
2. **Use neojac 0.8.4**, the version CI and releases pin
   (`.github/actions/setup-neojac`). `neojac build`, `neojac test`,
   `neojac check`, `neojac fmt` — from `app/` (the neojac project root). Do not
   run `scripts/setup-vendor-jac.sh`, `scripts/setup-macos.sh`,
   `scripts/test.sh`, or `jac build`: they target the retired `jac` toolchain.
3. **Respect the 0.6 project layout.** Put function bodies in
   `impl/X.impl.jac`, not back into `X.jac`; put cross-module wires in
   `app/archwire.jac`, and place each new module in a layer there. Every module
   opens with a docstring. Run `neojac fmt` when in doubt — it owns the split.
   The UI framework is the Osprey package (`[packages] osprey` in `app/jac.toml`):
   import it in the module that uses it (`import from osprey.ui.renderer { ... }`);
   a package can't be a wire's provider. Framework changes go to chess10kp/osprey.
4. **Placement discipline.** `app/jac.toml` sets `[placement] default =
   "native"` with explicit `[placement.pins]`. Change a pin only in a
   deliberate commit with a stated reason, and keep `neojac build` green.
5. **Forward product work** lands in `app/`, its tests, and docs.
   `tui/js2jac/` is a separate workstream (`tui/js2jac/SYNC.md`).
6. **Compiler/toolchain gaps:** report upstream to jaseci-labs/jac (neojac
   releases). There is no vendored compiler in this checkout, so work around
   in `app/` (usually by annotating types) and note the blocker — do not patch
   a compiler here.
7. **Delivery:** for user-visible changes build a fresh binary. Target this
   VM's platform (`linux-x86_64`) unless told otherwise, leave it in the
   normal output path, `app/.jac/bin/jackal`, and report that exact path. Run the
   affected `neojac test` modules; if the full suite cannot run, state the
   specific blocker and what was verified.

---

## Build and run

```bash
(cd app && neojac build jackal -o .jac/bin/jackal --release)   # build once
./bin/jackal                              # pre-built TUI (no neojac)

cd app
neojac build jackal     -o .jac/bin/jackal     --release
neojac test agent/auth.jac                # one module
neojac test agent tui                  # several trees (run in parallel by the runner)
```

- Builds are content-hash cached: an unchanged tree rebuilds in under 0.1 s and
  leaves the existing binary in place. Touch a source file when you need real
  compiler output to read. A release rebuild after a change is ~11 s.
- Memory-capped test wrappers: `scripts/neojac-test-each.sh OUT MOD...` and
  `scripts/neojac-test-k.sh OUT MOD NAME...` (`systemd-run` with a 4 GiB cap).
  Run `app/e2e/*` **serially** — those suites shell out to `neojac build`, and
  concurrent memory pressure makes clang die
  (`clang integrated assembler command failed with exit code 135`).
- `bin/*` export `JACKAL_ROOT=<repo>`. Auth state lives in
  `JACKAL_AGENT_DIR`, which defaults to `~/.jackal`; skill discovery falls back
  to `JACKAL_ROOT`.

Native gotchas: `int` is 64-bit (clamp float sentinels before `int()`);
containers are invariant (annotate `list[dict[str, any]]` literals);
`assert c, msg` needs a `str` msg; imports only at module level;
`sys.executable` is the program itself (never spawn it for Python fixtures —
it fork-bombs the test runner); `bytes.decode(enc, errors)` is positional.

---

## Architecture (one picture)

```
User terminal
    │
    ▼
app/tui/  LiveShell + host loop
    shell.jac facade → impl/shell.impl.jac
    runtime.jac: events → transcript/render loop, streaming, approvals
    input/normalizer, commands, overlays, pickers, windows, context, preview
    │
    ▼
app/agent/  session host
    session_config (session state, MCP, config), session_turn (run_turn,
    compaction), llm_loop (ReAct loop), llm_transport (providers + mock)
    tools/tool_spec/registry
    auth + openai_accounts/login/identity/responses (ChatGPT account sign-in)
    sessions/tasks/checkpoints/skills/subagents/chains, plugin bridge + hooks
    │
    ▼
osprey (package, chess10kp/osprey)  OSP differential-TUI framework (terminal +
         vt_screen, renderer, screen/transcript/editor, constraint layout engine,
         markup, markdown, focus, gates)
```

- **Placement:** `[placement.pins]` in `app/jac.toml` is the single source of
  truth. The UI/agent graph still has server-pinned modules, annotated with
  their unblock condition; `constraints/*` and `core.edit` are native pins.
  N6 (zero server pins) is compiler work, not product work.
- **Plugin host invariant (D21):** JavaScript never blocks the first frame.
  `session_boot` → `wait_extensions_ready` → `run_turn` with `bridge=`.
  Extension commands run off the TUI thread; extension UI requests queue behind
  the approval overlay.
- **Bodies live in `impl/`.** `app/archwire.jac` declares the import wires;
  `app/*/impl/*.impl.jac` hold the implementations.

## Source map (`app/`)

| Path | Role |
|------|------|
| `app/main.jac` | CLI/REPL frontend: `-p`, `--json` JSONL, sessions, approvals |
| `app/tui/` | LiveShell facade (`shell.jac`), host loop (`runtime.jac`), input/normalizer, commands, overlays, pickers, windows, context, preview, `theme.jac` (role colours); bodies in `tui/impl/` |
| `app/agent/` | Session host: `session_config`, `session_turn`, `llm_loop`, `llm_transport` (routes + opt-in gate), `pi_settings` (Pi model preferences, never credentials); tools/tool_spec/registry (tools run without prompts — one full-access mode); auth (`auth*`, `openai_*` account login); MCP client + `mcp_admin`/`mcp_auth` (`/mcp add|remove|show|login|logout`, OAuth token store); sessions/tasks/checkpoints/skills (`skill` tool loads a skill's body)/subagents/chains/compaction; plugin bridge (`plugin_bridge_*`) + hooks, `pi_extensions` (discovery of Pi's extension dirs); bodies in `agent/impl/` |
| `app/ui/` | Jackal's own demo shells and probes on top of Osprey (`demo_live_shell*`, `demo_complex_shell*`, `keybinding_probe`, `n1_acceptance`). The framework itself (model, terminal, `vt_screen`, renderer, layout, `fuzzy`, `paint_style`, ...) is the Osprey package: chess10kp/osprey |
| `app/constraints/` | Constraint layout solver — native pins (`algebra`, `solver`, `layout_relations`), plus the `roundtrip` oracle suite |
| `app/core/edit.jac` | Edit/diff kernel — native pin |
| `app/cordis/core.jac` | Cordis-style composition core (revertible effects + reactive coeffects) |
| `app/plugin_host/` | Pi-compatible Node sidecar: `host.mjs`, `pi_shim.mjs`, fixtures |
| `app/e2e/` | Process-level suites: print mode, JSONL protocol, REPL, PTY TUI, integrations |
| `app/archwire.jac` | neojac 0.5 cross-module imports/wires |

Tests live next to code as `<module>.test.jac` (84 files). Module bodies live
in the adjacent `impl/` directory.

---

## Environment variables

| Variable | Used by | Purpose |
|----------|---------|---------|
| `JACKAL_MODEL` | `agent/session_state.jac` | Default model override (`mock` for offline) |
| `JACKAL_CONTEXT_MAX` | `session_turn`, `tui/commands` | Context window cap |
| `JACKAL_AGENT_DIR` | auth, skills, chains, openai accounts | Bundle dir: `auth.json`, `openai-accounts.json`, skills, catalogs. Unset, it defaults to `~/.jackal` |
| `JACKAL_ROOT` | `skills.jac`, `chains.jac` | Repo-root fallback for catalogs |
| `JACKAL_NODE_BIN` | `plugin_bridge_support` | Node binary for the plugin sidecar |
| `JACKAL_LOG` | `agent/logging.jac` | Structured JSONL debug log. `1` → `<cwd>/.jackal/logs/<date>-<pid>.jsonl`; any other value is a sink path. Unset/`0` = off |
| `JACKAL_LOG_LEVEL` | `agent/logging.jac` | `debug`/`info`/`warn`/`error` threshold (default `info`) |
| `JACKAL_SANDBOX_ROOT` | `agent/tools.jac` | When set, file tools reject paths outside this root (lexical `..` containment; off by default) |
| `JACKAL_ALLOW_PRIVATE_HOSTS` | `agent/web_tools.jac` | Offline-test escape hatch: lets `web_fetch` reach loopback/private hosts that the SSRF guard blocks. Never set in a normal session |
| `JACKAL_MCP_WAIT_S` | `session_config` | Seconds to wait for MCP servers before a turn (default 10) |
| `JACKAL_MCP_NO_IMPORT` | `session_config` | Opt out of importing legacy MCP configs |
| `JACKAL_TRUST_PROJECT` | `project_trust` | One-run project-trust override for extensions under `.pi/extensions` / `.jackal/extensions`: `1` trusts, `0` declines. Saved decisions live in `<JACKAL_AGENT_DIR>/trust.json` (Pi's `<agent-dir>/trust.json` is honoured too) |
| `JACKAL_CATALOG_TTL_MS` | `model_catalog` | Model catalog cache TTL |
| `JACKAL_MOCK_SCRIPT` / `JACKAL_MOCK_LOG` | `llm_transport` | Offline mock provider script / call log (see `docs/TESTING.md`) |
| `JACKAL_TUI_BIN` / `JACKAL_BIN` | `e2e/harness` | Override the binary under test in process-level suites |
| `PI_CODING_AGENT_DIR` | `pi_settings`, MCP config, skills, extensions | Pi's agent directory (default `~/.pi/agent`); never read for provider credentials. See [`docs/PROVIDERS.md`](docs/PROVIDERS.md) |
| `JACKAL_ENABLE_OPENROUTER` | `llm_transport` | `1` enables the OpenRouter gateway route, `0` forces it off; it is off unless a key/credential opts in |
| `JACKAL_SKIP_NET_TESTS` | `web_tools.test.jac` | Skip network-dependent assertions |

Provider keys come from env (e.g. `OPENROUTER_API_KEY`) or `auth.json`; ChatGPT
account sign-in stores tokens in `openai-accounts.json` (see
[`OPENAI-ACCOUNT-LOGIN.md`](OPENAI-ACCOUNT-LOGIN.md)). Never commit either file.

---

## Tests

- **Local (authority):** `cd app && neojac test <module.jac>`, or
  `neojac test agent ui tui`. Use `-k <text>` for a single test. On this box,
  cap processes with the wrappers above and run `app/e2e/` serially.
- **Status (2026-12-26, neojac 0.8.4):** `neojac test agent tui ui` → 593
  passed in 65 of 65 modules; `e2e/tui` 9 and `e2e/integrations` 15 passed.
- **CI:** `.github/workflows/app-tests.yml` runs the guard scripts, `neojac
  check`, the release build and every suite on the pinned neojac.
- **Mock provider:** `JACKAL_MODEL=mock` with `JACKAL_MOCK_SCRIPT` /
  `JACKAL_MOCK_LOG`; deterministic, keyless, offline. Details in
  [`docs/TESTING.md`](docs/TESTING.md) (the runner sections predate neojac).
- **Thread and snapshot check:** `python3 scripts/session-lock-guard.py` after
  adding a thread, a wait, or a copy of a dict's keys or values.
- **Seal static check:** `python3 scripts/seal-pin-guard.py` after moving code
  across the native/server boundary.

---

## Human handoff

| Symptom / need | Owner | Notes |
|----------------|-------|-------|
| Native lowering gaps in `app/` | jaseci-labs/jac (neojac) | Work around in `app/` (annotate types), report upstream; no vendored checkout here |
| JS plugin-host / Pi compatibility gaps | `app/plugin_host/` | Sidecar must not block the first frame (D21) |
| `js2jac` converter gaps | jac_llm_data fork | Sync contract in `tui/js2jac/SYNC.md` |
| ChatGPT account consent / live refresh / revocation | user | Automated fixtures do not prove live authorization (`OPENAI-ACCOUNT-LOGIN.md`) |

---

## Docs index (deeper dives)

| Doc | Contents |
|-----|----------|
| [`README.md`](README.md) | Product summary and VM pointer |
| [`docs/DEV-VM.md`](docs/DEV-VM.md) | **Current** VM toolchain, binaries, build/test status and box-specific gotchas |
| [`docs/TESTING.md`](docs/TESTING.md) | Mock provider, E2E/TUI harness, quarantine, seal reading (jac-era runner) |
| [`docs/SKILLS-AND-MCP.md`](docs/SKILLS-AND-MCP.md) | Skill discovery roots/precedence, system-prompt catalog, `/skill:` + `/reload`, MCP config files and runtime surface |
| [`docs/EXTENSION-UI-STATE.md`](docs/EXTENSION-UI-STATE.md) | `ctx.ui.setStatus`/`setFooter`/`setTitle` from a Pi extension: where each lands in the chrome and how the state travels from the sidecar |
| [`docs/PI-EXTENSIONS.md`](docs/PI-EXTENSIONS.md) | Pi extension discovery (agent-dir and project roots, entry resolution, id/override rules) and how a `.ts` extension loads through the node sidecar |
| [`docs/PROVIDERS.md`](docs/PROVIDERS.md) | Credential storage, `/login`, the Pi settings still read, OpenRouter opt-in, startup model resolution |
| [`docs/TUI.md`](docs/TUI.md) | Chrome, transcript rows, scrolling keys, popups/pickers, `@` file mentions (indexed, fuzzy, frecency) |
| [`docs/NATIVE-LOWERING-GAPS-UI-STATE.md`](docs/NATIVE-LOWERING-GAPS-UI-STATE.md) | Native lowering frontier and compiler gaps |
| [`docs/PLUGIN-UI-ROUNDTRIP-PLAN.md`](docs/PLUGIN-UI-ROUNDTRIP-PLAN.md) | Extension `ctx.ui` round-trip design |
| [`docs/EXTENSION-SURFACE-PLAN.md`](docs/EXTENSION-SURFACE-PLAN.md) | Full Pi extension-surface inventory, jackal's current compat, and the P-A…P-F plan to close every gap |
| [`docs/LAYOUT-ENGINE-PLAN.md`](docs/LAYOUT-ENGINE-PLAN.md) | Constraint layout engine plan |
| [`docs/VENDOR-JAC.md`](docs/VENDOR-JAC.md) | Historical vendored-compiler workflow (`vendor/` is not present) |
| [`ROADMAP.md`](ROADMAP.md) | Positioning and binding decisions (status dated 2026-08-30) |
| [`CURRENT.md`](CURRENT.md), [`HANDOFF.md`](HANDOFF.md) | Historical session notes (2026-10); verify before trusting |
| [`tui/js2jac/SYNC.md`](tui/js2jac/SYNC.md) | js2jac conversion workstream contract |
| [`OPENAI-ACCOUNT-LOGIN.md`](OPENAI-ACCOUNT-LOGIN.md) | ChatGPT account sign-in: flow, storage, verification |

---

## Practical gotchas (lessons from working in this repo)

### Threads and shared state (neojac 0.8)

neojac 0.8 runs threads in parallel, with no runtime lock. Jackal's shared state
is guarded by one lock in `app/agent/sync.jac`: a thread holds it whenever
Jackal code runs, and gives it up while it waits.

- Start threads with `start_session_thread`, never `threading.Thread` or `flow`.
- Put every blocking call inside `with released() { ... }`, or use `pause`,
  `join_thread`, `session_lock` and `session_event`, which do it themselves.
- Inside `with released()`, touch only locals. Read shared fields before it.
- The compiler does not check any of this; `scripts/session-lock-guard.py` does.

**Copies of dicts and sets.** In a threaded program, neojac 0.8.0–0.8.4 return
items that the new list does not own from `list(d)`, `list(d.keys())`,
`list(d.values())`, `sorted(d)`, and the same calls on a set, once `d` has had a
removal. If `d` then drops them they are freed while in use. Write
`[k for k in d]` or `sorted([k for k in d])`.

**Exit.** Leaving the program while a thread is in a TLS handshake can crash, so
`tui/launch.jac` ends with `os._exit` after the session is disposed.

### neojac project layout

- `neojac fmt` moves bodies into `impl/*.impl.jac` and imports into
  `app/archwire.jac`. Edit those files, not duplicate declarations in `X.jac`.
- Building with `neojac-0.3.2` rewrites project sources and generates
  conflicting `implementation`/`archwire` files; the next build fails with
  E1141/E2097.
- Build caching is content-hash based: if you need compiler diagnostics, touch
  the source first or the build exits instantly with the old binary.

### Native lowering

- Unannotated kwargs and intermediate values block native lowering; annotate
  types until suites/builds lower.
- Placement pins are explicit and deliberate; don't add or remove one casually.
- In Jac tests, `root` is a built-in reference name; use `tmp_dir` or similar.
- `node` is a Jac keyword → use `node_bin` in plugin-host code.
- Never build with `pkill -f <pattern>` matching your own command line; it
  kills the shell (exit 144).

### Session storage

- Transcripts are Pi's session format: `<cwd>/.jackal/sessions/<sid>.jsonl`,
  a v3 header plus entries with `id`/`parentId` (`agent/session_entries.jac`).
  Legacy `<sid>.json` records still load and convert on the next save.
- System prompts are not persisted; they are rebuilt per boot. `resume` relies
  on `_ensure_system_prompt` seeding one when the restored history lacks it.

### Extension compatibility surface

- `app/plugin_host/pi_surface.json` pins Pi **1.6.1**'s documented surface
  (api/ctx/command-ctx/tool-ctx/ui names). `node app/plugin_host/check_surface.mjs`
  diffs it against the live shim; anything unimplemented must be named in
  `UNSUPPORTED_SURFACE` (with a reason) or the check fails. Regenerate with
  `python3 scripts/pi-surface.py <pi-pkg> > app/plugin_host/pi_surface.json` and
  bump `PI_COMPAT_VERSION` in the same commit.
- `node app/plugin_host/probe_examples.mjs` loads every example in the installed
  Pi package through the real host and reports load counts plus failure reasons
  (report, not a gate — `agent/pi_compat.test.jac` is the gate).
- **`pi-tui`'s component ABI is a decided non-goal**: `ui.custom`, `ui.editor`,
  `set(get)EditorComponent` and component-returning `setFooter`/`setHeader`/
  `setWidget` stay declared unsupported and throw with a reason. Data-shaped UI
  (`setStatus`/`setFooter`/`setTitle` text, `{role: colour}` themes, plain-line
  renderers) is in scope.
- Themes: `ctx.ui.setTheme` maps Pi role names onto `tui/theme.jac` role globals
  and converts `#rgb`/`#rrggbb` to the nearest 256-colour index (OKLCH/OKHSL is
  rejected, not guessed). Applying snapshots the baseline; a bare `setTheme()`
  restores the shipped palette. Extensions can restyle roles but cannot yet ship
  a `.json` theme file.

### Build budget (why Node never enters the harness build)

Measured on this VM, same tiny program, `neojac build --release`:

| build | wall | peak RSS | binary |
|---|---|---|---|
| pure Jac | 8.9 s | 395 MB | 1.35 MB |
| + one `import from "x.mjs"` | 95 s | 1850 MB | 141 MB |
| `tui/shell.jac` (the harness) | 8.6 s | 1.28 GB | 26 MB |

So JavaScript is reached **only at runtime, in a separate process**, from
`app/plugin_host/`; no module wired into `tui/shell.jac` or `main.jac` may
import npm, a native package or a `.js`/`.mjs` file. Two guards:

- `python3 scripts/no-node-in-harness.py` — fails if any `app/**/*.jac` imports
  JavaScript or a package, and prints the measured cost above.
- `scripts/neojac-build-capped.sh <src> <out>` — builds under a 3 GiB cap
  (`MEMORY_MAX`) so an over-large build dies fast instead of swapping the box.
  `neojac-test-each.sh`/`-k.sh` already cap tests at 4 GiB.

**Native Jac extensions fail fast on JS.** An extension that imports `js`
(the JS value model), `node:*`, an npm package or Pi's own runtime packages is
refused whole — never half-supported:

```bash
scripts/port-extension.sh <ext.ts|dir>          # port then gate; keeps nothing on refusal
python3 scripts/jac-extension-gate.py <scope>   # the gate alone
```

`native/ext_host.jac` is the Jac-side extension host (the `pi` facade + the same
JSON-lines wire the Node sidecar speaks); `scripts/build-native-ext.sh <ext.jac>`
builds one in ~5 s to ~4.9 MB. **Keep a native extension to a single file**: a
local `.jac` import (`import from "./x.jac"`) takes neojac's multi-module path
and produces a 125 MB binary instead of 5 MB.

A pure-Jac extension builds on its own in 1.5 s / 369 MB to a 1.35 MB binary;
the same program with one JS import is 95 s / 1850 MB / 141 MB. Golden rule: if
it needs JavaScript it is a `.ts` extension and belongs in `app/plugin_host/`.

Also: `neojac port --check` on a whole directory OOMs (one TS program holds
every file — watch ~2 GB heap); port per file. And `~/.cache/neojac/<version>`
grows unbounded — it was 7 GB here; it is a cache, safe to delete.

### Plugin host (D21)

- Invariant: **JS does not block the first frame** — not "JS never starts at boot."
- Product seam: `session_boot` → `wait_extensions_ready` → `run_turn` with `bridge=`.
- Extension commands run OFF the TUI thread; extension UI requests queue behind
  the approval overlay.

### Working in `app/`

- The TUI paint/layout logic lives in `app/ui/demo_live_shell*` (upstream of
  `app/tui/shell.jac`); change paint behavior there, not in the shell driver.
- `docs/` is gitignored; force-add new docs with `git add -f docs/<file>`.
- `pi/`, `openai-accounts.json`, and `auth.json` are private local state; never
  commit or print them.
- Prefer `git add <explicit paths>` over `git commit -a`.
