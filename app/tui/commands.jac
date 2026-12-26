"""Slash command dispatch, session resume, extension UI modals, and the interactive MCP server manager window."""

import from osprey.ui.transcript { apply_transcript_revision }
import os;
import threading;
import queue;
def _show_history(app: LiveShell, msgs: list[dict[str, any]]);
def _show_tree_action(app: LiveShell, action: dict[str, any]);
def _resume_session(app: LiveShell, sid: str) -> str;
def _run_slash(app: LiveShell, line: str) -> str;
def _ui_open_modal(app: LiveShell, rec: dict[str, any]) -> bool;
def _ui_settle(app: LiveShell, value: any, use_cancel: bool = False);
def _run_ext_command_async(app: LiveShell, name: str, args: str) -> str;

def _handle_ui_modal_key(app: LiveShell, key: str);
def _tick_ui_modal(app: LiveShell);
def _mcp_current_specs -> dict[str, list[str]];

def _mcp_window_refresh(app: LiveShell, win: any);

def _mcp_window_action(app: LiveShell, win: any, action: str) -> str;
def _mcp_window_key(app: LiveShell, win: any, key: str) -> bool;
def _tick_mcp_login(app: LiveShell);
def _mcp_show_with_status(name: str) -> str;
def _mcp_status_of(name: str) -> dict[str, any];
def _mcp_add_report(app: LiveShell, args: str) -> str;
def _mcp_remove_report(app: LiveShell, name: str) -> str;
def _mcp_server_at(win: any) -> str;
def _mcp_action_for(app: LiveShell, win: any) -> str;
def _mcp_run_selected_action(app: LiveShell, win: any, action: str) -> str;
def _mcp_wizard_payload(name: str) -> dict[str, any];
def _mcp_wizard_rows(payload: dict[str, any]) -> list[str];
def _mcp_wizard_action(app: LiveShell, win: any, action: str) -> str;
def _mcp_wizard_advance(app: LiveShell, win: any, payload: dict[str, any]) -> str;
def _mcp_login_report(app: LiveShell, name: str, no_browser: bool) -> str;
def _open_mcp_window(app: LiveShell) -> str;
