# Skills and MCP servers

How Jackal finds skills and MCP servers, and what the model sees. Both follow
Pi's conventions so an existing `~/.pi`, `~/.agents`, or `.mcp.json` setup works
unchanged.

## Skills

A skill is a directory with a `SKILL.md` file:

```text
pdf-tools/
├── SKILL.md          # YAML frontmatter + instructions
├── scripts/          # optional supporting files
└── references/
```

`SKILL.md` frontmatter uses the Agent Skills fields:

```markdown
---
name: pdf-tools
description: Extract text and tables from PDF files. Use when reading or converting PDFs.
disable-model-invocation: false
---

# PDF tools

Read `references/formats.md` before converting a document. Run scripts relative
to this skill directory.
```

`name` is the `/skill:name` command; `description` is what the model uses to
decide whether to load the skill; `disable-model-invocation: true` keeps the
skill out of the system prompt catalog while leaving `/skill:name` available.
Names are limited to 64 characters (lowercase letters, digits, hyphens) and
descriptions to 1024. A malformed `SKILL.md` produces a diagnostic rather than
stopping startup.

### Discovery roots

Precedence is lowest to highest; a later root replaces an earlier skill with the
same name and emits a `collision` diagnostic. The bundle Jackal ships lives in
`<package-root>/agent/skills` (next to the `agent/` sources), not under `pi/`;
the `pi` rows below are compatibility roots for an existing Pi setup.

| Order | Root | Source tag |
|-------|------|------------|
| 1 | `<package-root>/agent/skills` | `builtin` |
| 2 | `$JACKAL_AGENT_DIR/skills` (default `<repo>/pi/skills`) | `user` |
| 3 | `$PI_CODING_AGENT_DIR/skills` (default `~/.pi/agent/skills`) | `user` |
| 4 | `~/.agents/skills` | `user` |
| 5 | project `.jackal/skills`, `.pi/skills`, `.agents/skills` — from the working directory up through its ancestors, stopping at the repository root (a directory holding `.git`) | `project` |

Rows 3 and 4 are only scanned when the agent directory lives under `$HOME`;
a test or embedded run that passes an exotic `agent_dir` gets exactly that
bundle. Farther project roots load first, so the nearest project wins a name
collision.

Directories named with a leading `.` and `node_modules` are skipped, and
`.gitignore` / `.ignore` / `.fdignore` rules are honoured inside a skill root.

### What the harness does

- **System prompt**: at session start (and on every mode refresh) the catalog
  of visible skills is appended to the system prompt as `<available_skills>`
  with each skill's name, description, and absolute `SKILL.md` path. Full
  instructions stay out of context until the model asks for them.
- **`skill` tool**: the model loads a skill by name
  (`skill {"name": "pdf-tools"}`); the result is the `<skill name= location=>`
  block with the SKILL.md body, the note that relative paths resolve against
  the skill directory, and a listing of the files beside SKILL.md so the model
  knows what it can ask for. `skill {"name": "...", "file": "references/api.md"}`
  reads one of those files (paths outside the skill directory are refused).
  An unknown name returns the available names instead of failing silently.
- **Read allowance**: skill files and their directories are added to the read
  tool's allowlist, so `read_file` works on a skill even when
  `JACKAL_SANDBOX_ROOT` is set and the skill lives outside the sandbox.
- **Diagnostics**: warnings (bad frontmatter, oversize names, unreadable files)
  are pushed into the TUI transcript at startup. Collisions are reported in the
  catalog diagnostics but not echoed as transcript rows.
- **Reload**: `/reload` re-scans the roots and refreshes the read allowance
  without restarting the session.

### Commands

| Surface | Command | Effect |
|---------|---------|--------|
| TUI | `/skills` | fuzzy picker; Enter inserts `/skill:name ` into the prompt |
| TUI + CLI | `/skill:NAME args…` | inlines the skill body as a user turn; `args` follow it |
| TUI + CLI | `/reload` | re-scan skills and rules from disk |
| CLI | `/skills` | lists `/skill:NAME` entries |

