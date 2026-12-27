#!/usr/bin/env python3
"""Reject code that is unsafe on neojac 0.8 but that the compiler accepts.

1. Threads. Jackal's shared state is guarded by one lock (`app/agent/sync.jac`).
   The compiler does not check what a Thread subclass runs, so every thread must
   start through `start_session_thread`, and every wait must release the lock.
2. Snapshots. In a program that imports `threading`, `list(d)`, `list(d.keys())`,
   `list(d.values())`, `sorted(d)` and the same calls on a set return items the
   new list does not own once `d` has had a removal. They are freed while in use
   if `d` drops them. `[k for k in d]` is safe. Only calls written with `.keys()`
   or `.values()` can be recognised here; watch for the others in review.

Usage: scripts/session-lock-guard.py   (exit 1 if anything is found)
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

APP = Path(__file__).resolve().parent.parent / "app"
SKIP = {"plugin_host", "eco", ".jac", "node_modules"}
SYNC = {"agent/sync.jac", "agent/impl/sync.impl.jac"}
# Programs and steps that run no session threads.
SINGLE_THREADED = {"run.jac", "ui/impl/demo_live_shell.impl.jac", "e2e/impl/harness.impl.jac"}

RULES = [
    (re.compile(r"\bthreading\.(Thread|Timer|Lock|RLock|Condition|Event)\("),
     "use start_session_thread, session_lock or session_event from agent.sync"),
    (re.compile(r"\bThreadPoolExecutor\b"), "use start_session_thread from agent.sync"),
    (re.compile(r"(^|[=(\s])flow\s+[A-Za-z_]"), "use start_session_thread from agent.sync"),
    (re.compile(r"\btime\.sleep\("), "use pause from agent.sync"),
    (re.compile(r"\b(list|sorted|tuple)\((?!\[)(?:[^()]|\([^()]*\))*\.(keys|values)\(\)"),
     "copy with a comprehension: [k for k in d] or [v for v in d.values()]"),
]
WAIT = re.compile(
    r"\burlopen\(|\bsubprocess\.run\(|\.readline\(\)|\.accept\(\)|\.recv\(|\.getaddrinfo\("
    r"|\.poll_input\(|\bfcntl\.flock\([^)]*LOCK_EX\)|\.wait\(timeout="
)
RELEASED = re.compile(r"\bwith released\(\)\s*\{")


def strip_strings(line: str) -> str:
    return re.sub(r'"(?:\\.|[^"\\])*"', '""', line)


def scan(path: Path) -> list[str]:
    name = path.relative_to(APP).as_posix()
    if name in SYNC:
        return []
    found: list[str] = []
    depth = 0
    released: list[int] = []
    in_text = False
    for number, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if raw.count('"""') % 2:
            in_text = not in_text
            continue
        if in_text or raw.lstrip().startswith("sem "):
            continue
        line = strip_strings(raw)
        for rule, advice in RULES:
            if rule.search(line) and not ("pause" in advice and name.endswith(".test.jac")):
                found.append(f"app/{name}:{number}: {advice}\n    {raw.strip()}")
        if RELEASED.search(line):
            released.append(depth)
        elif WAIT.search(line) and not released and not name.endswith(".test.jac"):
            if name not in SINGLE_THREADED and '["event"].wait' not in raw:
                found.append(f"app/{name}:{number}: wait inside `with released()`\n    {raw.strip()}")
        depth += line.count("{") - line.count("}")
        while released and depth <= released[-1]:
            released.pop()
    return found


def main() -> int:
    found: list[str] = []
    for path in sorted(APP.rglob("*.jac")):
        if not SKIP.intersection(path.relative_to(APP).parts):
            found += scan(path)
    print("\n".join(found) if found else "session-lock-guard: ok")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
