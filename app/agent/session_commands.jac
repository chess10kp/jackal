"""Session-facing API for chat history, turn cancellation, plugin commands and shortcuts, and JSON event output."""

import sys;
import json;
import os;

def get_history -> list[dict[str, any]];
def restore_history(msgs: list[dict[str, any]]);

def set_current_session_id(sid: str);
def session_action(line: str) -> dict[str, any] | None;
def cancel_active_turn -> bool;
def list_commands -> dict[str, any];
def run_command(name: str, args: str = "") -> str;
def run_extension_shortcut(key: str) -> str;
def list_extension_shortcuts -> dict[str, any];
def list_extension_labels -> dict[str, any];
def json_event(kind: str, data: dict[str, any]);
