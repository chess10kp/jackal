"""The tool-calling loop: retries, cancellation, result caps and hooks."""

import json;
import os;

glob PARALLEL_SAFE_TOOLS: set[str] = {
    "read_file", "list_dir", "glob", "grep", "web_search", "web_fetch", "skill", "subagent"
}, MAX_PARALLEL_TOOLS: int = 4;

def _is_parallel_safe(name: str) -> bool;
def _call_name(call: any) -> str;
def _parallel_groups(tool_calls: list[dict[str, any]]) -> list[list[dict[str, any]]];
def _run_tool_group(preps: list[dict[str, any]], execute: any);
def _record_tool_group(
    preps: list[dict[str, any]],
    messages: list[dict[str, any]],
    bridge: any,
    on_event: any,
);

def _tool_defs(specs: list[ToolSpec]) -> list[dict[str, any]];

def _find_spec(specs: list[ToolSpec], name: str) -> ToolSpec | None;

def _is_transient_error(message: str) -> bool;

def _cap_tool_result(result: any) -> str;
def _fixes_enabled -> bool;
def _mask_old_tool_results(messages: list[dict[str, any]], keep: int = 4) -> list[dict[str, any]];
def _notify_message_end(bridge: any, message: dict[str, any]);
def _notify_message_start(bridge: any, message: dict[str, any]);
def _append_message(messages: list[dict[str, any]], message: dict[str, any], bridge: any);
def react_loop(
    messages: list[dict[str, any]],
    specs: list[ToolSpec],
    transport: Transport,
    on_event: any,
    max_iters: int = 30,
    reg: ToolRegistry | None = None,
    bridge: any = None,
    max_retries: int = 2,
    cancel: TurnCancel | None = None,
) -> str;
