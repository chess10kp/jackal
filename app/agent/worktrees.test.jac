import shutil;

def _worktree_test_repo -> str {
    repo = tempfile.mkdtemp(prefix="jackal git ");
    _worktree_git(repo, ["init"]);
    _worktree_git(repo, ["config", "user.name", "Jackal Tests"]);
    _worktree_git(repo, ["config", "user.email", "tests@example.com"]);
    with open(os.path.join(repo, "tracked"), "w") as f {
        f.write("base\n");
    }
    _worktree_git(repo, ["add", "tracked"]);
    _worktree_git(repo, ["commit", "-m", "base"]);
    return repo;
}

test "worktrees start from HEAD without disturbing dirty parent files" {
    repo = _worktree_test_repo();
    try {
        with open(os.path.join(repo, "tracked"), "w") as f {
            f.write("parent change\n");
        }
        path = create_worktree(repo);
        assert os.path.isabs(path);
        with open(os.path.join(path, "tracked")) as f {
            assert f.read() == "base\n";
        }
        assert path in worktree_command(repo, "/worktree list");
        name = os.path.basename(path);
        assert worktree_command(repo, f"remove {name}").startswith("Removed");
        assert not os.path.exists(path);
        assert path not in worktree_command(repo, "list");
        with open(os.path.join(repo, "tracked")) as f {
            assert f.read() == "parent change\n";
        }
    } finally {
        shutil.rmtree(repo);
    }
}

test "removal protects untracked files and detached commits" {
    repo = _worktree_test_repo();
    try {
        path = create_worktree(repo);
        command = "/worktree remove " + os.path.basename(path);
        with open(os.path.join(path, "new"), "w") as f {
            f.write("isolated change");
        }
        assert "untracked" in worktree_command(repo, command);
        _worktree_git(path, ["add", "new"]);
        _worktree_git(path, ["commit", "-m", "isolated"]);
        assert "detached commits" in worktree_command(repo, command);
        _worktree_git(path, ["branch", "saved"]);
        assert worktree_command(repo, command).startswith("Removed");
        assert _worktree_git(repo, ["show", "saved:new"]) == "isolated change";
    } finally {
        shutil.rmtree(repo);
    }
}

test "worktree commands cannot remove unrelated checkouts or follow traversal" {
    repo = _worktree_test_repo();
    try {
        external = os.path.join(repo, "external");
        _worktree_git(repo, ["worktree", "add", "--detach", external, "HEAD"]);
        assert worktree_command(repo, "remove external").startswith("ERROR:");
        assert worktree_command(repo, "remove ../../external").startswith("ERROR:");
        assert worktree_command(repo, "create ../../other").startswith("ERROR:");
        assert os.path.isfile(os.path.join(external, "tracked"));
        assert worktree_command(repo, "create named").startswith("Created");
        assert worktree_command(repo, "create named").startswith("ERROR:");
        assert worktree_command(repo, "remove named").startswith("Removed");
    } finally {
        shutil.rmtree(repo);
    }
}

