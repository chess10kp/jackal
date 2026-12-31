import os;
import json;
import time;
import shutil;
import tempfile;
import threading;
import from .sync { released, pause }

obj _Gate {
    has event: any = None,
        started: any = None,
        active: list[int] = [],
        peak: list[int] = [],
        lock: any = None;

    def work(cancel: any) -> str {
        with self.lock {
            self.active[0] += 1;
            self.peak[0] = max(self.peak[0], self.active[0]);
        }
        self.started.release();
        while not self.event.is_set() and not cancel.cancelled {
            pause(0.01);
        }
        with self.lock {
            self.active[0] -= 1;
        }
        return "gate";
    }
}

def _gate -> _Gate {
    return _Gate(
        event=session_event(),
        started=threading.Semaphore(0),
        active=[0],
        peak=[0],
        lock=session_lock()
    );
}

def _started(gate: _Gate) -> bool {
    with released() {
        return bool(gate.started.acquire(timeout=5));
    }
}

def _ok(cancel: any) -> str {
    return "hello";
}

def _boom(cancel: any) -> str {
    raise ValueError("bad input");
}

test "submitted job completes with result and unique ids" {
    shutdown_jobs();
    a = submit_job("a", _ok);
    b = submit_job("b", _ok);
    assert a != b;
    res = json.loads(wait_job(a, 5));
    assert res["status"] == "done";
    assert res["result"] == "hello";
    assert json.loads(wait_job(b, 5))["status"] == "done";
    ids = [j["id"] for j in json.loads(list_jobs())];
    assert a in ids and b in ids;
    shutdown_jobs();
}

test "failing job reports error" {
    shutdown_jobs();
    res = json.loads(wait_job(submit_job("x", _boom), 5));
    assert res["status"] == "failed";
    assert "ValueError: bad input" in res["error"];
    shutdown_jobs();
}

test "unknown job id yields error" {
    shutdown_jobs();
    assert json.loads(job_status("job-nope"))["error"] == "unknown job";
    assert json.loads(cancel_job("job-nope"))["error"] == "unknown job";
    assert json.loads(wait_job("job-nope", 1))["error"] == "unknown job";
}

test "concurrency is bounded and queued jobs can be cancelled" {
    shutdown_jobs();
    gate = _gate();
    ids = [submit_job(f"g{i}", gate.work) for i in range(MAX_CONCURRENT_JOBS)];
    for _ in ids {
        assert _started(gate);
    }
    queued = submit_job("queued", _ok);
    pause(0.1);
    assert json.loads(job_status(queued))["status"] == "queued";
    assert json.loads(cancel_job(queued))["status"] == "cancelled";
    running = json.loads(cancel_job(ids[0]));
    assert running["status"] in ("running", "cancelled");
    assert json.loads(wait_job(ids[0], 5))["status"] == "cancelled";
    gate.event.set();
    for jid in ids[1:] {
        assert json.loads(wait_job(jid, 5))["status"] == "done";
    }
    assert gate.peak[0] == MAX_CONCURRENT_JOBS;
    assert json.loads(job_status(queued))["status"] == "cancelled";
    shutdown_jobs();
}

test "finished jobs are pruned beyond retention cap" {
    shutdown_jobs();
    ids = [submit_job("r", _ok) for _ in range(MAX_RETAINED_FINISHED + 5)];
    for jid in ids {
        wait_job(jid, 5);
    }
    assert len(json.loads(list_jobs())) == MAX_RETAINED_FINISHED;
    assert json.loads(job_status(ids[0]))["error"] == "unknown job";
    assert json.loads(job_status(ids[-1]))["status"] == "done";
    shutdown_jobs();
}

test "pruning preserves only uncollected notices in delivery order" {
    shutdown_jobs();
    first = submit_job("first", _ok, True);
    assert _JOBS[first].done.wait(5);
    second = submit_job("second", _ok, True);
    assert json.loads(wait_job(second, 5))["status"] == "done";
    for _ in range(MAX_RETAINED_FINISHED) {
        wait_job(submit_job("later", _ok), 5);
    }
    assert first not in _JOBS and second not in _JOBS;
    assert has_parent_messages();
    assert take_parent_messages() == f"[{first} done] first\nhello";
    assert not has_parent_messages();
    assert take_parent_messages() == "";
    shutdown_jobs();
}

