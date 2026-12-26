"""Manages agent conversation sessions, including creation, persistence, and restoration of session state."""

import re;

glob _ENTRY_PREFIX_PATTERN: str = r"^[0-9a-f]{4,64}$",
     _LABEL_MAX: int = 48,
     _PREVIEW_MAX: int = 60,
     _TREE_USAGE: str = "Usage: /tree [entry] | /branch [entry] | /fork [entry] | /clone | /label [entry [text]]";

def session_tree_command(
    cwd: str, sid: str, command: str, history: list[dict[str, any]]
) -> dict[str, any];
def resolve_entry_ref(entries: list[dict[str, any]], ref: str) -> dict[str, str];
def render_session_tree(entries: list[dict[str, any]], leaf_id: str) -> str;
def branch_tips(entries: list[dict[str, any]]) -> list[str];
def tool_group_error(entries: list[dict[str, any]], leaf_id: str) -> str;
def _row_by_id(entries: list[dict[str, any]]) -> dict[str, dict[str, any]];
def _children_of(entries: list[dict[str, any]]) -> dict[str, list[str]];
def _text_of(content: any) -> str;
def _preview(row: dict[str, any]) -> str;
def _restored(
    history: list[dict[str, any]], entries: list[dict[str, any]], leaf_id: str
) -> list[dict[str, any]];
def _navigate_target(entries: list[dict[str, any]], target_id: str) -> dict[str, str];
def _moved(
    cwd: str,
    sid: str,
    history: list[dict[str, any]],
    entries: list[dict[str, any]],
    leaf_id: str,
    message: str,
    editor: str,
) -> dict[str, any];
def _tree_cmd(cwd: str, sid: str, arg: str, history: list[dict[str, any]]) -> dict[str, any];
def _branch_cmd(cwd: str, sid: str, arg: str, history: list[dict[str, any]]) -> dict[str, any];
def _fork_cmd(cwd: str, sid: str, arg: str, history: list[dict[str, any]]) -> dict[str, any];
def _clone_cmd(cwd: str, sid: str, history: list[dict[str, any]]) -> dict[str, any];
def _label_cmd(cwd: str, sid: str, arg: str, history: list[dict[str, any]]) -> dict[str, any];
