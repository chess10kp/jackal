"""Drives an isolated Jackal process and times complete terminal updates."""

import from osprey.ui.emulated_terminal { EmulatedTerminal }
import codecs;
import errno;
import fcntl;
import os;
import pty;
import select;
import struct;
import subprocess;
import termios;
import time;

glob FRAME_END: str = "\x1b[?2026l";

obj Driver {
    has sb: Sandbox,
        binary: str,
        samples: dict[str, list[float]],
        term: EmulatedTerminal = EmulatedTerminal(),
        proc: any = None,
        fd: int = -1,
        decoder: any = None,
        pending: str = "",
        received: float = 0.0;

    def environment -> dict[str, str];
    def text -> str;
    def start(steps: list[dict[str, any]], cols: int = 140, rows: int = 40);
    def _read(deadline: float, label: str) -> bytes;
    def _frame(label: str, matches: Callable, started: float);
    def send(keys: str, label: str, matches: Callable);
    def resize(cols: int, rows: int, matches: Callable);
    def close_cleanly;
    def cleanup;
}
