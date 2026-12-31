# Jackal

**A fast native coding agent with a pi-compatible JavaScript extension layer.**

Build the single native TUI executable with
`(cd app && neojac build jackal -o .jac/bin/jackal --release)`.
Launch `./bin/jackal` in your project. Node is optional: only enabled,
trusted JavaScript extensions start the shared sidecar. No Node runtime
or npm modules are linked into the executable.

Use `./bin/jackal --version` (`-V`) or `./bin/jackal --help` (`-h`)
without opening the TUI. Both work without a terminal.

### Headless CLI

`jackal_cli` runs one prompt without a terminal or TUI dependencies:

```sh
(cd app && neojac build jackal_cli -o .jac/bin/jackal_cli --release)
app/.jac/bin/jackal_cli --model MODEL [--session sess_123] PROMPT
app/.jac/bin/jackal_cli --script JSON_CHUNKS [--session sess_123] PROMPT
```

`--model` uses the same provider credentials as the TUI. `--script` replays
a JSON array of reply chunks instead of calling a provider. Pass `--session`
to continue a saved conversation by ID. The final answer goes to stdout;
retries and errors go to stderr. `scripts/core-guard.py` rejects TUI or legacy
session imports reachable from the headless core, and
`python3 scripts/core-acceptance.py app/.jac/bin/jackal_cli` checks it end to
end with the mock provider.

### Testing Jackal

After building both binaries, run `python3 scripts/user_stories.py`. CI runs
these eight scripted workflows in parallel, each in a disposable Git project.
Pass story names to select a subset, e.g. `bug refactor selective`, or use
`--jobs 2` to limit concurrency.

`python3 scripts/user_stories.py --live` uses your Codex ChatGPT subscription
instead of scripted decisions. It requires Linux, bubblewrap and a signed-in
Codex CLI. Each story allows 16 decisions by default (`--max-calls`).
Jackal runs without host credentials or external network access; a local
adapter sends the synthetic project prompts and tool results to Codex.
Recovery starts with a deliberately stale edit. Long-session recall uses
40 scripted turns before asking the live model to recall an early fact.
Live runs consume subscription quota and are not part of CI.

The native Jac runner uses Osprey's terminal emulator. Build it with neojac
0.8.4 from the repository root. The extension contract requires Node 22 and
the separate repository guards use Python 3.

```sh
(cd app && neojac install --frozen && neojac build test_jackal -o .jac/bin/test-jackal --release)
app/.jac/bin/test-jackal --list
app/.jac/bin/test-jackal --report .testlogs/functional.json
```

The default builds Jackal and drives its CLI and terminal as a user would.
Use `test-jackal all` to also run repository guards, Pi compatibility,
compiler checks, unit tests and both serial end-to-end modules.
Select groups or individual names to reproduce a failure. A build failure
blocks binary tests; other failures are collected and return a nonzero status.
For a local terminal run against an existing binary:

```sh
app/.jac/bin/test-jackal surface --binary app/.jac/bin/jackal --report .testlogs/pty.json
app/.jac/bin/test-jackal pty.history pty.long-reply --binary app/.jac/bin/jackal --budget-ms 30
```

Each executable scenario uses a temporary project, fresh home, isolated
agent directories and a scripted mock provider. No live login or provider
quota is required. These checks do not establish live provider availability.
Declare cases in `app/e2e/scenarios.jac` and register them in `scenario_table`
in `app/e2e/impl/scenarios.impl.jac`.
Wait for a visible change, then check the final screen, file or provider log.
`input.*` measures key write to receipt of the synchronized frame matching
that change. The optional budget gates **every** such sample. Startup, resize,
history loading and complete model turns are timed separately, not gated.

### Working with an active turn

Press **Enter** to steer the current task after the current tool batch, or
**Alt+Enter** to queue a separate follow-up. If the model finishes before it
can take a correction, Jackal runs it before the follow-ups. Interrupting
the turn with **Esc** or **Ctrl+C** clears queued input and stops the
foreground shell process group. Shell tools cannot read your keystrokes.

