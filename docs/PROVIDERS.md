# Providers and credentials

Jackal stores and reads its own credentials. It never reads, imports or changes
Pi's `auth.json`; a provider set up in Pi needs its own `/login` here.

Everything lives in Jackal's agent directory: `JACKAL_AGENT_DIR`, or `~/.jackal`
when that is unset.

| File | Contents |
|------|----------|
| `auth.json` | API keys saved by `/login PROVIDER`. |
| `openai-accounts.json` | ChatGPT sign-ins made with `/login openai` (see [`OPENAI-ACCOUNT-LOGIN.md`](../OPENAI-ACCOUNT-LOGIN.md)). |
| `models.json` | Optional. `providers.openai.baseUrl` becomes `OPENAI_COMPAT_BASE`. |

## `/login`

`/login` lists providers with `✓` for the ones that already have a credential.
`/login PROVIDER` asks for an API key and saves it, replacing any earlier one.
`/login openai` signs in with ChatGPT in the browser. `/logout PROVIDER` removes
the stored credential.

ChatGPT-plan tokens are sent to `chatgpt.com/backend-api/codex/responses`, not
`api.openai.com/v1/responses`; other tokens use the public endpoint. If OpenAI
rejects a stored refresh token, sign in again with `/login openai`.

## Pi settings that are still read

These come from Pi's agent directory (`PI_CODING_AGENT_DIR`, default
`~/.pi/agent`) and hold no provider credentials:

| File | What jackal does with it |
|------|--------------------------|
| `settings.json` | `defaultProvider` + `defaultModel` become the startup model when Jackal has its own credential for that provider. |
| `models-store.json` | Model ids Pi discovered per provider; `/model` lists these first. |
| `mcp.json` | Merged into the MCP server list (see [`SKILLS-AND-MCP.md`](SKILLS-AND-MCP.md)). |

## Route gating: OpenRouter is off by default

`openrouter` is a gateway that mirrors every other provider's catalog, so it
swamps `/model` on a fresh machine and is disabled unless you opt in:

| Opt-in signal | Effect |
|---------------|--------|
| `JACKAL_ENABLE_OPENROUTER=1` | Enables the route explicitly (`0` forces it off). |
| `OPENROUTER_API_KEY` set | Enables it — you already configured it. |
| An OpenRouter credential in Jackal's `auth.json` | Enables it. |

While disabled, `catalog_models("openrouter")` returns nothing, the catalog
refresh and `/model` completion skip the route, and the `/login` list omits it.
`/login openrouter` still works, and the saved key turns the route on.
Explicitly selecting `openrouter/<vendor>/<model>` with a key present still
works — that key is itself an opt-in.

## Startup model resolution

`get_model()` resolves in this order:

1. `JACKAL_MODEL`, when set.
2. Pi's `defaultProvider` + `defaultModel` from `<agent-dir>/settings.json`, when
   Jackal has its own credential for that provider.
3. The first available non-gateway provider that has a credential and models —
   `deepseek/*`, `zai/*`, `openai_compat/*`, in route order.
4. OpenRouter's historical default (`openrouter/anthropic/claude-sonnet-5`) when
   the route is enabled.
5. `openai/gpt-5` — usable once you sign in with ChatGPT (`/login openai`).

## Environment variables

| Variable | Purpose |
|----------|---------|
| `PI_CODING_AGENT_DIR` | Pi's agent directory for model preferences, MCP servers, skills and extensions (default `~/.pi/agent`). |
| `JACKAL_AGENT_DIR` | Jackal's own agent directory (`auth.json`, skills, MCP, frecency). |
| `JACKAL_ENABLE_OPENROUTER` | `1` turns the OpenRouter gateway on, `0` keeps it off. |
| `OPENROUTER_API_KEY`, `DEEPSEEK_API_KEY`, `ZAI_API_KEY`, `OPENAI_API_KEY` | Per-provider credentials; also hydrated from `auth.json`. |
| `OPENAI_COMPAT_BASE` | Base URL for the `openai_compat` route; falls back to Jackal's own `models.json`. |

## Tests

- `agent/auth_env.jac` — hydration from Jackal's `auth.json`, logout, and Pi's
  credentials and endpoint being ignored.
- `agent/pi_settings.jac` — default-model selection, including the "no Jackal
  credential" and "unknown provider" cases.
- `agent/llm.jac` — the OpenRouter opt-in gate and an empty catalog while
  disabled.

The `e2e` harness points both `JACKAL_AGENT_DIR` and `PI_CODING_AGENT_DIR` at
per-test sandbox directories, so tests never see the developer's real keys.
