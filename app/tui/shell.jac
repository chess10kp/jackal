"""Boots, steps, renders, and shuts down the live interactive terminal shell that drives Jackal's TUI session."""

import from osprey.ui.input { InputNormalizer }
import from osprey.ui.renderer { create_renderer }
import from osprey.ui.runtime { create_session, dispose_session }
import from osprey.ui.screen { build_main_shell, install_shell_contracts }
import from osprey.ui.terminal { ProcessTerminal, Terminal, read_terminal_size }
import from osprey.ui.transcript { bind_transcript, set_follow_tail }
import sys;
import os;
import queue;
import threading;
import json;
def create_live_shell(term: Terminal | None = None) -> LiveShell;
def boot_tui(term: Terminal | None = None) -> LiveShell;
def tui_step(app: LiveShell, poll_timeout_s: float = 0.04) -> bool;
def _sync_ext_title(app: LiveShell);
def shutdown_tui(app: LiveShell);

def run_tui;
