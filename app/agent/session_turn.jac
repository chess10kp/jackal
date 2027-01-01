"""Runs one agent turn, with events and compaction."""

import sys;
import os;
import time;

def render_event(kind: str, data: dict[str, any]);

def compaction_cut(msgs: list[dict[str, any]], keep_tail: int, floor: int = 0) -> int;
def compact_history(force: bool = False) -> dict[str, any];
def _maybe_auto_compact;
def compact_now -> str;
def _ensure_system_prompt;

def _turn_store -> ConversationStore | None;
def recover_interrupted;
def admit_turn(max_iters: int = 0) -> CodingSession;
def run_turn(
    message: str, on_event: any = render_event, max_iters: int = 0, session: CodingSession | None = None
) -> str;
