import os;
import subprocess;
import tempfile;

def _sc_git(repo: str, argv: list[str]) -> str {
    env: dict[str, str] = dict(os.environ);
    for key in [k for k in env] {
        if key.startswith("GIT_") {
            env.pop(key);
        }
    }
    return subprocess.run(["git"] + argv, cwd=repo, env=env, check=True, capture_output=True, text=True).stdout;
}

def _sc_write(repo: str, name: str, text: str) {
    with open(os.path.join(repo, name), "w") as f {
        f.write(text);
    }
}

def _sc_start(repo: str) -> str {
    _sc_git(repo, ["init"]);
    _sc_git(repo, ["config", "user.email", "jackal@example.com"]);
    _sc_git(repo, ["config", "user.name", "Jackal Tests"]);
    _sc_git(repo, ["config", "commit.gpgsign", "false"]);
    text = "".join([str(i) + "\n" for i in range(40)]);
    _sc_write(repo, "sample", text);
    _sc_write(repo, "other", "original\n");
    _sc_git(repo, ["add", "sample", "other"]);
    _sc_git(repo, ["commit", "-m", "base"]);
    return text;
}

def _sc_token(preview: str) -> str {
    assert preview.startswith("Preview token: "), preview;
    return preview.splitlines()[0].split()[-1];
}

test "selecting a hunk preserves independent staged and unstaged edits in both files" {
    with tempfile.TemporaryDirectory() as repo {
        base = _sc_start(repo);
        staged = base.replace("11\n", "eleven\n");
        _sc_write(repo, "sample", staged);
        _sc_write(repo, "other", "staged\n");
        _sc_git(repo, ["add", "sample", "other"]);
        work = staged.replace("22\n", "twenty two\n").replace("33\n", "thirty three\n");
        _sc_write(repo, "sample", work);
        _sc_write(repo, "other", "unstaged\n");
        preview = commit_command(repo, "/commit preview sample");
        token = _sc_token(preview);
        assert "[hunk 3]" in preview;
        assert _sc_git(repo, ["show", ":sample"]) == staged;
        result = commit_command(repo, f"/commit apply {token} 'only middle' --hunks 2 sample");
        assert result.startswith("Committed "), result;
        assert _sc_git(repo, ["show", "HEAD:sample"]) == base.replace("22\n", "twenty two\n");
        assert _sc_git(repo, ["show", ":sample"]) == staged.replace("22\n", "twenty two\n");
        assert _sc_git(repo, ["show", "HEAD:other"]) == "original\n";
        assert _sc_git(repo, ["show", ":other"]) == "staged\n";
        with open(os.path.join(repo, "sample")) as f {
            assert f.read() == work;
        }
        with open(os.path.join(repo, "other")) as f {
            assert f.read() == "unstaged\n";
        }
    }
}

test "whole file selection handles literal new paths and deletions" {
    with tempfile.TemporaryDirectory() as repo {
        _sc_start(repo);
        os.unlink(os.path.join(repo, "sample"));
        _sc_write(repo, "new [1]", "created\n");
        _sc_write(repo, "new 1", "excluded\n");
        token = _sc_token(commit_command(repo, "/commit preview sample 'new [1]'"));
        result = commit_command(repo, f"/commit apply {token} 'replace' sample 'new [1]'");
        assert result.startswith("Committed "), result;
        assert _sc_git(repo, ["ls-tree", "--name-only", "HEAD"]) == "new [1]\nother\n";
        assert _sc_git(repo, ["diff", "--cached"]) == "";
        assert _sc_git(repo, ["show", "HEAD:new [1]"]) == "created\n";
    }
}

test "selective commits ignore inherited Git object storage and accept option-like paths" {
    with tempfile.TemporaryDirectory() as repo {
        _sc_start(repo);
        _sc_write(repo, "--hunks", "literal\n");
        previous = os.environ.get("GIT_OBJECT_DIRECTORY");
        try {
            os.environ["GIT_OBJECT_DIRECTORY"] = os.path.join(repo, "missing");
            token = _sc_token(commit_command(repo, "/commit preview -- --hunks"));
            result = commit_command(repo, f"/commit apply {token} literal -- --hunks");
            assert result.startswith("Committed "), result;
            assert _sc_git(repo, ["show", "HEAD:--hunks"]) == "literal\n";
        } finally {
            if previous is None {
                os.environ.pop("GIT_OBJECT_DIRECTORY", None);
            } else {
                os.environ["GIT_OBJECT_DIRECTORY"] = previous;
            }
        }
    }
}

test "stale content, staged edits and path escapes cannot publish a commit" {
    with tempfile.TemporaryDirectory() as repo {
        _sc_start(repo);
        head = _sc_git(repo, ["rev-parse", "HEAD"]);
        _sc_write(repo, "other", "first\n");
        token = _sc_token(commit_command(repo, "/commit preview other"));
        _sc_write(repo, "other", "second\n");
        assert "stale" in commit_command(repo, f"/commit apply {token} old other");
        token = _sc_token(commit_command(repo, "/commit preview other"));
        _sc_git(repo, ["add", "other"]);
        assert "stale" in commit_command(repo, f"/commit apply {token} old other");
        assert commit_command(repo, "/commit preview ../other").startswith("ERROR:");
        assert commit_command(repo, "/commit preview --hunks 9 other").startswith("ERROR:");
        assert _sc_git(repo, ["rev-parse", "HEAD"]) == head;
        assert _sc_git(repo, ["show", ":other"]) == "second\n";
    }
}

test "overlapping staged content fails without changing HEAD, index or working file" {
    with tempfile.TemporaryDirectory() as repo {
        _sc_start(repo);
        head = _sc_git(repo, ["rev-parse", "HEAD"]);
        _sc_write(repo, "other", "staged\n");
        _sc_git(repo, ["add", "other"]);
        _sc_write(repo, "other", "working\n");
        token = _sc_token(commit_command(repo, "/commit preview other"));
        assert commit_command(repo, f"/commit apply {token} overlap other").startswith("ERROR:");
        assert _sc_git(repo, ["rev-parse", "HEAD"]) == head;
        assert _sc_git(repo, ["show", ":other"]) == "staged\n";
        with open(os.path.join(repo, "other")) as f {
            assert f.read() == "working\n";
        }
        assert not os.path.exists(os.path.join(repo, ".git", "index.lock"));
    }
}
