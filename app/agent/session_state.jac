"""Process-wide session state: conversation history, model and thinking settings, turn stats, and plugin/MCP status."""

import os;
import json;
import queue;

obj SessionPlugins {
    has session_id: str = "session",
        cwd: str = "",
        bridge: any = None,
        reg: any = None,
        decls: list[any] = [],
        loaded: int = 0,
        total: int = 0,
        ready: bool = True,
        phase: str = "idle",
        detail: str = "",
        t_interactive: float = 0.0,
        t_ext_ready: float = 0.0,
        prompt_queue: list[str] = [],
        warm_future: Task[None] | None = None,
        wait_budget_s: float = 5.0,
        commands: dict[str, any] = {},
        interactive_ui: bool = False,
        active_cancel: any = None,
        mcp_clients: dict[str, McpClient] = {},
        mcp_specs: dict[str, dict[str, any]] = {},
        mcp_read_only: dict[str, list[str]] = {},
        mcp_owned: dict[str, str] = {},
        mcp_tools: int = 0,
        mcp_status: dict[str, dict[str, any]] = {},
        mcp_notices: list[str] = [],
        resource_notes: list[str] = [],
        project_trusted: bool = False,
        trust_detail: str = "",
        session_mode: str = "",
        turn_active: bool = False,
        session_name: str = "",
        session_entries_sent: int = -1;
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
     cli_overrides: dict[str, any] = {},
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