The TUI also shows the load as a `● skill NAME — description` row plus the
`SKILL.md` path, the same shape as a tool call.

## MCP servers

### Configuration files

Servers are merged from, lowest precedence first:

| Order | File | Shape |
|-------|------|-------|
| 1 | `$JACKAL_AGENT_DIR/config.json` (or `~/.jackal/config.json`) — `mcp.servers` | `{"mcp": {"servers": {...}}}` |
| 2 | `$JACKAL_AGENT_DIR/mcp.json` | `{"mcpServers": {...}}` |
| 3 | `$PI_CODING_AGENT_DIR/mcp.json` (default `~/.pi/agent/mcp.json`) | `{"mcpServers": {...}}` |
| 4 | `~/.jackal/mcp.json` | `{"mcpServers": {...}}` |
| 5 | project `.jackal/mcp.json`, `.pi/mcp.json`, `.mcp.json` — from the working directory up through its ancestors, nearest last | `{"mcpServers": {...}}` |
| 6 | nearest project `.jackal/config.json` — `mcp.servers` | `{"mcp": {"servers": {...}}}` |

A same-named entry in a later file replaces the earlier one whole, so a project
file can pin its own command; there is no per-field merge.

### Entry fields

```json
{
  "mcpServers": {
    "filesystem": {
      "command": "npx",
      "args": ["-y", "@modelcontextprotocol/server-filesystem", "."],
      "env": {"TOKEN": "${FS_TOKEN}"},
      "cwd": "~/work",
      "timeout": 60,
      "enabled": true
    },
    "docs": {
      "type": "http",
      "url": "https://example.com/mcp",
      "headers": {"Authorization": "Bearer ${DOCS_TOKEN}"},
      "read_only": true
    }
  }
}
```

- `command` + `args` select stdio; `url` selects streamable HTTP. `type` is
  optional (`stdio`, `http`, `streamable-http`) and inferred from the entry
  (`url` with no `command` means HTTP); `sse` is not supported.
- `env`, `headers`, and `url` values expand `${ENV}` references; `command`,
  `args`, and `cwd` expand a leading `~/`.
- `enabled: false` keeps the entry listed but never connects (shown as
  `disabled` in `/mcp`).
- `timeout` is per-request seconds; `read_only` (or `read_only_tools`) marks the
  server's tools as safe in plan/ask modes; `allow_tools` / `deny_tools` filter
  which tools are registered.
- Tools are exposed as `mcp_<server>_<tool>` with non-alphanumeric characters
  folded to `_`; resources get `mcp_<server>_read_resource`.

Legacy client configs (`<agent-dir>/mcp.json`, `~/.cursor/mcp.json`, VS Code's
`mcp.json`) are imported once into the agent config unless
`JACKAL_MCP_NO_IMPORT=1` is set.

### Runtime surface

- Servers connect in the background at `session_boot`; the first turn waits up
  to `JACKAL_MCP_WAIT_S` (default 10) seconds for them. A tool call revives a
  dropped stdio client once before failing.
- Server notifications and import notices surface as transcript rows
  (`drain_mcp_notices`).
- Missing/README-level failures are visible in `/mcp` with the command line and
  the connection error. An HTTP server that answers `401` is reported as
  `needs login` with `/mcp login NAME` in the message.

### `/mcp` commands

The same surface works in the TUI and in the CLI/REPL:

