"""Live shell runtime handling terminal resizes and streaming assistant replies from background worker threads."""

import from osprey.ui.renderer { create_renderer }
import from osprey.ui.screen { shell_resize }
import threading;
import queue;
import time;

def _apply_resize(app: LiveShell, columns: int, rows: int);
def _begin_assistant_reply(app: LiveShell, user_text: str, model_text: str = "");

def _finish_stream(app: LiveShell, final_body: str);

def _tick_stream(app: LiveShell);

def _interrupt_turn(app: LiveShell);
