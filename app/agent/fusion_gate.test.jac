import os;
import tempfile;
import from .sync { start_session_thread, join_thread, pause }
import from .turn_control { TurnCancel }

def _candidate(patch: bytes, status: str = "done", passed: bool = True) -> dict[str, any] {
    return {"status": status, "passed": passed, "patch": patch, "detail": ""};
}

test "fusion waits for the entire group and rejects empty or unsuccessful candidates" {
    rows: list[dict[str, any]] = [];
    assert select_candidate(rows) == -1;
    rows.append(_candidate(b""));
    rows.append(_candidate(b"bad", "done", False));
    rows.append(_candidate(b"bad", "failed"));
    rows.append(_candidate(b"bad", "cancelled"));
    assert select_candidate(rows) == -1;
    rows.append(_candidate(b"ok"));
    rows.append(_candidate(b"bad"));
    assert select_candidate(rows) == 4;
    rows.append(_candidate(b"", "queued", False));
    assert select_candidate(rows) == -1;
    rows[6]["status"] = "running";
    assert select_candidate(rows) == -1;
}

test "fusion counts exact binary matches before size and original order" {
    rows: list[dict[str, any]] = [
        _candidate(b"x"), _candidate(b"a\x00\xff"), _candidate(b"a\x00\xfe")
    ];
    assert select_candidate(rows) == 0;
    rows.append(_candidate(b"a\x00\xfe"));
    assert select_candidate(rows) == 2;
    rows.append(_candidate(b"a\x00\xff"));
    assert select_candidate(rows) == 1;
    rows.append(_candidate(b"x"));
    assert select_candidate(rows) == 0;
}

test "fusion runs shell syntax in the workspace and caps failing stderr" {
    with tempfile.TemporaryDirectory() as tmp_dir {
        workspace = os.path.join(tmp_dir, "candidate 'one'");
        os.mkdir(workspace);
        with open(os.path.join(workspace, "input"), "w") as f {
            f.write("candidate output");
        }
        ok = verify_candidate(workspace, "test -f input && cat < input", None);
        assert ok["passed"] and ok["detail"] == "candidate output";
        bad = verify_candidate(workspace, "head -c 150000 /dev/zero >&2; exit 7", TurnCancel());
        assert not bad["passed"] and "exit code 7" in bad["detail"];
        assert "output truncated" in bad["detail"] and len(bad["detail"]) < 150000;
    }
}

test "fusion rejects blank verification and never starts a pre-cancelled command" {
    with tempfile.TemporaryDirectory() as workspace {
        assert not verify_candidate(workspace, "  ", None)["passed"];
        result = verify_candidate(workspace, "touch ran", TurnCancel(cancelled=True));
        assert not result["passed"] and "cancelled" in result["detail"];
        assert not os.path.exists(os.path.join(workspace, "ran"));
    }
}

test "fusion does not treat partial output from a cancelled verifier as a pass" {
    with tempfile.TemporaryDirectory() as workspace {
        token = TurnCancel();
        def interrupt {
            pause(0.2);
            token.cancelled = True;
        }
        timer = start_session_thread(interrupt);
        result = verify_candidate(workspace, "echo ok; sleep 5 & wait", token);
        join_thread(timer);
        assert not result["passed"] and "cancelled" in result["detail"];
    }
}
