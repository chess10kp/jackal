"""Claude Pro/Max sign-in: PKCE code flow, auth.json storage and token refresh."""

import os;
import json;
import base64;
import hashlib;
import secrets;
import urllib.parse;
import urllib.request;
import urllib.error;

glob ANTHROPIC_PROVIDER: str = "anthropic",
     ANTHROPIC_CLIENT_ID: str = "9d1c250a-e61b-44d9-88ed-5944d1962f5e",
     ANTHROPIC_AUTHORIZE_URL: str = "https://claude.ai/oauth/authorize",
     ANTHROPIC_TOKEN_URL: str = "https://api.anthropic.com/v1/oauth/token",
     ANTHROPIC_REFRESH_URL: str = "https://platform.claude.com/v1/oauth/token",
     ANTHROPIC_CALLBACK_PORT: int = 54545,
     ANTHROPIC_CALLBACK_PATH: str = "/callback",
     ANTHROPIC_LOGIN_SCOPES: list[str] = [
         "org:create_api_key",
         "user:profile",
         "user:inference",
         "user:sessions:claude_code",
         "user:mcp_servers",
         "user:file_upload",
     ],
     ANTHROPIC_REFRESH_SCOPES: list[str] = [
         "user:profile",
         "user:inference",
         "user:sessions:claude_code",
         "user:mcp_servers",
         "user:file_upload",
         "user:plugins",
     ],
     ANTHROPIC_REFRESH_WINDOW_MS: int = 300000,
     ANTHROPIC_API_VERSION: str = "2023-06-01",
     ANTHROPIC_OAUTH_BETAS: str = "claude-code-20250219,oauth-2025-04-20",
     _anthropic_guard: any = session_lock();

def anthropic_redirect_uri -> str;

def anthropic_begin -> dict[str, str];

def anthropic_parse_pasted(pasted: str, expected_state: str) -> tuple[str, str];

def anthropic_finish(attempt: dict[str, str], pasted: str) -> str;

def anthropic_headers -> dict[str, str];

def _anthropic_post(url: str, body: dict[str, any]) -> dict[str, any];

def _anthropic_record(tokens: dict[str, any], previous: dict[str, any], login: bool) -> dict[str, any];

def _anthropic_refresh_scope(stored: str) -> str;

def _anthropic_refresh(cred: dict[str, any]) -> dict[str, any];
