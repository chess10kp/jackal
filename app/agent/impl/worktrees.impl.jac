impl _worktree_git(cwd: str, args: list[str]) -> str {
    env = _jac_child_env();
    for key in ["GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_INDEX_FILE", "GIT_PREFIX"] {
        env.pop(key, None);
    }
    try {
        result = subprocess.run(
            ["git"] + args, cwd=cwd, env=env, stdin=subprocess.DEVNULL,
            capture_output=True, text=True, timeout=120
        );
    } except (OSError, subprocess.TimeoutExpired) as exc {
        raise ValueError(f"Git worktree operation failed: {exc}");
    }
    if result.returncode != 0 {
        raise ValueError(result.stderr.strip() or "Git worktree operation failed");
    }
    return result.stdout.rstrip("\n");
}

impl _worktree_dir(cwd: str) -> str {
    common = _worktree_git(cwd, ["rev-parse", "--path-format=absolute", "--git-common-dir"]);
    base: str = os.path.join(os.path.realpath(common), "jackal-worktrees");
    sandbox = _sandbox_root();
    if sandbox and not base.startswith(os.path.realpath(sandbox).rstrip("/") + "/") {
        raise ValueError("Git worktree directory escapes JACKAL_SANDBOX_ROOT");
    }
    if os.path.islink(base) {
        raise ValueError("Refusing symlinked Jackal worktree directory");
    }
    return base;
}

impl _worktree_path(base: str, name: str) -> str {
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]{0,79}", name) {
        raise ValueError("Invalid worktree name; use letters, numbers, dots, underscores or dashes");
    }
    return os.path.join(base, name);
}

impl _add_worktree(cwd: str, name: str) -> str {
    path = _worktree_path(_worktree_dir(cwd), name);
    if os.path.lexists(path) {
        raise ValueError(f"Worktree path already exists: {path}");
    }
    _worktree_git(cwd, ["worktree", "add", "--detach", path, "HEAD"]);
    return path;
}

impl create_worktree(cwd: str) -> str {
    return _add_worktree(cwd, "agent-" + uuid.uuid4().hex[:12]);
}

impl _managed_worktrees(cwd: str, base: str) -> list[str] {
    records = _worktree_git(cwd, ["worktree", "list", "--porcelain", "-z"]);
    paths: list[str] = [];
    for field in records.split("\x00") {
        if field.startswith("worktree ") {
            path = field[9:];
            if os.path.dirname(path) == base and not os.path.islink(path) {
                paths.append(path);
            }
        }
    }
    return paths;
}

impl _remove_worktree(cwd: str, base: str, name: str) -> str {
    path = _worktree_path(base, name);
    with _EDIT_LOCK {
        if path not in _managed_worktrees(cwd, base) or not os.path.isdir(path) {
            raise ValueError(f"Unknown Jackal worktree: {name}");
        }
        current_dir: str = os.path.realpath(cwd);
        if path in _ACTIVE_WORKSPACES or current_dir == path or current_dir.startswith(path + "/") {
            raise ValueError(f"Worktree is in use: {name}");
        }
        if _worktree_git(path, ["status", "--porcelain", "--ignored", "--untracked-files=normal"]) {
            raise ValueError(f"Worktree {name} has changes, untracked or ignored files; save them first");
        }
        if not _worktree_git(path, ["for-each-ref", "--contains=HEAD", "--count=1", "refs/heads", "refs/tags", "refs/remotes"]) {
            raise ValueError(f"Worktree {name} has detached commits; create a branch or tag first");
        }
        _worktree_git(cwd, ["worktree", "remove", path]);
    }
    return f"Removed worktree {name}";
}

impl worktree_command(cwd: str, command: str) -> str {
    parts = command.split();
    if parts and parts[0] in ["/worktree", "worktree"] {
        parts = parts[1:];
    }
    try {
        if not parts or parts == ["list"] {
            paths = _managed_worktrees(cwd, _worktree_dir(cwd));
            return "\n".join(paths) if paths else "No Jackal worktrees.";
        }
        if parts[0] == "create" and len(parts) <= 2 {
            path = create_worktree(cwd) if len(parts) == 1 else _add_worktree(cwd, parts[1]);
            return f"Created worktree {path}";
        }
        if parts[0] == "remove" and len(parts) == 2 {
            return _remove_worktree(cwd, _worktree_dir(cwd), parts[1]);
        }
    } except ValueError as exc {
        return f"ERROR: {exc}";
    }
    return "Usage: /worktree list | create [NAME] | remove NAME";
}
