#!/usr/bin/env python3
"""Keep Node out of the harness build.

The harness (`app/tui/shell.jac` -> jackal-tui, `app/main.jac` -> jackal) and
everything it wires must stay pure Jac. JavaScript is reached only at runtime,
in a separate process, from `app/plugin_host/`; that directory is the single
place Node lives and it is never part of a Jac build.

Measured on this VM, for the same tiny program:

    pure Jac                    8.9 s    395 MB peak RSS    1.35 MB binary
    + one `import from "x.mjs"`  95 s   1850 MB peak RSS     141 MB binary

So a single stray npm or .mjs import in the harness graph makes the build an
order of magnitude slower, five times hungrier and a hundred times larger.

Usage: scripts/no-node-in-harness.py [--json]   (from the repo root)
       JACKAL_HARNESS_APP=<dir> to scan somewhere else (for tests)
Exit status 1 if any Jac module imports JavaScript, npm or a native package.
"""

from __future__ import annotations

import json
import os
import re
import sys

APP = os.environ.get("JACKAL_HARNESS_APP") or os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "app"
)

IMPORT = re.compile(r'^\s*import\s+from\s+"([^"]+)"', re.MULTILINE)

JS_SPEC = re.compile(r"\.(mjs|cjs|js|jsx|ts|mts|cts|tsx)$", re.IGNORECASE)


def is_local(spec: str) -> bool:
    return spec.startswith(".") or spec.startswith("/")


def is_builtin(spec: str) -> bool:
    """Node built-ins: `node:x` and the bare names Node also accepts."""
    if spec.startswith("node:"):
        return True
    return spec in {
        "assert", "buffer", "child_process", "crypto", "events", "fs", "http",
        "https", "module", "net", "os", "path", "process", "readline", "stream",
        "string_decoder", "timers", "tty", "url", "util", "vm", "zlib",
    }


def classify(spec: str) -> str | None:
    if is_local(spec):
        return "javascript-module" if JS_SPEC.search(spec) else None
    if is_builtin(spec):
        return "node-builtin"
    if JS_SPEC.search(spec):
        return "javascript-module"
    if spec.startswith("npm:") or spec.startswith("git:") or spec.startswith("file:"):
        return "package"
    return "package"


def scan() -> list[dict]:
    findings: list[dict] = []
    for dirpath, dirnames, filenames in os.walk(APP):
        dirnames[:] = [d for d in dirnames if d not in {".jac", "node_modules", "plugin_host"}]
        for name in sorted(filenames):
            if not name.endswith(".jac"):
                continue
            path = os.path.join(dirpath, name)
            try:
                text = open(path, encoding="utf-8", errors="replace").read()
            except OSError as exc:
                findings.append({"file": path, "line": 0, "spec": "", "kind": "unreadable", "why": str(exc)})
                continue
            for match in IMPORT.finditer(text):
                spec = match.group(1)
                kind = classify(spec)
                if kind is None:
                    continue
                line = text[: match.start()].count("\n") + 1
                findings.append(
                    {
                        "file": os.path.relpath(path, os.path.dirname(APP)),
                        "line": line,
                        "spec": spec,
                        "kind": kind,
                        "why": why(kind),
                    }
                )
    return findings


def why(kind: str) -> str:
    if kind == "node-builtin":
        return "a Node built-in links Node into the harness build"
    if kind == "javascript-module":
        return "a JavaScript module links Node into the harness build"
    return "an npm/native package links its runtime into the harness build"


def main() -> int:
    findings = scan()
    as_json = "--json" in sys.argv[1:]
    if as_json:
        print(json.dumps({"findings": findings, "ok": not findings}, indent=1))
    elif findings:
        print("Node found in the harness build graph:", file=sys.stderr)
        for item in findings:
            print(
                f"  {item['file']}:{item['line']}: import from \"{item['spec']}\""
                f"  -- {item['why']}",
                file=sys.stderr,
            )
        print(
            "\nMeasured cost of a single such import: build 8.9 s -> 95 s, peak RSS"
            "\n395 MB -> 1850 MB, binary 1.35 MB -> 141 MB."
            "\nReach JavaScript at runtime instead: app/plugin_host/ (a separate"
            "\nprocess, never part of a Jac build).",
            file=sys.stderr,
        )
    else:
        print("harness is Node-free: no Jac module imports JavaScript or a package")
    return 0 if not findings else 1


if __name__ == "__main__":
    sys.exit(main())