test "wait timeout and foreground cancellation leave the background result deliverable" {
    shutdown_jobs();
    gate = _gate();
    token = TurnCancel();
    try {
        jid = submit_job("agent", gate.work, True);
        assert _started(gate);
        view = json.loads(wait_job(jid, 0.01, token));
        assert view["timed_out"] and view["status"] == "running";
        def interrupt {
            pause(0.05);
            token.cancelled = True;
        }
        start_session_thread(interrupt);
        start = time.monotonic();
        assert json.loads(wait_job(jid, 3, token))["error"] == "wait cancelled";
        assert time.monotonic() - start < 2;
        gate.event.set();
        assert _JOBS[jid].done.wait(5);
        assert json.loads(wait_job(jid, 3, token))["error"] == "wait cancelled";
        assert take_parent_messages() == f"[{jid} done] agent\ngate";
    } finally {
        gate.event.set();
        shutdown_jobs();
    }
}

test "background commands inherit the submitting cwd and tool workspace" {
    shutdown_jobs();
    tmp_dir = os.path.realpath(tempfile.mkdtemp(prefix="jackal-jobs-cwd-"));
    scoped = os.path.join(tmp_dir, "scoped");
    os.makedirs(scoped);
    try {
        assert json.loads(wait_job(submit_command("pwd", 10, tmp_dir), 10))["result"].strip() == tmp_dir;
        previous = set_tool_workspace(scoped);
        try {
            jid = submit_command("pwd", 10, tmp_dir);
        } finally {
            set_tool_workspace(previous);
        }
        assert json.loads(wait_job(jid, 10))["result"].strip() == scoped;
    } finally {
        shutdown_jobs();
        shutil.rmtree(tmp_dir, ignore_errors=True);
    }
}

test "in-memory jobs are visible only to their owning agent context" {
    shutdown_jobs();
    gate = _gate();
    tmp_dir = os.path.realpath(tempfile.mkdtemp(prefix="jackal-jobs-owner-"));
    mine = AgentContext(cwd=tmp_dir, session_id="sess_a");
    other = AgentContext(cwd=tmp_dir, session_id="sess_b");
    try {
        jid = submit_job("owned", gate.work, True, None, context_owner(mine));
        assert _started(gate);
        assert [v["id"] for v in json.loads(list_jobs(mine))] == [jid];
        assert json.loads(list_jobs(other)) == [];
        assert len(json.loads(list_jobs())) == 1;
        assert json.loads(job_status(jid, other))["error"] == "unknown job";
        assert json.loads(wait_job(jid, 0.01, None, other))["error"] == "unknown job";
        assert json.loads(cancel_job(jid, other))["error"] == "unknown job";
        assert send_job_message(jid, "hi", "parent", other) == f"ERROR: unknown job {jid}";
        assert json.loads(job_status(jid, mine))["status"] == "running";
        assert send_job_message(jid, "hi", "parent", mine).startswith("queued message");
        assert json.loads(cancel_job(jid, mine))["id"] == jid;
        assert _JOBS[jid].cancel.cancelled;
    } finally {
        gate.event.set();
        shutdown_jobs();
        shutil.rmtree(tmp_dir, ignore_errors=True);
    }
}

test "shutdown cancels running work and clears registry" {
    shutdown_jobs();
    gate = _gate();
    jid = submit_job("long", gate.work);
    assert _started(gate);
    shutdown_jobs();
    assert json.loads(list_jobs()) == [];
    deadline = time.time() + 5;
    while gate.active[0] and time.time() < deadline {
        pause(0.01);
    }
    assert gate.active[0] == 0;
    assert json.loads(wait_job(submit_job("after", _ok), 5))["status"] == "done";
    shutdown_jobs();
}

test "command job captures output, exit code and timeout" {
    shutdown_jobs();
    ok = json.loads(wait_job(submit_command("echo hi; echo err 1>&2"), 10));
    assert ok["status"] == "done";
    assert "hi" in ok["result"] and "err" in ok["result"];
    bad = json.loads(wait_job(submit_command("echo x; exit 3"), 10));
    assert bad["status"] == "failed";
    assert "exit code 3" in bad["error"];
    t0 = time.time();
    slow = json.loads(wait_job(submit_command("sleep 30", 1), 15));
    assert slow["status"] == "failed";
    assert "timed out" in slow["error"];
    assert time.time() - t0 < 10;
    shutdown_jobs();
}

