"""Starts the Jackal terminal UI after checking that it runs on a real TTY."""

import os;
import sys;

with entry:__main__ {
    if len(sys.argv) > 1 {
        arg = sys.argv[1];
        if len(sys.argv) == 2 and arg in ("--version", "-V") {
            print("jackal 0.2.1");
        } elif len(sys.argv) == 2 and arg in ("--help", "-h") {
            print("Usage: jackal [--help | --version]");
            print("Run without arguments to open the interactive terminal. Type / for commands.");
            print("  -h, --help      Show this help");
            print("  -V, --version   Show the installed version");
            print("Environment: JACKAL_MODEL, JACKAL_THINKING, JACKAL_MAX_TURNS, JACKAL_AGENT_DIR");
        } else {
            print("Unsupported arguments. Run jackal --help for usage.", file=sys.stderr);
            raise SystemExit(2);
        }
        sys.stdout.flush();
        os._exit(0);
    }
    if not sys.stdin.isatty() or not sys.stdout.isatty() {
        print("jackal tui needs a real TTY.");
        raise SystemExit(1);
    }
    run_tui();
    sys.stdout.flush();
    os._exit(0);
}