test "fusion snapshots dirty files and applies committed and untracked binary edits without touching the index" {
    repo = _worktree_test_repo();
    try {
        head = _worktree_git(repo, ["rev-parse", "HEAD"]);
        with open(os.path.join(repo, "tracked"), "w") as f {
            f.write("staged\n");
        }
        _worktree_git(repo, ["add", "tracked"]);
        with open(os.path.join(repo, "tracked"), "w") as f {
            f.write("working\n");
        }
        with open(os.path.join(repo, "local"), "w") as f {
            f.write("untracked\n");
        }
        with open(os.path.join(repo, ".gitignore"), "w") as f {
            f.write("ignored\n");
        }
        os.mkdir(os.path.join(repo, ".jackal"));
        for name in ["ignored", ".jackal/state"] {
            with open(os.path.join(repo, name), "w") as f {
                f.write("private\n");
            }
        }
        _worktree_git(repo, ["add", "-f", ".jackal/state"]);
        index_file = os.path.join(repo, ".git", "index");
        with open(index_file, "rb") as reader {
            before = reader.read();
        }
        base = fusion_base(repo);
        workspace = create_candidate(repo, base);
        assert os.path.isabs(workspace);
        assert _worktree_git(workspace, ["rev-parse", "HEAD"]) == base;
        assert _worktree_git(workspace, ["show", "HEAD:tracked"]) == "working";
        assert _worktree_git(workspace, ["show", "HEAD:local"]) == "untracked";
        assert not os.path.exists(os.path.join(workspace, ".jackal"));
        assert not os.path.exists(os.path.join(workspace, "ignored"));
        os.mkdir(os.path.join(workspace, ".jackal"));
        with open(os.path.join(workspace, ".jackal", "log"), "w") as f {
            f.write("runtime\n");
        }
        assert candidate_patch(repo, workspace, base) == b"";
        with open(os.path.join(workspace, "tracked"), "a") as f {
            f.write("committed\n");
        }
        _worktree_git(workspace, ["commit", "-am", "candidate"]);
        binary = b"\x00\xff\x80\x01\n";
        with open(os.path.join(workspace, "new [1]"), "wb") as writer {
            writer.write(binary);
        }
        patch = candidate_patch(repo, workspace, base);
        with open(os.path.join(repo, "local"), "w") as f {
            f.write("later\n");
        }
        assert "Applied" in apply_candidate(repo, base, patch);
        with open(os.path.join(repo, "tracked")) as f {
            assert f.read() == "working\ncommitted\n";
        }
        with open(os.path.join(repo, "new [1]"), "rb") as reader {
            assert reader.read() == binary;
        }
        with open(os.path.join(repo, "local")) as f {
            assert f.read() == "later\n";
        }
        assert not os.path.exists(os.path.join(repo, ".jackal", "log"));
        assert _worktree_git(repo, ["rev-parse", "HEAD"]) == head;
        with open(index_file, "rb") as reader {
            assert reader.read() == before;
        }
    } finally {
        shutil.rmtree(repo);
    }
}

test "fusion refuses stale whole-file preimages before applying any path" {
    repo = _worktree_test_repo();
    try {
        original = "".join([str(i) + "\n" for i in range(20)]);
        with open(os.path.join(repo, "tracked"), "w") as f {
            f.write(original);
        }
        base = fusion_base(repo);
        workspace = create_candidate(repo, base);
        with open(os.path.join(workspace, "tracked"), "a") as f {
            f.write("candidate\n");
        }
        with open(os.path.join(workspace, "another"), "w") as f {
            f.write("also candidate\n");
        }
        patch = candidate_patch(repo, workspace, base);
        with open(os.path.join(repo, "tracked"), "w") as f {
            f.write("later edit\n" + original);
        }
        try {
            apply_candidate(repo, base, patch);
            assert False, "expected stale candidate rejection";
        } except ValueError as exc {
            assert "stale" in str(exc).lower();
        }
        with open(os.path.join(repo, "tracked")) as f {
            assert f.read() == "later edit\n" + original;
        }
        assert not os.path.exists(os.path.join(repo, "another"));
    } finally {
        shutil.rmtree(repo);
    }
}

test "fusion rejects runtime paths and symlinked destinations" {
    repo = _worktree_test_repo();
    try {
        base = fusion_base(repo);
        workspace = create_candidate(repo, base);
        os.mkdir(os.path.join(workspace, "nested"));
        with open(os.path.join(workspace, "nested", "result"), "w") as f {
            f.write("candidate\n");
        }
        patch = candidate_patch(repo, workspace, base);
        os.symlink(repo, os.path.join(repo, "nested"));
        for unsafe in [patch, patch.replace(b"nested/", b".jackal/"), patch.replace(b"nested/", b"sub/../")] {
            try {
                apply_candidate(repo, base, unsafe);
                assert False, "expected unsafe destination rejection";
            } except ValueError {
                continue;
            }
        }
        assert not os.path.exists(os.path.join(repo, "result"));
        assert not os.path.exists(os.path.join(repo, ".jackal", "result"));
    } finally {
        shutil.rmtree(repo);
    }
}
