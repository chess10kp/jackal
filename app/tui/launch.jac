"""Starts the Jackal terminal UI after checking that it runs on a real TTY."""

import os;
import sys;

with entry:__main__ {
    if not sys.stdin.isatty() or not sys.stdout.isatty() {
        print("jackal tui needs a real TTY.");
        raise SystemExit(1);
    }
    run_tui();
    sys.stdout.flush();
    os._exit(0);
}
