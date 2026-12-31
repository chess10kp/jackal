#!/usr/bin/env python3
"""Real-PTY user stories for the interactive Jackal TUI.

Each story drives `s.tui` inside a pseudo-terminal exactly as a user would:
typing prompts, pressing Enter and Ctrl+C, quitting and relaunching, and
resuming the saved session with /resume. Outcomes are judged from the project
on disk, the saved session, the mock call log and the visible screen.

Mock mode (default): the offline scripted provider supplies every model reply;
the script is rewritten before each launch because the mock cursor is
per-process.
Live mode (`s.live`): the same prompts go to the real model. `interrupt` is
fully live. `long_session` seeds its long history with the offline mock (dozens
of live inferences would be wasteful) and asks the real model only the final
recall question after resuming.
"""

import fcntl
import json
import os
import pty
import re
import select
import subprocess
import struct
import termios
import time
from pathlib import Path

ANSI = re.compile(rb"\x1b\[[0-9;?<>=]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[()][0-9A-Za-z]|\x1b[=>78DEHMNOc]")
BOOT_S = 60
ROWS, COLS = 40, 140


class Tui:
    """One TUI process on a PTY; `screen` is the ANSI-stripped output so far."""

    def __init__(self, s, env):
        self.raw = bytearray()
        self.fd, slave = pty.openpty()
        try:
            fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", ROWS, COLS, 0, 0))
            self.proc = subprocess.Popen(s.command([str(s.tui)]), stdin=slave, stdout=slave,
                                         stderr=slave, cwd=s.root, env=env, start_new_session=True)
        finally:
            os.close(slave)

    @property
    def screen(self):
        return ANSI.sub(b"", self.raw).decode("utf-8", "replace")

    def pump(self, seconds):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            r, _, _ = select.select([self.fd], [], [], min(0.1, max(0.0, end - time.monotonic())))
            if r:
                try:
                    chunk = os.read(self.fd, 65536)
                except OSError:
                    chunk = b""
                if not chunk:
                    return
                self.raw += chunk
            if self.alive() is False:
                return

    def alive(self):
        return self.proc.poll() is None

    def wait_for(self, pred, timeout, what):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            if pred():
                return time.monotonic()
            if not self.alive():
                break
            self.pump(0.1)
        if pred():
            return time.monotonic()
        raise AssertionError(f"timed out after {timeout}s waiting for {what}; alive={self.alive()}\n--- screen tail\n{self.screen[-2500:]}")

    def wait_text(self, text, timeout, since=0):
        return self.wait_for(lambda: text in self.screen[since:], timeout, repr(text))

    def type(self, text):
        os.write(self.fd, text.encode())
        self.pump(0.08)
        os.write(self.fd, b"\r")

    def key(self, data):
        os.write(self.fd, data)

    def close(self, timeout=15):
        """Quit like a user (/exit), escalating to signals only if it hangs."""
        if self.alive():
            try:
                self.type("/exit")
            except OSError:
                pass
            end = time.monotonic() + timeout
            while self.alive() and time.monotonic() < end:
                self.pump(0.2)
        if self.alive():
            self.proc.kill()
        self.proc.wait(timeout=5)
        os.close(self.fd)


def _env(s, mock_steps, force_mock=False):
    env = dict(s.env)
    env.setdefault("TERM", "xterm-256color")
    env["LANG"] = env.get("LANG") or "C.UTF-8"
    if force_mock or not s.live:
        env["JACKAL_MODEL"] = "mock"
        Path(env["JACKAL_MOCK_SCRIPT"]).write_text(json.dumps(mock_steps))
    else:
        Path(env["JACKAL_MOCK_SCRIPT"]).unlink(missing_ok=True)
    return env


def _mock_calls(s):
    log = Path(s.env["JACKAL_MOCK_LOG"])
    if not log.exists():
        return []
    return [json.loads(l) for l in log.read_text().splitlines() if l.strip()]


def _launch(s, steps, force_mock=False):
    tui = Tui(s, _env(s, steps, force_mock))
    try:
        tui.wait_for(lambda: len(tui.screen.strip()) > 0, BOOT_S, "first paint")
        tui.pump(0.2)
        assert tui.alive(), f"TUI exited during boot\n{tui.screen[-2000:]}"
    except BaseException:
        tui.close()
        raise
    return tui


def _latest_session(s):
    d = s.root / ".jackal" / "sessions"
    files = sorted(d.glob("sess_*.jsonl"), key=lambda p: p.stat().st_mtime)
    assert files, f"no saved session under {d} after the TUI turn"
    return files[-1].name.split(".")[0]


def _resume(tui, sid):
    mark = len(tui.screen)
    tui.type(f"/resume {sid}")
    tui.wait_text("resumed " + sid, 30, since=mark)