| Command | Effect |
|---------|--------|
| `/mcp` | TUI: status window; CLI: server list with source files |
| `/mcp show [NAME]` | one server: type, url/command, header names, env names, sign-in state, live status |
| `/mcp add [--global\|--project] [--no-login] [--header K=V]… NAME URL` | add an HTTP server |
| `/mcp add [--global\|--project] [--env K=V]… NAME -- COMMAND [ARGS…]` | add a stdio server |
| `/mcp remove NAME` | delete the entry from every file that defines it, plus its stored login |
| `/mcp login [--no-browser] NAME` | OAuth sign-in for an HTTP server |
| `/mcp logout NAME` | delete the stored credentials |
| `/mcp restart NAME` | reconnect one server |
| `/mcp resources [SERVER [URI]]` | list/read resources |
| `/mcp SERVER PROMPT [JSON_ARGS]` | fetch an MCP prompt |

`--global` (the default) writes `<JACKAL_AGENT_DIR>/mcp.json`; `--project`
writes `./.mcp.json`. `--header` values may be quoted when they contain spaces
(`--header "Authorization=Bearer x"`). Argument parsing is `shlex`-based, so
quoting behaves like a shell.

### The `/mcp` window: setup without typing commands

Bare `/mcp` opens a window that can do everything above:

- `↑↓` move, `enter` opens the highlighted server's **action menu** (Show
  config, Reconnect, Sign in / Sign out, Remove, Back), `esc` backs out of the
  menu, a second `esc` closes the window.
- `a` opens the **add form**: `name`, `type`, `url`/`command`, `scope`. Type to
  edit the focused field, `tab` flips HTTP ↔ stdio, `enter` moves to the next
  field and submits on the last one, `backspace` edits, `esc` cancels. Submitting
  writes the config file, reconnects the server, and starts a sign-in when the
  server asks for one (unless `--no-login` semantics apply).
- `r` reconnects, `i` signs in, `o` signs out, `x` removes, `d` shows config for
  the selected server without opening the menu.

### OAuth sign-in

Remote servers that use OAuth need no credentials in `mcp.json`:

```json
{ "mcpServers": { "sentry": { "url": "https://mcp.sentry.dev/mcp" } } }
```

`/mcp login sentry` runs the standard flow: probe the endpoint, read the
`WWW-Authenticate: Bearer resource_metadata=…` hint (falling back to
`/.well-known/oauth-protected-resource`), fetch the authorization-server
metadata, register a client (`registration_endpoint`, PKCE/S256, loopback
redirect on an ephemeral `127.0.0.1` port), open the browser, catch the callback
on the loopback socket, exchange the code, and store the tokens.

- Tokens live in `<JACKAL_AGENT_DIR>/mcp-auth.json`, keyed `name|url` (a legacy
  `url`-only key is still read), with the client registration, token endpoint,
  scopes, resource, and `tokens` (`access_token`, `refresh_token`,
  `token_type`, `scope`, `expires_at`). The file is written `0600`.
- A stored token is replayed as `Authorization: Bearer …` unless the entry sets
  its own `Authorization` header; an expired one is refreshed first, and the TUI
  completes a pending sign-in in the background (the transcript shows
  `signed in to NAME` and the server reconnects).
- `/mcp logout NAME` deletes the entry. A `401` with no stored credentials shows
  as `needs login` in the window instead of a connection error.
- `--no-browser` prints the authorization URL instead of opening it; the
  loopback listener still finishes the flow.

## Tests

```bash
cd app
neojac test agent/skills.jac        # discovery, frontmatter, precedence, catalog
neojac test agent/session_turn.jac  # system prompt carries the catalog
neojac test agent/tools.jac         # sandbox + skill read allowance
neojac test agent/session_config.jac # mcp config sources, env expansion, specs
neojac test agent/mcp.jac           # protocol: stdio, http, prompts, resources
neojac test agent/mcp_admin.jac     # /mcp add|remove|show file editing and parsing
neojac test agent/mcp_auth.jac      # OAuth discovery, PKCE login, refresh, logout
neojac test agent/agent_tools.jac   # the skill tool: body, reference files, errors
neojac test tui/mcp.jac             # status rows, action menu, add form
neojac test ui/fuzzy.jac            # fuzzy ranking used by pickers/completion
neojac test ui/transcript.jac       # visible-window tail handling
```
