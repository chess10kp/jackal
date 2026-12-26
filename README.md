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

### Acknowledgements

- [Pi](https://pi.dev): For inspiring the TUI implementation

## Development VM

Use the shared `jackal-extra-1` Instabox VM for builds and development work. The CLI's saved login can change independently; when needed, set the `INSTABOX_API_KEY` environment variable to the Jackal-specific key stored in your private credential store. Do not put the key in this README, another tracked file, or shell history.

```sh
instabox ssh jackal-extra-1
instabox exec jackal-extra-1 --cwd /data/home/repos/jackal -- <command>
```

To verify which account or key the CLI is using, run `instabox whoami`.