Independent reads and subagents in one model response can run concurrently
(up to four at a time). Writes and foreground shell calls run in order.
Agents share the working tree: assign disjoint files when delegating edits.
Omit `tools` in an agent definition to inherit eligible tools; `tools: []`
grants none. Unrecognized tool names never grant additional permissions.

Ask Jackal to start a `background_command` or use `subagent` with
`background: true`. The `job` tool can list, inspect (`status`), wait for,
or cancel jobs by ID. Waiting is bounded and interruptible. Commands are
process-local; background agent conversations are saved with the parent
session. Use `/agents` or `/agents ID` to inspect them. Ask Jackal to
continue one via `subagent` with `resume: "job-…"` and a new `task`.
Resuming starts a new job, not an automatic replay of unfinished tools.

Use `/jobs` for live progress, `/jobs ID` for details, `/send ID TEXT` to
message a background agent, and `/cancel ID` to stop a job. Background
agents can report progress and exchange messages with their parent or a
peer by job ID. Switching sessions cancels outstanding jobs.

### Session branches

Use `/tree` to see entry IDs and `/tree ID` to move back without deleting
later turns. Selecting a user message reopens its prompt in the TUI.
`/branch` lists tips; `/branch ID` resumes the newest tip under that entry.
`/label ID NAME` bookmarks an entry and `/label ID` removes the label.
Use `/fork [ID]` to copy one path into a new session, or `/clone` to copy
the entire tree. These commands change conversation context, not files.

### Persistent defaults

`/settings` shows the effective model, thinking level and maximum turns.
Use `/settings set thinking high`, `/settings set --project max-turns 50`,
or `/settings unset model`. `JACKAL_MODEL`, `JACKAL_THINKING` and
`JACKAL_MAX_TURNS` take precedence over the nearest project
`.jackal/config.json`, then `$JACKAL_AGENT_DIR/config.json` (normally
`~/.jackal/config.json`). The JSON keys under `settings` are `model`,
`thinking` and `maxTurns`.

### Workspace preflight

Before a turn with `run_command` Jackal checks common project markers, executables
on `PATH`, and conventional test siblings of a path in the request. These
short hints go to the model, not the saved transcript. No discovery commands
run and no environment variables are changed.

`$JACKAL_AGENT_DIR/preflight/` stores the last recognized test runner that
exited successfully or a known pytest option failure per workspace. Records
contain a fingerprint and a fixed label, not shell arguments or output.
Set `JACKAL_PREFLIGHT=0` to disable both hints and recording.

### Tool permissions

`/permissions` shows the policy loaded at startup from **user** config,
not project settings. For example, add this top-level key:

```json
{"permissions":{"default":"allow","rules":[
  {"tool":"run_command","action":"ask"},
  {"tool":"background_command","action":"deny"},
  {"tool":"git_commit","args":{"action":"apply"},"action":"ask"}
]}}
```

Tool names and all specified argument values must match case-sensitive
globs. Deny beats ask, then allow; unmatched tools default to allow unless
configured otherwise. Malformed policy denies tools. `ask` requires a
one-time interactive confirmation; unattended calls and children cannot
approve. Rules govern tool calls, not user commands or the capabilities of
shell processes and installed extensions. They are not an OS sandbox.

### Isolated tasks and structured answers

`subagent` with `worktree: true` runs in a fresh detached Git checkout
of HEAD, without uncommitted changes. Use `/worktree list`, `/worktree
create [NAME]` and `/worktree remove NAME`. Inspect retained work before
removing it; merge or cherry-pick any child commits you want to keep.

Use `result_schema` for validated JSON, for example
`{"type":"object","required":["ok"],"properties":{"ok":{"type":"boolean"}}}`.
Supported keywords include `type`, `enum`, `properties`, `required`,
boolean `additionalProperties`, `items`, `title` and `description`.
An isolated structured answer includes `worktree` and `result`. A background
agent's answer is available through `job` with action `wait`.

