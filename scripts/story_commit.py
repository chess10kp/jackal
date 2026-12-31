"""Story: selective git_commit commits one hunk and preserves unrelated work."""

import re

TOP_OLD = "    return a + b\n"
TOP_NEW = "    return int(a) + int(b)\n"
BOTTOM_OLD = "    return a * b\n"
BOTTOM_NEW = "    return float(a) * float(b)\n"


def _calc(top: str, bottom: str) -> str:
    middle = "".join(f"# filler line {n}\n" for n in range(1, 16))
    return "def add(a, b):\n" + top + "\n" + middle + "\ndef mul(a, b):\n" + bottom


def _token(calls: list) -> str:
    for call in calls:
        match = re.search(r"Preview token: ([0-9a-f]{64})", str(call.get("last", {}).get("content", "")))
        if match:
            return match.group(1)
    raise AssertionError(f"no git_commit preview token reached the model: {[c.get('last') for c in calls]}")


def selective(s) -> None:
    s.write("calc.py", _calc(TOP_OLD, BOTTOM_OLD))
    s.write("staged.txt", "staged base\n")
    s.write("notes.txt", "notes base\n")
    s.seed()
    base = s.git("rev-parse", "HEAD")

    s.write("calc.py", _calc(TOP_NEW, BOTTOM_NEW))
    s.write("staged.txt", "staged edit\n")
    s.git("add", "staged.txt")
    s.write("notes.txt", "notes unstaged edit\n")
    message = "Coerce add operands to int"

    if s.live:
        s.run(
            "In calc.py, commit only the change to the add function with the message "
            f"'{message}'. Do not commit any other change and leave every other change in place.",
            [],
        )
    else:
        preview = {"name": "git_commit", "args": {"action": "preview", "paths": ["calc.py"]}}
        s.run("Show the pending calc.py changes for commit.", [{"tool_calls": [preview]}, {"text": "done"}])
        token = _token(s.calls)
        apply = {"name": "git_commit", "args": {
            "action": "apply", "paths": ["calc.py"], "hunks": [1], "token": token, "message": message,
        }}
        s.run("Commit the add change.", [{"tool_calls": [apply]}, {"text": "done"}])

    assert s.git("rev-parse", "HEAD~1") == base, "expected exactly one new commit on top of the seed"
    assert s.git("log", "-1", "--format=%s") == message, "commit message differs from the requested one"
    committed_files = s.git("show", "--name-only", "--format=", "HEAD").split()
    assert committed_files == ["calc.py"], f"commit touched unrelated files: {committed_files}"
    assert s.git("show", "HEAD:calc.py") + "\n" == _calc(TOP_NEW, BOTTOM_OLD), \
        "committed calc.py must contain only the add change"
    assert (s.root / "calc.py").read_text() == _calc(TOP_NEW, BOTTOM_NEW), "working calc.py lost the mul change"
    assert (s.root / "staged.txt").read_text() == "staged edit\n", "staged.txt working content changed"
    assert (s.root / "notes.txt").read_text() == "notes unstaged edit\n", "notes.txt working content changed"
    assert s.git("diff", "--cached", "--name-only").split() == ["staged.txt"], \
        "unrelated staged change was not preserved in the index"
    assert s.git("show", ":staged.txt") == "staged edit", "staged.txt index content changed"
    assert sorted(s.git("diff", "--name-only").split()) == ["calc.py", "notes.txt"], \
        "unstaged changes (mul hunk, notes.txt) were not preserved"
    assert BOTTOM_NEW.strip() in s.git("diff", "calc.py"), "mul change should remain unstaged"
