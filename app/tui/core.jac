import os;
import time;

def _rule(width: int, ch: str = "─") -> str;

def _meter(value: float, width: int) -> str;

def _pad_to(text: str, width: int) -> str;

def _justify(left: str, right: str, width: int) -> str;

def _cwd_label -> str;

def _mode_badge(mode: str) -> str;

def _busy(app: LiveShell) -> bool;

def _brand(app: LiveShell) -> str;

def _busy_chip(app: LiveShell) -> str;

def _header_lines(app: LiveShell) -> list[str];

def _welcome_lines(app: LiveShell) -> list[str];

def _next_id(app: LiveShell) -> str;

def _commit_messages(app: LiveShell);

def _push_turn(app: LiveShell, role: str, body: str) -> str;

def _rewrite_turn(app: LiveShell, message_id: str, role: str, body: str);
def _finish_turn(app: LiveShell, message_id: str, role: str, body: str);

def _install_layout(app: LiveShell);
def _prompt_prefix(mode: str) -> str;

def _prompt_lines(app: LiveShell) -> list[str];
def _scroll_transcript(app: LiveShell, delta: int);
def _scroll_transcript_page(app: LiveShell, direction: int);
def _scroll_transcript_prompt(app: LiveShell, direction: int);
def _scroll_transcript_top(app: LiveShell);
def _scroll_transcript_bottom(app: LiveShell);
def _transcript_following(app: LiveShell) -> bool;