test "command job output is capped and cancel kills process group" {
    shutdown_jobs();
    big = json.loads(wait_job(submit_command(f"head -c {MAX_COMMAND_OUTPUT * 2} /dev/zero | tr '\\0' a"), 10));
    assert big["status"] == "done";
    result: str = big["result"];
    tail_len = MAX_COMMAND_OUTPUT // 4;
    head_len = MAX_COMMAND_OUTPUT - tail_len;
    omitted = MAX_COMMAND_OUTPUT * 2 - head_len - tail_len;
    assert result.startswith("a" * head_len + f"\n...[output truncated: {omitted} bytes omitted; ");
    assert result.endswith("]...\n" + "a" * tail_len);
    assert f"full output ({MAX_COMMAND_OUTPUT * 2} bytes, 1 lines) saved to " in result;
    jid = submit_command("sleep 30 & sleep 30; wait");
    pause(0.3);
    t0 = time.time();
    cancel_job(jid);
    res = json.loads(wait_job(jid, 10));
    assert res["status"] == "cancelled";
    assert time.time() - t0 < 5;
    shutdown_jobs();
}

test "job messages are delivered in order through the steer callback" {
    shutdown_jobs();
    gate = _gate();
    seen: list[str] = [];
    def work(cancel: any) -> str {
        gate.started.release();
        gate.event.wait(5);
        seen.append(cancel.steer());
        seen.append(cancel.steer());
        return "ok";
    }
    jid = submit_job("agent", work, True);
    assert _started(gate);
    assert "1 pending" in send_job_message(jid, "first");
    assert "2 pending" in send_job_message(jid, "second", "job-peer");
    assert json.loads(job_status(jid))["pending_messages"] == 2;
    assert send_job_message(jid, "   ").startswith("ERROR");
    gate.event.set();
    assert json.loads(wait_job(jid, 5))["status"] == "done";
    assert seen == ["first\n\n[message from job-peer] second", ""];
    assert send_job_message(jid, "late").startswith("ERROR");
    assert send_job_message("job-missing", "hi").startswith("ERROR: unknown");
    shutdown_jobs();
}

test "command jobs reject messages and have no steer" {
    shutdown_jobs();
    jid = submit_job("plain", _ok);
    assert "does not accept" in send_job_message(jid, "hi");
    wait_job(jid, 5);
    assert not has_parent_messages();
    shutdown_jobs();
}

test "parent inbox keeps replies and drops completion notices already collected" {
    shutdown_jobs();
    gate = _gate();
    jid = submit_job("agent", gate.work, True);
    assert _started(gate);
    assert job_progress(jid, "reading\n  files") == "progress recorded";
    assert "reading files" in jobs_chip();
    assert "↳ reading files" in jobs_summary();
    post_to_parent(jid, "need input");
    gate.event.set();
    wait_job(jid, 5);
    assert has_parent_messages();
    text = take_parent_messages();
    assert text == "[" + jid + " agent] need input";
    assert not has_parent_messages();
    assert jobs_chip() == "";
    assert job_progress(jid, "after").startswith("ERROR");
    kinds = [e[0] for e in take_job_events()];
    assert kinds == ["progress", "reply", "finished"];
    assert take_job_events() == [];
    shutdown_jobs();
}

test "uncollected completion notice reaches the parent steer" {
    shutdown_jobs();
    jid = submit_job("agent", _boom, True);
    job = _JOBS[jid];
    job.done.wait(5);
    steer = steer_with_jobs(None);
    out = steer();
    assert out.startswith("[" + jid + " failed] agent") and "bad input" in out;
    assert steer() == "";
    def base -> str {
        return "user steer";
    }
    post_to_parent(jid, "hello");
    assert steer_with_jobs(base)() == "user steer\n\n[" + jid + " agent] hello";
    assert jobs_summary().startswith(jid);
    shutdown_jobs();
    assert jobs_summary() == "no background jobs";
}
