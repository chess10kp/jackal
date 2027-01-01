"""Process-wide session state: history, model settings, tools and MCP servers."""

import os;
import json;
import queue;

obj SessionPlugins {
    has session_id: str = "session",
        cwd: str = "",
        reg: any = None,
        turn: any = None,
        mcp_clients: dict[str, McpClient] = {},
        mcp_specs: dict[str, dict[str, any]] = {},
        mcp_read_only: dict[str, list[str]] = {},
        mcp_owned: dict[str, str] = {},
        mcp_tools: int = 0,
        mcp_status: dict[str, dict[str, any]] = {},
        mcp_notices: list[str] = [];
}

glob _steering: any = queue.Queue(),
     _follow_ups: any = queue.Queue();

def enqueue_turn_input(text: str, follow_up: bool);
def take_steering -> str;
def take_next_input -> str;
def clear_turn_inputs;

glob history: list[dict[str, any]] = [],
     show_stats: bool = True,
     model: str = os.environ.get("JACKAL_MODEL", ""),
     thinking_level: str = "",
     max_turns: int = 30,
     plugins: SessionPlugins = SessionPlugins(),
     _t0: float = 0.0,
     _n_tools: int = 0,
     _model_prefs: dict[str, any] = {},
     _model_prefs_loaded: bool = False,
     _default_model: str = "",
     _default_model_loaded: bool = False;

def set_model_state(name: str);

def get_model_state -> str;

def set_thinking_level_state(level: str);

def get_thinking_level_state -> str;

def set_max_turns_state(n: int);

def get_max_turns_state -> int;

def reset_turn_stats(t0: float);

def bump_tool_count;
def adopt_model_prefs(raw: dict[str, any]);
