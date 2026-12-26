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
