#!/usr/bin/env python3
"""End-to-end acceptance for the headless jackal core.

Usage: core-acceptance.py PATH_TO_JACKAL_BINARY

Drives `BIN --model mock --session sess_123 PROMPT` in a throwaway project
with the scripted mock provider (JACKAL_MOCK_SCRIPT / JACKAL_MOCK_LOG). No
network, no credentials. Exits 0 when every check passes.
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile

SESSION = "sess_123"
TIMEOUT_S = 300
ORIGINAL = "alpha line\nmarker: OLD_VALUE\nomega line\n"
STRIP_ENV = (
    "OPENROUTER_API_KEY",
    "OPENAI_API_KEY",
    "ANTHROPIC_API_KEY",
    "DEEPSEEK_API_KEY",
    "ZAI_API_KEY",
    "JACKAL_MODEL",
    "JACKAL_MODE",
    "JAC_HANDOFF",
)


class Failure(Exception):
    pass


def check(cond, msg):
    if not cond:
        raise Failure(msg)


class Box:
    def __init__(self, binary):
        self.binary = binary
        self.base = tempfile.mkdtemp(prefix="jackal-core-accept-")
        self.project = os.path.join(self.base, "project")
        self.agent_dir = os.path.join(self.base, "agent")
        self.pi_dir = os.path.join(self.base, "pi-agent")
        self.script = os.path.join(self.base, "script.json")
        self.log = os.path.join(self.base, "calls.jsonl")
        for d in (self.project, self.agent_dir, self.pi_dir):
            os.makedirs(d)
        with open(os.path.join(self.agent_dir, "config.json"), "w") as fh:
            fh.write("{}")
        with open(os.path.join(self.project, "notes.txt"), "w") as fh:
            fh.write(ORIGINAL)

    def env(self):
        env = {k: v for k, v in os.environ.items() if k not in STRIP_ENV}
        env.update(
            {
                "HOME": self.base,
                "LANG": "C.UTF-8",
                "JACKAL_AGENT_DIR": self.agent_dir,
                "PI_CODING_AGENT_DIR": self.pi_dir,
                "JACKAL_MOCK_SCRIPT": self.script,
                "JACKAL_MOCK_LOG": self.log,
                "JACKAL_TRUST_PROJECT": "0",
                "JACKAL_MCP_NO_IMPORT": "1",
                "JACKAL_SKIP_NET_TESTS": "1",
                "JACKAL_SANDBOX_ROOT": self.project,
            }
        )
        return env

    def run(self, steps, prompt, session=SESSION):
        with open(self.script, "w") as fh:
            json.dump(steps, fh)
        start = len(self.calls())
        proc = subprocess.run(
            [self.binary, "--model", "mock", "--session", session, prompt],
            cwd=self.project,
            env=self.env(),
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=TIMEOUT_S,
        )
        return proc, self.calls()[start:]

    def calls(self):
        if not os.path.exists(self.log):
            return []
        with open(self.log) as fh:
            return [json.loads(l) for l in fh.read().splitlines() if l.strip()]

    def file(self):
        with open(os.path.join(self.project, "notes.txt")) as fh:
            return fh.read()

    def cleanup(self):
        shutil.rmtree(self.base, ignore_errors=True)


def describe(proc, calls):
    return (
        f"\n--- exit {proc.returncode}\n--- stdout\n{proc.stdout}\n--- stderr\n{proc.stderr}"
        f"\n--- mock calls\n" + "\n".join(json.dumps(c) for c in calls)
    )


def last(call):
    return call.get("last", {})


def turn_one(box):
    steps = [
        {"text": "", "tool_calls": [{"name": "read_file", "args": {"path": "notes.txt"}}]},
        {
            "text": "",
            "tool_calls": [
                {
                    "name": "edit_file",
                    "args": {"path": "notes.txt", "old_text": "NOT_PRESENT", "new_text": "x"},
                }
            ],
        },
        {
            "text": "",
            "tool_calls": [
                {
                    "name": "edit_file",
                    "args": {
                        "path": "notes.txt",
                        "old_text": "marker: OLD_VALUE",
                        "new_text": "marker: NEW_VALUE",
                    },
                }
            ],
        },
        {"text": "", "tool_calls": [{"name": "run_command", "args": {"cmd": "grep -c NEW_VALUE notes.txt"}}]},
        {"text": "TURN_ONE_DONE edited notes.txt"},
    ]
    proc, calls = box.run(steps, "update the marker in notes.txt")
    ctx = describe(proc, calls)
    check(proc.returncode == 0, "turn 1 exited non-zero" + ctx)
    check("TURN_ONE_DONE" in proc.stdout, "turn 1 final reply missing from stdout" + ctx)
    check(len(calls) == 5, f"turn 1 expected 5 model calls, got {len(calls)}" + ctx)

    first = calls[0]
    check(last(first).get("role") == "user", "call 1 should end with the user prompt" + ctx)
    check("update the marker" in last(first).get("content", ""), "call 1 prompt text missing" + ctx)
    for name in ("read_file", "edit_file", "run_command"):
        check(name in first.get("tools", []), f"tool {name} not offered to the model" + ctx)

    for i in range(1, 5):
        check(last(calls[i]).get("role") == "tool", f"call {i + 1} should follow a tool result" + ctx)
    read_res = last(calls[1])["content"]
    check("OLD_VALUE" in read_res and "alpha line" in read_res, "read_file result lacks file text" + ctx)
    bad_edit = last(calls[2])["content"]
    check(bad_edit.startswith("ERROR"), "edit_file with missing old_text should report ERROR" + ctx)
    good_edit = last(calls[3])["content"]
    check(good_edit.startswith("Edited notes.txt"), "edit_file did not report success" + ctx)
    run_res = last(calls[4])["content"]
    check(run_res.startswith("exit=0") and "1" in run_res.split("\n", 1)[-1], "run_command did not confirm edit" + ctx)

    for i in range(1, 5):
        check(calls[i]["messages"] > calls[i - 1]["messages"], "history did not grow across tool rounds" + ctx)

    check(box.file() == ORIGINAL.replace("OLD_VALUE", "NEW_VALUE"), "notes.txt not edited on disk" + ctx)
    session_file = os.path.join(box.project, ".jackal", "sessions", SESSION + ".jsonl")
    check(os.path.isfile(session_file), f"session not persisted at {session_file}" + ctx)
    return calls[-1]["messages"]


def turn_two(box, prior_messages):
    proc, calls = box.run([{"text": "TURN_TWO_DONE resumed"}], "what did you change?")
    ctx = describe(proc, calls)
    check(proc.returncode == 0, "turn 2 exited non-zero" + ctx)
    check("TURN_TWO_DONE" in proc.stdout, "turn 2 final reply missing from stdout" + ctx)
    check(len(calls) == 1, f"turn 2 expected 1 model call, got {len(calls)}" + ctx)
    call = calls[0]
    check(last(call).get("role") == "user" and "what did you change" in last(call)["content"], "turn 2 prompt missing" + ctx)
    # Resumed history: everything from turn 1 + its final assistant reply + the new user prompt.
    check(
        call["messages"] >= prior_messages + 2,
        f"turn 2 did not resume history: {call['messages']} messages, expected >= {prior_messages + 2}" + ctx,
    )


def fresh_session_isolated(box):
    proc, calls = box.run([{"text": "FRESH_DONE"}], "hello", session="sess_124")
    ctx = describe(proc, calls)
    check(proc.returncode == 0, "fresh session exited non-zero" + ctx)
    check(len(calls) == 1, "fresh session expected 1 model call" + ctx)
    return calls[0]["messages"]


def provider_error(box, fresh_messages):
    proc, calls = box.run([{"error": "MOCK_PROVIDER_DOWN"}], "trigger failure", session="sess_125")
    ctx = describe(proc, calls)
    check(proc.returncode != 0, "provider error should exit non-zero" + ctx)
    check("MOCK_PROVIDER_DOWN" in proc.stdout + proc.stderr, "provider error not surfaced" + ctx)
    check(len(calls) == 1 and calls[0]["messages"] == fresh_messages, "error run should not see other history" + ctx)


def retry_after_tool(box):
    steps = [
        {"tool_calls": [{"name": "run_command", "args": {"cmd": "echo once >> count.txt"}}]},
        {"error": "503 temporarily unavailable"},
        {"text": "recovered"},
    ]
    proc, calls = box.run(steps, "record one line", session="sess_126")
    ctx = describe(proc, calls)
    check(proc.returncode == 0 and proc.stdout.strip() == "recovered", "retry failed" + ctx)
    check(len(calls) == 3 and last(calls[1]) == last(calls[2]), "retry lost tool result" + ctx)
    with open(os.path.join(box.project, "count.txt")) as fh:
        check(fh.read() == "once\n", "completed command replayed" + ctx)


def main(argv):
    if len(argv) != 2:
        print("usage: core-acceptance.py PATH_TO_JACKAL_BINARY", file=sys.stderr)
        return 2
    binary = os.path.abspath(argv[1])
    if not (os.path.isfile(binary) and os.access(binary, os.X_OK)):
        print(f"not an executable: {binary}", file=sys.stderr)
        return 2
    box = Box(binary)
    keep = False
    try:
        prior = turn_one(box)
        print("ok  turn 1: read, failed edit, edit, run_command, final reply")
        turn_two(box, prior)
        print("ok  turn 2: resumed sess_123 with prior history")
        fresh = fresh_session_isolated(box)
        check(fresh < prior, "fresh session leaked sess_123 history")
        print("ok  separate session starts empty")
        provider_error(box, fresh)
        print("ok  provider error exits non-zero and is reported")
        retry_after_tool(box)
        print("ok  generation retry does not replay completed commands")
        print("PASS")
        return 0
    except Failure as e:
        keep = True
        print(f"FAIL: {e}\n(sandbox kept at {box.base})", file=sys.stderr)
        return 1
    except subprocess.TimeoutExpired as e:
        keep = True
        print(f"FAIL: timed out: {e}\n(sandbox kept at {box.base})", file=sys.stderr)
        return 1
    finally:
        if not keep:
            box.cleanup()


if __name__ == "__main__":
    sys.exit(main(sys.argv))
