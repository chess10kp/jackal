"""Repair stories: bug fix, feature, multi-caller refactor, tool-failure recovery.

Each hidden check runs before and after the agent, never in its checkout.
"""

import subprocess
import sys


def _edit(path, old, new):
    return {"tool_calls": [{"name": "edit_file", "args": {"path": path, "old_text": old, "new_text": new}}]}


def _cmd(cmd):
    return {"tool_calls": [{"name": "run_command", "args": {"cmd": cmd}}]}


def _oracle(s, name, code):
    """Run hidden test code against the checkout; return (ok, output)."""
    proc = subprocess.run(
        s.command([sys.executable, "-c", code]), cwd=s.root,
        env=s.env, capture_output=True, text=True, timeout=60,
    )
    return proc.returncode == 0, proc.stdout + proc.stderr


def _check_hidden(s, name, code, expect):
    ok, out = _oracle(s, name, code)
    state = "pass" if expect else "fail"
    assert ok == expect, f"{name}: hidden oracle should {state} but did not:\n{out}"


def _no_leak(s, marker):
    for i, call in enumerate(s.calls):
        assert marker not in call.get("last", {}).get("content", ""), f"call {i} saw hidden oracle marker"


def _visible_tests_pass(s, name):
    proc = subprocess.run(
        s.command([sys.executable, "-m", "unittest", "-q"]), cwd=s.root, capture_output=True, text=True,
        timeout=60, env=dict(s.env, PYTHONDONTWRITEBYTECODE="1"),
    )
    assert proc.returncode == 0, f"{name}: project's own tests fail after change:\n{proc.stderr}"


BUG_SRC = '''def apply_discount(price, percent):
    """Return price after a percentage discount, rounded to cents."""
    if not 0 <= percent <= 100:
        raise ValueError("percent out of range")
    return round(price - percent, 2)


def total(lines, percent=0):
    return apply_discount(sum(q * p for q, p in lines), percent)
'''

BUG_ORACLE = '''# HIDDEN_ORACLE_BUG
from pricing import apply_discount, total
assert apply_discount(50, 10) == 45.0, apply_discount(50, 10)
assert apply_discount(19.99, 0) == 19.99
assert apply_discount(80, 100) == 0
assert total([(2, 10.0), (1, 5.0)], 20) == 20.0
try:
    apply_discount(10, 120)
except ValueError:
    pass
else:
    raise AssertionError("range check lost")
'''


def bug(s):
    s.write("pricing.py", BUG_SRC)
    s.write("test_pricing.py", "import unittest\nfrom pricing import apply_discount\n\n"
            "class T(unittest.TestCase):\n    def test_discount(self):\n"
            "        self.assertEqual(apply_discount(50, 10), 45)\n")
    s.write("README.md", "# shop\nCheckout pricing helpers.\n")
    s.seed()
    _check_hidden(s, "bug", BUG_ORACLE, expect=False)
    steps = [
        _cmd("python3 -m unittest -q"),
        {"tool_calls": [{"name": "read_file", "args": {"path": "pricing.py"}}]},
        _edit("pricing.py", "return round(price - percent, 2)", "return round(price * (100 - percent) / 100, 2)"),
        _cmd("python3 -m unittest -q"),
        {"text": "Fixed the discount calculation in pricing.py."},
    ]
    out = s.run("Customers report that a 10% discount on a $50 order charges them $40. "
                "Find and fix the bug in this project.", steps)
    assert out.strip(), "bug: empty final reply"
    if not s.live:
        assert "FAILED" in s.calls[1]["last"]["content"]
        assert s.calls[-1]["last"]["content"].startswith("exit=0")
    _no_leak(s, "HIDDEN_ORACLE_BUG")
    _check_hidden(s, "bug", BUG_ORACLE, expect=True)
    _visible_tests_pass(s, "bug")
    assert "pricing.py" in s.git("status", "--porcelain"), "bug: pricing.py not modified on disk"


FEATURE_SRC = '''import json


def load(path):
    with open(path) as fh:
        return json.load(fh)


def names(items):
    return sorted(item["name"] for item in items)
'''

FEATURE_ORACLE = '''# HIDDEN_ORACLE_FEATURE
import inventory
items = [
    {"name": "bolt", "qty": 3},
    {"name": "nut", "qty": 40},
    {"name": "washer", "qty": 5},
    {"name": "anchor", "qty": 0},
]
assert inventory.low_stock(items, 5) == ["anchor", "bolt", "washer"], inventory.low_stock(items, 5)
assert inventory.low_stock(items, 0) == ["anchor"]
assert inventory.low_stock([], 10) == []
assert items[0] == {"name": "bolt", "qty": 3}, "input mutated"
assert inventory.names(items) == ["anchor", "bolt", "nut", "washer"]
'''


def feature(s):
    s.write("inventory.py", FEATURE_SRC)
    s.write("stock.json", '[{"name": "bolt", "qty": 3}, {"name": "nut", "qty": 40}]\n')
    s.write("test_inventory.py", "import unittest\nimport inventory\n\n"
            "class T(unittest.TestCase):\n    def test_names(self):\n"
            "        self.assertEqual(inventory.names([{'name': 'b'}, {'name': 'a'}]), ['a', 'b'])\n")
    s.seed()
    _check_hidden(s, "feature", FEATURE_ORACLE, expect=False)
    new = FEATURE_SRC + '''

def low_stock(items, threshold):
    return sorted(item["name"] for item in items if item["qty"] <= threshold)
'''
    steps = [
        {"tool_calls": [{"name": "read_file", "args": {"path": "inventory.py"}}]},
        {"tool_calls": [{"name": "write_file", "args": {"path": "inventory.py", "content": new}}]},
        _cmd("python3 -m unittest -q"),
        {"text": "Added low_stock to inventory.py."},
    ]
    s.run("Add a function low_stock(items, threshold) to inventory.py that returns the alphabetically "
          "sorted names of items whose qty is at or below the threshold. Items are dicts with "
          "'name' and 'qty'. Don't modify the input.", steps)
    _no_leak(s, "HIDDEN_ORACLE_FEATURE")
    _check_hidden(s, "feature", FEATURE_ORACLE, expect=True)
    _visible_tests_pass(s, "feature")


