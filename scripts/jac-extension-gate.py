#!/usr/bin/env python3
"""Fail fast: a native Jac extension may not depend on JavaScript.

A Jac extension is compiled into the harness on its own, with no Node in the
build. Anything that pulls the JS value model back in defeats that:

  import from js { ... }                     the JS runtime (js_array, js_truthy,
                                             js_method, js_item, js_promise ...)
  import from "node:x" (or a bare builtin)   links Node into the binary
  import from "<npm package>"                links that package's runtime
  import from "@earendil-works/pi-tui"       the component ABI, a non-goal
  import from "@earendil-works/pi-agent-*"   Pi's own runtime, not ours

Measured cost of one such import in a build (same tiny program):

  pure Jac    8.9 s    395 MB peak RSS    1.35 MB binary
  + JS link  95 s   1850 MB peak RSS     141 MB binary

There is no partial support here and no silent degradation: an extension that
needs any of the above is refused whole, with the construct named, so the author
knows it must be rewritten (or run as a .ts extension through the sidecar, which
is a separate process and links nothing into the harness).

Usage: scripts/jac-extension-gate.py <path.jac|dir>...
       scripts/jac-extension-gate.py --json <path>...
Exit status 1 if anything is refused, and everything refused is listed.
"""

from __future__ import annotations

import json
import os
import re
import sys

IMPORT = re.compile(
    r'^\s*import\s+(?:from\s+(?:"([^"]+)"|([A-Za-z_][\w.]*))|([A-Za-z_][\w.]*)\s*;)',
    re.MULTILINE,
)

NODE_BUILTINS = {
    "assert", "buffer", "child_process", "crypto", "events", "fs", "http",
    "https", "module", "net", "os", "path", "process", "readline", "stream",
    "string_decoder", "timers", "tty", "url", "util", "vm", "zlib",
}

# Runtime modules a native extension may import: the language's own stdlib and the
# C ABI (`dl` opens a library at run time; nothing is linked).
BARE_ALLOWED = {"dl", "sys", "os", "io", "time", "math", "json", "re", "random", "subprocess"}

REFUSED_PACKAGES = {
    "@earendil-works/pi-tui": "Pi's component ABI is a documented non-goal",
    "@earendil-works/pi-agent-core": "Pi's agent runtime is not ours to link",
    "@earendil-works/pi-ai": "Pi's model runtime is not ours to link",
    "@earendil-works/pi-mcp": "Pi's MCP client is not ours to link",
    "@earendil-works/pi-coding-agent": "the harness supplies pi/ctx; an extension imports nothing from Pi",
}


def verdict(spec: str) -> str | None:
    if spec == "js":
        return "the JavaScript value model (js_array, js_truthy, js_method, ...) needs Node linked in"
    if spec in BARE_ALLOWED:
        return None
    if spec.startswith("node:") or spec in NODE_BUILTINS:
        return "a Node built-in needs Node linked in"
    for pkg, why in REFUSED_PACKAGES.items():
        if spec == pkg or spec.startswith(pkg + "/"):
            return why
    if spec.startswith(".") or spec.startswith("/"):
        return None
    return "an npm package links its runtime into the extension binary"


def sources(paths: list[str]) -> list[str]:
    out: list[str] = []
    for path in paths:
        if os.path.isdir(path):
            for dirpath, dirnames, filenames in os.walk(path):
                dirnames[:] = [d for d in dirnames if d not in {".jac", "node_modules"}]
                out.extend(
                    os.path.join(dirpath, name)
                    for name in sorted(filenames)
                    if name.endswith(".jac")
                )
        elif path.endswith(".jac"):
            out.append(path)
    return out


def main() -> int:
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    as_json = "--json" in sys.argv[1:]
    if not args:
        print("usage: jac-extension-gate.py <path.jac|dir>...", file=sys.stderr)
        return 2

    findings: list[dict] = []
    checked = sources(args)
    for path in checked:
        try:
            text = open(path, encoding="utf-8", errors="replace").read()
        except OSError as exc:
            findings.append({"file": path, "line": 0, "spec": "", "why": str(exc)})
            continue
        for match in IMPORT.finditer(text):
            spec = match.group(1) or match.group(2) or match.group(3) or ""
            if not spec:
                continue
            why = verdict(spec)
            if why is None:
                continue
            findings.append(
                {
                    "file": path,
                    "line": text[: match.start()].count("\n") + 1,
                    "spec": spec,
                    "why": why,
                }
            )

    if as_json:
        print(json.dumps({"checked": checked, "findings": findings, "ok": not findings}, indent=1))
    elif findings:
        print("refused: a native Jac extension may not depend on JavaScript", file=sys.stderr)
        for item in findings:
            print(f"  {item['file']}:{item['line']}: import from \"{item['spec']}\"", file=sys.stderr)
            print(f"      {item['why']}", file=sys.stderr)
        print(
            "\nNothing is emitted for a refused extension. Either rewrite it without the"
            "\nconstruct (that is what the native path is for), or ship it as .ts through"
            "\nthe sidecar, which is a separate process and links nothing into the harness.",
            file=sys.stderr,
        )
    else:
        print(f"native extension ok: {len(checked)} module(s), no JavaScript dependency")
    return 0 if not findings else 1


if __name__ == "__main__":
    sys.exit(main())
