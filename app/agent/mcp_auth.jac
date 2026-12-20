"""Manages MCP server OAuth logins, token storage, refresh, and auth headers persisted in mcp-auth.json."""

import base64;
import hashlib;
import json;
import os;
import re;
import secrets;
import socket;
import threading;
import time;
import urllib.error;
import urllib.parse;
import urllib.request;
import webbrowser;

glob MCP_AUTH_FILE: str = "mcp-auth.json",
     MCP_OAUTH_TIMEOUT_S: float = 30.0,
     MCP_LOGIN_STATE: dict[str, dict[str, any]] = {};

def mcp_auth_path -> str;
def mcp_auth_key(name: str, url: str) -> str;
def mcp_auth_load -> dict[str, any];
def mcp_auth_save(store: dict[str, any]) -> bool;
def mcp_auth_find(name: str, url: str = "") -> tuple[str, dict[str, any]];
def mcp_auth_state(name: str, url: str = "") -> dict[str, any];
def mcp_auth_put(name: str, url: str, state: dict[str, any]) -> bool;
def mcp_auth_clear(name: str) -> int;
def mcp_auth_tokens(name: str, url: str = "") -> dict[str, any];
def mcp_auth_header(name: str, url: str = "") -> str;
def mcp_auth_expired(tokens: dict[str, any]) -> bool;
def mcp_auth_refresh(name: str, url: str = "") -> str;
def _mcp_token_exchange(endpoint: str, form: dict[str, str]) -> dict[str, any];
def _mcp_store_tokens(name: str, url: str, raw: dict[str, any], state: dict[str, any]) -> bool;
def _mcp_tokens_from(raw: dict[str, any]) -> dict[str, any];
def mcp_http_get_json(url: str, headers: dict[str, str], timeout_s: float) -> dict[str, any];
def mcp_http_post_json(
    url: str, body: dict[str, any], headers: dict[str, str], timeout_s: float
) -> dict[str, any];
def mcp_probe_auth(url: str, timeout_s: float = MCP_OAUTH_TIMEOUT_S) -> dict[str, any];
def mcp_oauth_metadata(url: str, timeout_s: float = MCP_OAUTH_TIMEOUT_S) -> dict[str, any];
def mcp_login_begin(name: str, url: str, open_browser: bool = True, timeout_s: float = 300.0) -> dict[
    str, any
];
def mcp_login_poll(name: str) -> dict[str, any];
def mcp_login_pending -> list[str];
def mcp_login_blocking(
    name: str, url: str, open_browser: bool = True, timeout_s: float = 300.0
) -> str;
def mcp_logout(name: str) -> str;
