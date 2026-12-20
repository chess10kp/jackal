"""Routes key and host input events for the live shell, handling picker navigation, history, editing, and ticks."""

import from osprey.ui.editor { editor_backspace, editor_delete_forward, editor_history_next, editor_history_prev, editor_kill_to_end, editor_kill_to_start, editor_kill_word_left, editor_kill_word_right, editor_move_end, editor_move_home, editor_move_left, editor_move_right, editor_move_word_left, editor_move_word_right, editor_transpose, editor_yank }
import from osprey.ui.input { HostEvent, KeyEvent, PasteEvent, TextEvent, coalesce_events }
import from osprey.ui.screen { shell_insert_text, shell_submit }
import from osprey.ui.transcript { set_follow_tail }
import os;
import queue;

def _handle_picker_key(app: LiveShell, key: str);
def _history_up(app: LiveShell);

def _history_down(app: LiveShell);
def _tick_cmd(app: LiveShell);
def _tick_app(app: LiveShell);

def _handle_key(app: LiveShell, key: str);

def _handle_host_events(app: LiveShell, events: list[HostEvent]);
