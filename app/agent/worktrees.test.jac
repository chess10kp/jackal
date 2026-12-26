import shutil;
import tempfile;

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
