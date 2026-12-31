"""Resizes the shell and streams replies from a turn's thread."""

import from osprey.ui.renderer { create_renderer }
import from osprey.ui.screen { shell_resize }
import queue;
import time;

def _apply_resize(app: LiveShell, columns: int, rows: int);
def _begin_assistant_reply(app: LiveShell, user_text: str, model_text: str = "");

def _finish_stream(app: LiveShell, final_body: str);

def _seal_segment(app: LiveShell, marker: str = "");

def _tick_stream(app: LiveShell);

def _interrupt_turn(app: LiveShell);

def _queue_turn_input(app: LiveShell, text: str, follow_up: bool);

def _clear_queued_inputs(app: LiveShell);

def _start_next_queued(app: LiveShell) -> bool;
def _tick_jobs(app: LiveShell);