### Compare independent fixes

From a Git checkout, give `/fuse` a candidate count (2–4), a quoted shell
check and a task. For example:

```text
/fuse 3 "make test" Fix the parser's handling of trailing commas
```

Each agent works in a separate checkout of the same snapshot, including
local edits and nonignored new files. The check runs against each candidate,
not your working tree. Only use trusted commands and repositories: Git
worktrees separate files, not processes or credentials.

Use `/fuse` to list groups, `/fuse status ID` to see the verdicts and
`/fuse diff ID` to inspect the recommended patch. Only nonempty patches
that pass the check qualify. Identical solutions get preference, then
smaller patches, then the earlier candidate. A passing check is not proof
of correctness.

`/fuse apply ID` applies the verified patch without staging or committing.
Append a candidate number to `diff` or `apply` to choose a different
candidate. `/fuse cancel ID` stops unfinished work. Nothing is applied
automatically.

### Selective commits

`/commit preview src/file` shows numbered hunks. Use
`/commit apply TOKEN "Fix parser" --hunks 1,3 src/file` with the returned
token to commit just those hunks. Omit `--hunks` for the entire selection.
Review again if the snapshot changed. This uses Git plumbing, not commit hooks.

### Extension packages

Install trusted code with `/package install ./my-extension`,
`/package install npm:@scope/name@version` or
`/package install git:https://host/org/repo.git#ref`. Local installs copy
the folder; npm lifecycle scripts are disabled. Use `/package list`,
`/package update [NAME]`, `/package enable NAME`, `/package disable NAME`
or `/package remove NAME`. Restart Jackal to apply changes. Extension
commands can fork and navigate session entries via `ctx.fork` and
`ctx.navigateTree`.

### Code intelligence and edits

The `lsp` tool starts installed language servers on demand for TypeScript,
JavaScript, Python, Go, Rust, C/C++, Java and Jac. It supports diagnostics,
hover, definitions, implementations, references, symbols and rename.
Positions are one-based. Use `lsp.enabled: false` to disable it or
`lsp.diagnosticsOnEdit: false` to skip automatic error feedback. Add custom
server commands in the **user** config only, for example:

```json
{"lsp":{"servers":{"lua":{"command":["lua-language-server"],"extensions":[".lua"],"languageId":"lua"}}}}
```

`read_file` accepts `offset`, `limit` and `hashline: true`. Pass the file
tag and `N:HH` line anchors to `edit_lines` to check for stale content.
Related edits can target multiple files. Jackal validates the batch,
stages replacements and rolls back earlier replacements on failure.
This is not a filesystem-wide transaction: other processes can observe
individual replacements.

### Acknowledgements

- [Pi](https://pi.dev): For inspiring the TUI implementation

### Releasing

Set `version` in `app/jac.toml`, commit, then push a matching tag:

```bash
git tag v0.1.0
git push origin main v0.1.0
```

The Release workflow tests and builds the TUI, smoke-tests the packaged
archive, and publishes `jackal-<version>-linux-x86_64.tar.gz` with its SHA-256
checksum. A tag containing `-` (such as `v0.2.0-rc1`) becomes a prerelease.
Running the workflow manually builds the archive without publishing it.
`scripts/release.sh` runs the same steps outside CI.

## Development VM

Use the shared `jackal-extra-1` Instabox VM for builds and development work. The CLI's saved login can change independently; when needed, set the `INSTABOX_API_KEY` environment variable to the Jackal-specific key stored in your private credential store. Do not put the key in this README, another tracked file, or shell history.

```sh
instabox ssh jackal-extra-1
instabox exec jackal-extra-1 --cwd /data/home/repos/jackal -- <command>
```

To verify which account or key the CLI is using, run `instabox whoami`.
