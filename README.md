# Jackal

**A fast native coding agent with a pi-compatible JavaScript extension layer.**

### Working with an active turn

Press **Enter** to steer the current task after the current tool batch, or
**Alt+Enter** to queue a separate follow-up. If the model finishes before it
can take a correction, Jackal runs it before the follow-ups. Interrupting
the turn clears queued input.

Independent reads and subagents in one model response can run concurrently
(up to four at a time). Writes and foreground shell calls run in order.
Agents share the working tree: assign disjoint files when delegating edits.
Omit `tools` in an agent definition to inherit eligible tools; `tools: []`
grants none. Unrecognized tool names never grant additional permissions.

Ask Jackal to start a `background_command` or use `subagent` with
`background: true`. The `job` tool can list, inspect (`status`), wait for,
or cancel jobs by ID. Jobs belong to the current process; collect results
before exiting. Cancellation of a running agent is cooperative.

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
or `/settings unset model`. CLI options take priority over `JACKAL_MODEL`,
`JACKAL_THINKING` and `JACKAL_MAX_TURNS`, then the nearest project
`.jackal/config.json`, then `$JACKAL_AGENT_DIR/config.json` (normally
`~/.jackal/config.json`). The JSON keys under `settings` are `model`,
`thinking` and `maxTurns`.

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

### Selective commits

`/commit preview src/file` shows numbered hunks. Use
`/commit apply TOKEN "Fix parser" --hunks 1,3 src/file` with the returned
token to commit just those hunks. Omit `--hunks` for the entire selection.
Review again if the snapshot changed. This uses Git plumbing, not commit hooks.

### Extension packages

Install trusted code with `/package install ./my-extension` or
`/package install npm:@scope/name@version`. Local installs copy the folder;
npm lifecycle scripts are disabled. Use `/package list`, `/package update
[NAME]` or `/package remove NAME`. Restart Jackal to load changes.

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

## Development VM

Use the shared `jackal-extra-1` Instabox VM for builds and development work. The CLI's saved login can change independently; when needed, set the `INSTABOX_API_KEY` environment variable to the Jackal-specific key stored in your private credential store. Do not put the key in this README, another tracked file, or shell history.

```sh
instabox ssh jackal-extra-1
instabox exec jackal-extra-1 --cwd /data/home/repos/jackal -- <command>
```

To verify which account or key the CLI is using, run `instabox whoami`.
