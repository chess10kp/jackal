"""Header, prompt, transcript turns, layout and scrolling."""

import from osprey.ui.layout { LayoutSpec, fill_axis, fixed_axis }
import from osprey.ui.renderer { set_node_contract }
import from osprey.ui.screen { configure_main_shell_layout }
import from osprey.ui.transcript { TranscriptMessage, apply_transcript_revision, scroll_bottom, scroll_lines, scroll_page, scroll_prompt, scroll_state, scroll_top }
import from osprey.ui.width { display_width, truncate_text }
import os;
import time;

def _rule(width: int, ch: str = "─") -> str;

def _meter(value: float, width: int) -> str;

def _pad_to(text: str, width: int) -> str;

def _justify(left: str, right: str, width: int) -> str;

def _cwd_label -> str;


def _busy(app: LiveShell) -> bool;

def _brand(app: LiveShell) -> str;

def _busy_chip(app: LiveShell) -> str;

def _header_lines(app: LiveShell) -> list[str];

def _welcome_lines(app: LiveShell) -> list[str];

def _next_id(app: LiveShell) -> str;

def _commit_messages(app: LiveShell);

def _append_turn(app: LiveShell, role: str, body: str) -> str;
def _show_history(app: LiveShell, msgs: list[dict[str, any]]);
def _push_turn(app: LiveShell, role: str, body: str) -> str;

def _rewrite_turn(app: LiveShell, message_id: str, role: str, body: str);
def _finish_turn(app: LiveShell, message_id: str, role: str, body: str);

def _install_layout(app: LiveShell);

def _prompt_lines(app: LiveShell) -> list[str];
def _scroll_transcript(app: LiveShell, delta: int);
def _scroll_transcript_page(app: LiveShell, direction: int);
def _scroll_transcript_prompt(app: LiveShell, direction: int);
def _scroll_transcript_top(app: LiveShell);
def _scroll_transcript_bottom(app: LiveShell);
def _transcript_following(app: LiveShell) -> bool;
