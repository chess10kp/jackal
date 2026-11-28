# Providers, credentials and pi reuse

Jackal does not ask you to set anything up twice. If Pi is already configured on
the machine, jackal reuses that configuration and removes its own duplicate
copies of it.

## Pi's agent directory

Pi keeps everything in `<agent-dir>`, which defaults to `~/.pi/agent` and is
overridable with `PI_CODING_AGENT_DIR` (the same variable Pi itself honours).
`agent/pi_settings.jac` and `agent/pi_connect.jac` read from it:

| File | What jackal does with it |
|------|--------------------------|
| `auth.json` | Provider credentials. Merged into every lookup, so a key stored by Pi works here without copying. Pi-only providers (`cursor`, `opencode`, …) are reported but skipped. |
| `settings.json` | `defaultProvider` + `defaultModel` become the startup model when `JACKAL_MODEL` is unset. |
| `models.json` | An `openai.baseUrl` becomes `OPENAI_COMPAT_BASE` (compatible endpoints appear as models here). |
| `models-store.json` | The model ids Pi discovered per provider. `/model` lists these first, then jackal's static list, so the picker matches what Pi shows. |
| `mcp.json` | Merged into the MCP server list (see [`SKILLS-AND-MCP.md`](SKILLS-AND-MCP.md)). |

Jackal's own agent directory is `JACKAL_AGENT_DIR` (run scripts default it to
`<repo>/pi`). `PI_CODING_AGENT_DIR` and `JACKAL_AGENT_DIR` may point at the same
directory or at different ones; both are read, and jackal's own entries win when
the same provider exists in both (until the duplicate is pruned, below).

## `/connect`

```text
/connect              adopt everything pi has
/connect deepseek     adopt only that provider
```

`/connect` hydrates the environment from the merged credential set, reports what
it found and where, and **prunes duplicates**: for every provider whose
credential Pi already stores, jackal's copy in `<JACKAL_AGENT_DIR>/auth.json` is
removed. Pi is the source of truth; jackal-only entries (a key you added with
`/login` for a provider Pi does not know) are left alone.

Example report:

```text
reusing pi credentials: zai, deepseek
pi-only providers (no jackal route): cursor, opencode
removed duplicate entries from jackal's own auth.json: deepseek
pi default model: deepseek/deepseek-chat
sources: auth=~/.pi/agent/auth.json, settings=~/.pi/agent/settings.json
```

The same pruning runs once at TUI boot, so an existing duplicate disappears on
its own and leaves a one-line transcript notice:

```text
using pi credentials; dropped duplicate jackal copies: deepseek
```

Pi's ChatGPT login (the `openai` entry, which is `type: "oauth"` rather than an
API key) is copied into jackal's `<agent-dir>/openai-accounts.json` as the
active account, with the subject/email read from the access token. It is
imported on `/connect` and on startup, so `openai/*` models work without
`/login openai`. `/connect` verifies it and says which case you are in:

```text
imported pi's ChatGPT login (openai): verified — openai/* models work without /login openai
imported pi's ChatGPT login (openai) but it is not usable: HTTP Error 400 … — sign in again with `pi` and rerun /connect, or use /login openai
```

ChatGPT-plan tokens are sent to the endpoint Pi uses
(`chatgpt.com/backend-api/codex/responses`, with `chatgpt-account-id`,
`originator: pi`), not `api.openai.com/v1/responses`; API-key credentials keep
using the public endpoint. A plan token whose refresh token OpenAI rejects
cannot be repaired on this side — re-run `pi` and sign in.

If no Pi configuration exists, `/connect` says so and prints the path it looked
at; nothing is created.

## `/login`

`/login` lists providers with `✓` for the ones that already have a credential,
counting Pi's. Asking to log in to a provider Pi already covers does not prompt
for a key — it reports that the connection comes from Pi (with the path) and
leaves it alone. Use `/login PROVIDER` again only when you want a jackal-local
key; `/logout PROVIDER` removes jackal's copy, and Pi's credential then becomes
the one in effect again.

## Route gating: OpenRouter is off by default

`openrouter` is a gateway that mirrors every other provider's catalog, so it
swamps `/model` on a fresh machine and is disabled unless you opt in:

| Opt-in signal | Effect |
|---------------|--------|
| `JACKAL_ENABLE_OPENROUTER=1` | Enables the route explicitly (`0` forces it off). |
| `OPENROUTER_API_KEY` set | Enables it — you already configured it. |
| An OpenRouter credential in `auth.json` (yours or Pi's) | Enables it. |

While disabled, `catalog_models("openrouter")` returns nothing, the catalog
refresh and `/model` completion skip the route, and `/login` does not offer it.
Explicitly selecting `openrouter/<vendor>/<model>` with a key present still
works — that key is itself an opt-in.

## Startup model resolution

`get_model()` resolves in this order:

1. `JACKAL_MODEL`, when set.
2. Pi's `defaultProvider` + `defaultModel` from `<agent-dir>/settings.json`, when
   that provider maps to a route jackal can use.
3. The first available non-gateway provider that has a credential and models —
   `deepseek/*`, `zai/*`, `openai_compat/*`, in route order.
4. OpenRouter's historical default (`openrouter/anthropic/claude-sonnet-5`) when
   the route is enabled.
5. `openai/gpt-5` — usable once you sign in with ChatGPT (`/login openai`) or
   `/connect` adopts Pi's ChatGPT login.

## Environment variables

| Variable | Purpose |
|----------|---------|
| `PI_CODING_AGENT_DIR` | Pi's agent directory to reuse (default `~/.pi/agent`). |
| `JACKAL_AGENT_DIR` | Jackal's own agent directory (`auth.json`, skills, MCP, frecency). |
| `JACKAL_ENABLE_OPENROUTER` | `1` turns the OpenRouter gateway on, `0` keeps it off. |
| `OPENROUTER_API_KEY`, `DEEPSEEK_API_KEY`, `ZAI_API_KEY`, `OPENAI_API_KEY` | Per-provider credentials; also hydrated from `auth.json`. |
| `OPENAI_COMPAT_BASE` | Base URL for the `openai_compat` route; falls back to Pi's `models.json`. |

## Tests

- `agent/pi_settings.jac` — pi settings/`models.json` parsing, default-model
  selection, the "unknown provider is ignored" case.
- `agent/pi_connect.jac` — adoption, duplicate pruning (jackal-only entries
  survive), missing-configuration reporting, `pi_connected`.
- `agent/llm.jac` — the OpenRouter opt-in gate and an empty catalog while
  disabled.

The `e2e` harness points both `JACKAL_AGENT_DIR` and `PI_CODING_AGENT_DIR` at
per-test sandbox directories, so tests never see the developer's real keys.