def interrupt(s):
    """User interrupts a slow side-effecting command mid-run, quits, relaunches,
    resumes the session and continues; the interrupted work is neither left
    running nor replayed."""
    s.write(
        "work.sh",
        "#!/bin/sh\necho start >> side.log\nsleep 4\necho end >> side.log\n",
    )
    os.chmod(s.root / "work.sh", 0o755)
    s.seed()
    side = s.root / "side.log"
    prompt1 = "Run ./work.sh from the project root and tell me when it has finished."
    steps1 = [
        {"tool_calls": [{"name": "run_command", "args": {"cmd": "./work.sh", "timeout_secs": 60}}]},
        {"text": "work.sh finished."},
    ]
    tui = _launch(s, steps1)
    try:
        tui.type(prompt1)
        tui.wait_for(lambda: side.exists() and "start" in side.read_text(), 120, "work.sh to start")
        started = time.monotonic()
        mark = len(tui.screen)
        t0 = time.monotonic()
        tui.key(b"\x03")
        # The TUI must stay up (first Ctrl+C cancels the turn, it does not quit)
        # and must visibly return control promptly.
        tui.wait_for(lambda: re.search(r"cancel|interrupt|abort", tui.screen[mark:], re.I) is not None, 10, "visible interruption notice")
        assert time.monotonic() - t0 < 10, "interrupt took too long to surface"
        tui.pump(0.3)
        assert tui.alive(), "a single Ctrl+C during a running turn must not quit the TUI"
        sid = _latest_session(s)
    finally:
        tui.close()
    # Outlive the script's sleep: an orphaned command would append "end" now.
    time.sleep(max(0, started + 4.5 - time.monotonic()))
    log = side.read_text()
    assert log.count("start") == 1, f"work.sh ran {log.count('start')} times before resume: {log!r}"
    assert "end" not in log, f"interrupted command kept running after Ctrl+C: {log!r}"

    calls_before = len(_mock_calls(s))
    prompt2 = (
        "I interrupted that on purpose; do not run work.sh again. "
        "Create resume.txt containing exactly the word resumed, then stop."
    )
    steps2 = [
        {"tool_calls": [{"name": "write_file", "args": {"path": "resume.txt", "content": "resumed\n"}}]},
        {"text": "Created resume.txt."},
    ]
    tui = _launch(s, steps2)
    try:
        _resume(tui, sid)
        tui.type(prompt2)
        out = s.root / "resume.txt"
        tui.wait_for(out.exists, 240, "resume.txt to be written after resume")
        tui.pump(3)
    finally:
        tui.close()
    time.sleep(1)
    assert out.read_text().strip() == "resumed", f"resume.txt content {out.read_text()!r}"
    log = side.read_text()
    assert log.count("start") == 1, f"resuming replayed the interrupted command: {log!r}"
    assert "end" not in log, f"interrupted command completed later: {log!r}"
    if not s.live:
        new = _mock_calls(s)[calls_before:]
        assert new, "resumed turn never reached the model"
        first = new[0]
        assert prompt2 in first["last"]["content"], f"resumed turn sent wrong prompt: {first['last']!r}"
        assert first["messages"] >= 4, (
            f"resumed turn sent only {first['messages']} messages; prior interrupted history was not restored"
        )


def long_session(s):
    """A user holds a long multi-turn conversation in one TUI; every reply
    stays promptly visible with no latency growth, the session survives a
    restart, and the resumed model still sees facts from early turns."""
    s.write("README.md", "scratch project\n")
    s.seed()
    turns = 40
    secret = "PELICAN-7319"
    filler = "context " * 60
    prompts = []
    for i in range(turns):
        extra = f" Remember this code word: {secret}." if i == 2 else ""
        prompts.append(f"Note {i}: {filler.strip()}.{extra} Acknowledge receipt.")
    replies = [{"text": f"ack-{i} " + ("noted " * 40).strip()} for i in range(turns)]
    tui = _launch(s, replies, force_mock=True)
    latencies = []
    try:
        for i, p in enumerate(prompts):
            mark = len(tui.screen)
            t0 = time.monotonic()
            tui.type(p)
            t1 = tui.wait_text(f"ack-{i} noted", 15, since=mark)
            latencies.append(t1 - t0)
        assert tui.alive(), "TUI died during the long session"
        sid = _latest_session(s)
    finally:
        tui.close()
    head = sum(latencies[:5]) / 5
    tail = sum(latencies[-5:]) / 5
    assert max(latencies) < 15, f"a reply took {max(latencies):.1f}s to appear: {latencies}"
    assert tail < head * 3 + 1.0, f"reply latency grew from {head:.2f}s to {tail:.2f}s over {turns} turns"
    calls = _mock_calls(s)
    assert len(calls) >= turns, f"only {len(calls)} model calls for {turns} turns"
    assert calls[-1]["messages"] >= 2 * turns - 1, (
        f"last turn sent {calls[-1]['messages']} messages; history was dropped mid-session"
    )

    question = "What was the code word I asked you to remember earlier? Answer with just that code word written entirely in lowercase."
    answer = secret.lower()
    calls_before = len(calls)
    tui = _launch(s, [{"text": answer}])
    try:
        _resume(tui, sid)
        mark = len(tui.screen)
        tui.type(question)
        tui.wait_for(lambda: answer in tui.screen[mark:], 240 if s.live else 30, "recalled code word")
        tui.pump(1)
    finally:
        tui.close()
    if not s.live:
        new = _mock_calls(s)[calls_before:]
        assert new and question in new[0]["last"]["content"], "recall question never reached the model"
        assert new[0]["messages"] >= 2 * turns + 1, (
            f"resumed turn sent {new[0]['messages']} messages; long history not restored"
        )
