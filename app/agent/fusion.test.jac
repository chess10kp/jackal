import shutil;
import from .sync { session_event }
import tempfile;
import from .jobs { MAX_CONCURRENT_JOBS, wait_job, shutdown_jobs }
import from .session_state { plugins, get_model_state, set_model_state }
import from .tools { default_registry }
import from .worktrees { _worktree_git }

def _fusion_repo -> str {
    repo = tempfile.mkdtemp(prefix="jackal fusion ");
    _worktree_git(repo, ["init"]);
    _worktree_git(repo, ["config", "user.name", "Jackal Tests"]);
    _worktree_git(repo, ["config", "user.email", "tests@example.com"]);
    _worktree_git(repo, ["commit", "--allow-empty", "-m", "base"]);
    return repo;
}

test "fusion requires a bounded count, quoted nonempty gate and task before snapshotting" {
    for command in [
        "/fuse 1 'true' work", "/fuse 5 'true' work", "/fuse 2 true work",
        "/fuse 2 \"unterminated work", "/fuse 2 \"\" work", "/fuse 2 'true'",
        "/fuse 2 'true'work", "/fuse apply id 1 extra"
    ] {
        assert fusion_command(".", command).startswith("Usage:"), command;
    }
}

def _exercise_fusion(gate: str, changed: bool) {
    repo = _fusion_repo();
    old_model = get_model_state();
    old_reg = plugins.reg;
    old_script: any = os.environ.get("JACKAL_MOCK_SCRIPT");
    script = os.path.join(repo, ".git", "fusion.json");
    try {
        with open(script, "w") as f {
            f.write('[{"tool_calls":[{"name":"write_file","args":{"path":"result","content":"original"}}]}]');
        }
        os.environ["JACKAL_MOCK_SCRIPT"] = script;
        set_model_state("mock");
        plugins.reg = default_registry();
        started = fusion_command(repo, "/fuse 2 \"" + gate + "\" don't lose  this spacing");
        assert started.startswith("Fusion "), started;
        key = started.split()[1].rstrip(":");
        run = _FUSIONS[key];
        for row in run.rows {
            wait_job(str(row["job"]), 10);
        }
        status = fusion_command(repo, "/fuse status " + key);
        assert "don't lose  this spacing" in status, status;
        assert run.rows[0]["workspace"] != run.rows[1]["workspace"], status;
        for row in run.rows {
            assert row["status"] == "done" and row["workspace"] in status, status;
        }
        assert key in fusion_command(repo, "/fuse");
        other = os.path.dirname(repo);
        assert key not in fusion_command(other, "/fuse");
        assert "unknown fusion" in fusion_command(other, "/fuse apply " + key);
        assert "1..2" in fusion_command(repo, "/fuse apply " + key + " 0");
        assert "1..2" in fusion_command(repo, "/fuse cancel " + key + " 3");
        path = os.path.join(repo, "result");
        assert not os.path.exists(path);
        if changed {
            assert "verification changed the patch" in status, status;
            assert fusion_command(repo, "/fuse apply " + key).startswith("ERROR:");
            for n in ["1", "2"] {
                assert "not verified" in fusion_command(repo, "/fuse apply " + key + " " + n);
            }
            assert not os.path.exists(path);
        } else {
            assert "winner: candidate" in status, status;
            for row in run.rows {
                with open(os.path.join(row["workspace"], "result"), "w") as f {
                    f.write("unverified later edit");
                }
            }
            diff = fusion_command(repo, "/fuse diff " + key);
            assert "+original" in diff and "later edit" not in diff, diff;
            assert not os.path.exists(path);
            applied = fusion_command(repo, "/fuse apply " + key);
            assert not applied.startswith("ERROR:"), applied;
            with open(path) as f {
                assert f.read() == "original";
            }
            assert _worktree_git(repo, ["status", "--porcelain"]) == "?? result";
        }
    } finally {
        shutdown_jobs();
        plugins.reg = old_reg;
        set_model_state(old_model);
        if old_script is None {
            os.environ.pop("JACKAL_MOCK_SCRIPT", None);
        } else {
            os.environ["JACKAL_MOCK_SCRIPT"] = str(old_script);
        }
        for key in [k for k in _FUSIONS] {
            if _FUSIONS[key].cwd == os.path.realpath(repo) {
                _FUSIONS.pop(key);
            }
        }
        shutil.rmtree(repo);
    }
}

test "fusion only applies the stored verified patch on explicit request in the owning directory" {
    _exercise_fusion("test -f result", False);
}

test "a successful check that changed the candidate cannot authorize even a numbered apply" {
    _exercise_fusion("echo changed > result", True);
}

test "cancelling queued candidates individually or together never needs a free worker" {
    repo = _fusion_repo();
    release = session_event();
    def hold(cancel: any) -> str {
        release.wait(10);
        return "released";
    }
    try {
        for i in range(MAX_CONCURRENT_JOBS) {
            submit_job("occupy pool", hold);
        }
        started = fusion_command(repo, "/fuse 2 'true' work");
        assert started.startswith("Fusion "), started;
        key = started.split()[1].rstrip(":");
        fusion_command(repo, "/fuse cancel " + key + " 2");
        status = fusion_command(repo, "/fuse status " + key);
        assert "1. queued" in status and "2. cancelled" in status, status;
        fusion_command(repo, "/fuse cancel " + key);
        status = fusion_command(repo, "/fuse status " + key);
        assert "1. cancelled" in status and "no verified candidate" in status, status;
        assert fusion_command(repo, "/fuse apply " + key).startswith("ERROR:");
        _FUSIONS.pop(key);
    } finally {
        release.set();
        shutdown_jobs();
        shutil.rmtree(repo);
    }
}