REFACTOR_FILES = {
    "textutil.py": 'def fmt_name(first, last):\n    return f"{last.upper()}, {first}"\n',
    "report.py": 'from textutil import fmt_name\n\n\ndef header(person):\n'
                 '    return "Report for " + fmt_name(person["first"], person["last"])\n',
    "badge.py": 'import textutil\n\n\ndef badge(first, last):\n    return "[" + textutil.fmt_name(first, last) + "]"\n',
    "mailer.py": 'from textutil import fmt_name\n\n\ndef greeting(first, last):\n'
                 '    return "Dear " + fmt_name(first, last) + ","\n',
}

REFACTOR_ORACLE = '''# HIDDEN_ORACLE_REFACTOR
import ast, pathlib
import textutil, report, badge, mailer
assert textutil.format_display_name("Ada", "Lovelace") == "LOVELACE, Ada"
assert not hasattr(textutil, "fmt_name"), "old name still defined"
assert report.header({"first": "Ada", "last": "Lovelace"}) == "Report for LOVELACE, Ada"
assert badge.badge("Alan", "Turing") == "[TURING, Alan]"
assert mailer.greeting("Grace", "Hopper") == "Dear HOPPER, Grace,"
for f in pathlib.Path(".").glob("*.py"):
    for node in ast.walk(ast.parse(f.read_text())):
        name = getattr(node, "id", None) or getattr(node, "attr", None) or getattr(node, "name", None)
        assert name != "fmt_name", f"{f} still references fmt_name"
'''


def refactor(s):
    for path, text in REFACTOR_FILES.items():
        s.write(path, text)
    s.seed()
    _check_hidden(s, "refactor", REFACTOR_ORACLE, expect=False)
    steps = [
        _cmd("grep -rn fmt_name --include=*.py ."),
        _edit("textutil.py", "def fmt_name(", "def format_display_name("),
        _edit("report.py", "from textutil import fmt_name", "from textutil import format_display_name"),
        _edit("report.py", "+ fmt_name(", "+ format_display_name("),
        _edit("badge.py", "textutil.fmt_name(", "textutil.format_display_name("),
        _edit("mailer.py", "from textutil import fmt_name", "from textutil import format_display_name"),
        _edit("mailer.py", "+ fmt_name(", "+ format_display_name("),
        {"text": "Renamed across all callers."},
    ]
    s.run("Rename the helper fmt_name to format_display_name everywhere in this project, "
          "updating every caller. Behavior must not change.", steps)
    _no_leak(s, "HIDDEN_ORACLE_REFACTOR")
    changed = {line[3:] for line in s.git("status", "--porcelain").splitlines()}
    assert set(REFACTOR_FILES) <= changed, f"refactor: expected all four files changed, got {changed}"
    _check_hidden(s, "refactor", REFACTOR_ORACLE, expect=True)


RECOVERY_SRC = '''import re


def slugify(title):
    """URL slug: lowercase words joined by single hyphens."""
    words = re.findall(r"[A-Za-z0-9]+", title)
    return "-".join(words)
'''

RECOVERY_ORACLE = '''# HIDDEN_ORACLE_RECOVERY
from slug import slugify
assert slugify("Hello World") == "hello-world", slugify("Hello World")
assert slugify("  Rust & Python 3!! ") == "rust-python-3"
assert slugify("") == ""
'''


def recovery(s):
    s.write("slug.py", RECOVERY_SRC)
    s.seed()
    base = len(s.calls)
    _check_hidden(s, "recovery", RECOVERY_ORACLE, expect=False)
    steps = [
        # Stale guess at the source: the tool must fail without touching disk.
        _edit("slug.py", 'return "-".join(w for w in words)', 'return "-".join(w.lower() for w in words)'),
        {"tool_calls": [{"name": "read_file", "args": {"path": "slug.py"}}]},
        _edit("slug.py", 'return "-".join(words)', 'return "-".join(w.lower() for w in words)'),
        _cmd("python3 -c 'from slug import slugify; print(slugify(\"Hello World\"))'"),
        {"text": "Slugs are now lowercase."},
    ]
    if s.live:
        import json
        stale = steps[0]["tool_calls"][0]
        s.provider.initial.append({"text": "", "calls": [
            {"name": stale["name"], "arguments": json.dumps(stale["args"])}
        ]})
    s.run("Slugs generated by slug.py contain uppercase letters, but our URLs must be lowercase. Fix it.", steps)
    _no_leak(s, "HIDDEN_ORACLE_RECOVERY")
    if not s.live:
        calls = s.calls[base:]
        assert len(calls) == 5, f"recovery: expected 5 model calls, got {len(calls)}"
        failed = calls[1]["last"]
        assert failed.get("role") == "tool" and failed["content"].startswith("ERROR"), \
            f"recovery: first edit should fail as a tool error, got {failed!r}"
        reread = calls[2]["last"]["content"]
        assert 'return "-".join(words)' in reread, "recovery: re-read did not return file text"
        ok = calls[3]["last"]["content"]
        assert ok.startswith("Edited slug.py"), f"recovery: retry edit not applied: {ok!r}"
        assert "hello-world" in calls[4]["last"]["content"], "recovery: verification command output missing"
    _check_hidden(s, "recovery", RECOVERY_ORACLE, expect=True)
