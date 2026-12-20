"""Indexes and fuzzy-searches workspace files with frecency ranking to power @-mention completion and context pickers."""

import from osprey.ui.fuzzy { fuzzy_match }
import from osprey.ui.width { truncate_text }
import os;
import re;
import json;
import subprocess;
import time;

glob _FILE_INDEX_TTL_S: float = 5.0,
     _FILE_INDEX_LIMIT: int = 20000,
     _FILE_SEARCH_SCAN: int = 4000,
     _FILE_INDEX_CACHE: dict[str, any] = {},
     _FILE_FRECENCY_CACHE: dict[str, any] = {},
     _FILE_FRECENCY_LOADED: bool = False,
     _FILE_FRECENCY_FILE: str = "file-frecency.json";

def _git_file_list(cwd: str) -> list[str] | None;
def _index_walk(dir_path: str, base_root: str, depth: int, out: list[str]);
def _walk_file_list(cwd: str) -> list[str];
def file_index_paths(cwd: str) -> list[str];
def _frecency_path -> str;
def _load_frecency -> dict[str, any];
def _frecency_bonus(cwd: str, rel: str) -> int;
def record_file_use(cwd: str, rel: str);
def file_search(cwd: str, query: str, limit: int = 8) -> list[list[str]];
def _mention_token(app: LiveShell) -> dict[str, any] | None;
def _mention_popup_state(app: LiveShell) -> dict[str, any] | None;
def _mention_popup_rows(app: LiveShell, state: dict[str, any]) -> list[str];
def _accept_mention(app: LiveShell) -> bool;
def _dismiss_mention(app: LiveShell);

def _explorer_walk(dir_path: str, base_root: str, depth: int, out: list[str]);

def _explorer_file_entries(cwd: str) -> dict[str, list[str]];
def _skills_picker_entries(skills: list[dict[str, any]]) -> dict[str, list[str]];
def _format_mentions(paths: list[str]) -> str;
def _take_quoted_mentions(text: str) -> tuple[str, list[dict[str, any]]];
def _expand_quoted_context(cwd: str, text: str) -> str;
def _insert_into_draft(app: LiveShell, addition: str);
def _open_explorer_picker(app: LiveShell) -> str;
