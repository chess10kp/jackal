impl _worktree_bytes(cwd: str, args: list[str], idx: str = "", data: bytes = b"") -> bytes {
    env = _git_child_env(True);
    if idx {
        env["GIT_INDEX_FILE"] = idx;
    }
    try {
        result: any = None;
        with released() {
            result = subprocess.run(
                ["git", "-c", "core.fsmonitor=false", "-c", "core.splitIndex=false"] + args,
                cwd=cwd, env=env, input=data, capture_output=True, timeout=120
            );
        }
    } except (OSError, subprocess.TimeoutExpired) as exc {
        raise ValueError(f"Git worktree operation failed: {exc}");
    }
    if result.returncode != 0 {
        reason = result.stderr.decode("utf-8", "replace").strip();
        raise ValueError(reason or "Git worktree operation failed");
    }
    return result.stdout;
}

impl _worktree_git(cwd: str, args: list[str]) -> str {
    return _worktree_bytes(cwd, args).decode("utf-8", "strict").rstrip("\n");
}

impl _worktree_dir(cwd: str) -> str {
    common = _worktree_git(cwd, ["rev-parse", "--path-format=absolute", "--git-common-dir"]);
    base: str = os.path.join(os.path.realpath(common), "jackal-worktrees");
    sandbox = _sandbox_root();
    if sandbox and not path_inside(sandbox, base) {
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

impl _add_worktree(cwd: str, name: str, rev: str = "HEAD") -> str {
    path = _worktree_path(_worktree_dir(cwd), name);
    if os.path.lexists(path) {
        raise ValueError(f"Worktree path already exists: {path}");
    }
    _worktree_git(cwd, ["worktree", "add", "--detach", path, rev]);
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
        if path in _ACTIVE_WORKSPACES or path_inside(path, cwd, True) {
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

impl _fusion_repo(cwd: str, base: str) -> str {
    info = _worktree_git(cwd, ["rev-parse", "--path-format=absolute", "--show-toplevel", "--git-dir", "--git-common-dir"]).split("\n");
    if len(info) != 3 {
        raise ValueError("Expected a Git working tree");
    }
    sandbox = _sandbox_root();
    if sandbox {
        for path in info + [os.path.join(info[2], "objects")] {
            if not path_inside(sandbox, path, True) {
                raise ValueError("Fusion repository escapes JACKAL_SANDBOX_ROOT");
            }
        }
    }
    repo = os.path.realpath(info[0]);
    if base != "" {
        if not re.fullmatch(r"[0-9a-f]{40}([0-9a-f]{24})?", base) or _worktree_git(repo, ["cat-file", "-t", base]) != "commit" {
            raise ValueError("Expected a fusion snapshot commit");
        }
    }
    return repo;
}

impl _fusion_snapshot(repo: str, idx: str) {
    paths = ["--", ".", ":(exclude,glob)**/.jackal", ":(exclude,glob)**/.jackal/**"];
    tracked = _worktree_bytes(repo, ["ls-files", "--stage", "-z"] + paths);
    _worktree_bytes(repo, ["update-index", "-z", "--index-info"], idx, tracked);
    _worktree_bytes(repo, ["add", "-A"] + paths, idx);
}

impl fusion_base(cwd: str) -> str {
    repo = _fusion_repo(cwd, "");
    try {
        with tempfile.TemporaryDirectory(prefix="jackal-fusion-") as tmp {
            idx = os.path.join(tmp, "index");
            _fusion_snapshot(repo, idx);
            tree = _worktree_bytes(repo, ["write-tree"], idx).decode("ascii", "strict").strip();
            head = _worktree_git(repo, ["rev-parse", "--revs-only", "HEAD"]);
            parents = ["-p", head] if head else [];
            return _worktree_git(repo, [
                "-c", "user.name=Jackal", "-c", "user.email=jackal@localhost",
                "commit-tree", tree, "-m", "Jackal fusion snapshot"
            ] + parents);
        }
    } except OSError as exc {
        raise ValueError(f"Cannot snapshot working tree: {exc}");
    }
}

impl create_candidate(cwd: str, base: str) -> str {
    repo = _fusion_repo(cwd, base);
    return _add_worktree(repo, "fusion-" + uuid.uuid4().hex[:12], base);
}

impl _fusion_diff(repo: str, idx: str, base: str) -> tuple[bytes, list[str]] {
    diff = ["diff", "--cached", "--no-ext-diff", "--no-textconv", "--no-color", "--no-renames"];
    raw = _worktree_bytes(repo, diff + ["--raw", "-z", base, "--"], idx);
    names: list[str] = [];
    if not raw {
        return (b"", names);
    }
    fields = raw.decode("utf-8", "strict").split("\x00");
    for i in range(0, len(fields) - 1, 2) {
        modes = fields[i][1:].split(" ");
        name = fields[i + 1];
        for mode in modes[:2] {
            if mode not in ["000000", "100644", "100755"] {
                raise ValueError(f"Unsafe fusion file type: {name}");
            }
        }
        for part in name.split("/") {
            if part.lower() in ["", ".", "..", ".git", ".jackal"] or "\\" in part {
                raise ValueError(f"Unsafe fusion path: {name}");
            }
        }
        full = os.path.join(repo, name);
        if os.path.realpath(full) != full or (os.path.lexists(full) and not os.path.isfile(full)) {
            raise ValueError(f"Unsafe fusion destination: {name}");
        }
        names.append(name);
    }
    patch = _worktree_bytes(repo, diff + ["--binary", "--full-index", "--src-prefix=a/", "--dst-prefix=b/", base, "--"], idx);
    return (patch, names);
}

impl candidate_patch(cwd: str, workspace: str, base: str) -> bytes {
    repo = _fusion_repo(cwd, base);
    managed = _worktree_dir(repo);
    if workspace not in _managed_worktrees(repo, managed) or _fusion_repo(workspace, base) != workspace or _worktree_dir(workspace) != managed {
        raise ValueError("Expected a managed fusion worktree in this repository");
    }
    try {
        with tempfile.TemporaryDirectory(prefix="jackal-fusion-") as tmp {
            idx = os.path.join(tmp, "index");
            _fusion_snapshot(workspace, idx);
            return _fusion_diff(workspace, idx, base)[0];
        }
    } except OSError as exc {
        raise ValueError(f"Cannot capture fusion candidate: {exc}");
    }
}

impl apply_candidate(cwd: str, base: str, patch: bytes) -> str {
    repo = _fusion_repo(cwd, base);
    try {
        with tempfile.TemporaryDirectory(prefix="jackal-fusion-") as tmp {
            idx = os.path.join(tmp, "index");
            _worktree_bytes(repo, ["read-tree", base], idx);
            _worktree_bytes(repo, ["apply", "--cached", "--whitespace=nowarn"], idx, patch);
            with _EDIT_LOCK {
                (delta, names) = _fusion_diff(repo, idx, base);
                if not names {
                    raise ValueError("Fusion candidate has no changes");
                }
                _worktree_bytes(repo, ["read-tree", base], idx);
                paths = ("\x00".join(names) + "\x00").encode();
                _worktree_bytes(repo, ["update-index", "--add", "--remove", "-z", "--stdin"], idx, paths);
                if _worktree_bytes(repo, ["diff", "--cached", "--name-only", "-z", base, "--"], idx) {
                    raise ValueError("Stale fusion candidate: affected files changed since the snapshot");
                }
                _worktree_bytes(repo, ["apply", "--index", "--whitespace=nowarn"], idx, delta);
                return f"Applied fusion candidate to {len(names)} file(s) without staging or committing.";
            }
        }
    } except OSError as exc {
        raise ValueError(f"Cannot apply fusion candidate: {exc}");
    }
}
