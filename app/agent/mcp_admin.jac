"""Manages MCP server configs across global and project scopes: reading, writing, adding, removing, and listing servers."""

import json;
import os;
import re;
import shlex;

glob MCP_SCOPE_GLOBAL: str = "global",
     MCP_SCOPE_PROJECT: str = "project",
     MCP_NAME_PATTERN: str = "^[A-Za-z0-9_-]+$";

def mcp_scope_path(scope: str, cwd: str = "") -> str;
def mcp_read_config(path: str) -> dict[str, any];
def mcp_write_config(path: str, cfg: dict[str, any]) -> bool;
def mcp_config_servers(path: str) -> dict[str, any];
def mcp_config_paths(cwd: str = "") -> list[str];
def mcp_put_server(scope: str, name: str, serv: dict[str, any], cwd: str = "") -> str;
def mcp_drop_server(name: str, cwd: str = "") -> list[str];
def mcp_server_origin(name: str, cwd: str = "") -> str;
def mcp_name_valid(name: str) -> bool;
def mcp_parse_add(args: str) -> dict[str, any];
def mcp_add(args: str, cwd: str = "") -> str;
def mcp_remove(name: str, cwd: str = "") -> str;
def mcp_show(name: str, cwd: str = "") -> str;
def mcp_list_text(cwd: str = "") -> str;
def mcp_add_usage -> str;
