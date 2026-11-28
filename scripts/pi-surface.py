#!/usr/bin/env python3
"""Generate app/plugin_host/pi_surface.json from a Pi installation.

The manifest pins the Pi extension surface this host is measured against. It is
checked in so the compat test runs without Pi installed; regenerate it when
bumping src/plugin_host/pi_shim.mjs PI_COMPAT_VERSION.

    python3 scripts/pi-surface.py /opt/npm/lib/node_modules/@earendil-works/pi-coding-agent \\
        > app/plugin_host/pi_surface.json

Source of truth: dist/core/extensions/types.d.ts (interfaces + on() overloads).
"""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

GROUPS = {
    "api": "ExtensionAPI",
    "ctx": "ExtensionContext",
    "command_ctx": "ExtensionCommandContext",
    "tool_ctx": "ExtensionToolContext",
    "ui": "ExtensionUIContext",
}


def members(src: str, name: str) -> list[str]:
    """Member names at one indent level of `export interface <name>`."""
    start = src.index(f"export interface {name}")
    end = src.index("\n}\n", start)
    body = src[start:end]
    out: list[str] = []
    for line in body.split("\n"):
        m = re.match(r"^    ([A-Za-z_$][\w$]*)\s*[?(:<]", line)
        if m and m.group(1) not in out:
            out.append(m.group(1))
    return out


def events(src: str) -> list[str]:
    start = src.index("export interface ExtensionAPI")
    end = src.index("\n}\n", start)
    found = re.findall(r'\n    on\(\s*event:\s*"([a-z_]+)"', src[start:end])
    return sorted(set(found))


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    pkg = Path(sys.argv[1])
    types = pkg / "dist" / "core" / "extensions" / "types.d.ts"
    if not types.is_file():
        print(f"no types.d.ts under {pkg}", file=sys.stderr)
        return 2
    pkg_json = json.loads((pkg / "package.json").read_text())
    src = types.read_text()

    data: dict[str, object] = {
        "pi_version": pkg_json.get("version", ""),
        "generated_from": "dist/core/extensions/types.d.ts",
        "note": (
            "Pinned Pi extension surface. Regenerate with scripts/pi-surface.py; "
            "checked by app/plugin_host/check_surface.mjs (node) and "
            "agent/pi_compat.test.jac."
        ),
    }
    for key, iface in GROUPS.items():
        data[key] = members(src, iface)
    data["events"] = events(src)
    # `on` is an overload family, not a runtime method name we can compare.
    data["api"] = [m for m in data["api"] if m != "on"]

    print(json.dumps(data, indent=2) + "\n", end="")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
