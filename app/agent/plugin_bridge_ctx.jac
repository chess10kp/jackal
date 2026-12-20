"""Builds the static, session, and live context payloads sent to plugins, including mode, theme, and session state."""

import os;

def current_mode -> str;
def _system_prompt_text -> str;
def _context_usage_block -> dict[str, any];
def theme_state -> dict[str, any];
def bridge_ctx_static -> dict[str, any];
def bridge_ctx_session -> dict[str, any];
def bridge_ctx_session_dirty -> dict[str, any];
def session_name -> str;
def set_session_name_state(name: str);
def bridge_ctx_live -> dict[str, any];
