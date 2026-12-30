# ChatGPT sign-in

Jackal uses the Codex browser sign-in flow. If you used an older Jackal release, sign in once with `/login openai`. Jackal leaves `openai-accounts.json` untouched. It does not import credentials from OMP, Codex or Pi.

1. Run `./bin/jackal`, then `/login openai`. If you see saved accounts, selecting a row switches accounts. Choose **Authorize selected account again** to renew access, or `/login openai new` to add another account.
2. Approve access in the browser. If the browser does not open, use the sign-in URL shown in Jackal. The browser returns to `http://localhost:1455/auth/callback` (1457 if 1455 is busy).
3. If the browser cannot reach Jackal, copy the final localhost URL from the address bar into the masked **LOGIN** box and press Enter. Never paste that URL into chat or share it. Esc cancels sign-in. A pending login expires after five minutes.
4. After Jackal reports a successful sign-in, choose an `openai/` model with `/model` and send a message. If the server rejects the model, choose another from the account catalog.

`/logout openai` clears local tokens for the active account and attempts remote revocation. API keys for compatible endpoints belong under `openai_compat`.

## Credentials and requests

Jackal uses PKCE and a fresh state per browser attempt. It exchanges the code directly with `https://auth.openai.com/oauth/token` over HTTPS. Token claims identify the user and workspace for routing; Jackal does not independently verify JWT signatures. The Codex service authorizes each request.

Credentials live in `codex-accounts.json` under `JACKAL_AGENT_DIR` (default `~/.jackal`). Never share or commit this file. Writes are atomic with mode `0600`. Refreshes hold a cross-process file lock while exchanging and saving rotating credentials. A turn retains its selected account even if you switch accounts.

Jackal uses `https://chatgpt.com/backend-api/codex/models` and `/responses` with the workspace header and streaming enabled. A 401 before streaming triggers one refresh and retry. A second 401 is reported, not retried indefinitely. A token refresh failure is reported separately from a rejected model request.
