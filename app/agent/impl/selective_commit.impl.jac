impl commit_parameters -> dict[str, any] {
    return {
        "type": "object",
        "properties": {
            "action": {"type": "string", "enum": ["preview", "apply"]},
            "paths": {"type": "array", "items": {"type": "string"}, "minItems": 1,
                      "description": "Literal relative files, including new or deleted files. Preview compares HEAD to working contents."},
            "hunks": {"type": "array", "items": {"type": "integer", "minimum": 1}, "minItems": 1,
                      "description": "Global hunk numbers from preview. Omit to select entire files."},
            "token": {"type": "string", "description": "Required on apply: preview token for the same paths."},
            "message": {"type": "string", "description": "Required on apply: commit message."}
        },
        "required": ["action", "paths"],
        "additionalProperties": False
    };
}

impl commit_tool(args: dict[str, any]) -> str {
    try {
        return _commit_request(resolve_path("."), args);
    } except ValueError as e {
        return f"ERROR: {e}";
    }
}

impl commit_command(cwd: str, command: str) -> str {
    usage = "usage: /commit preview [--hunks 1,3] PATH... or /commit apply TOKEN \"message\" [--hunks 1,3] PATH...";
    try {
        words = shlex.split(command);
        if len(words) < 3 or words[1] not in ("preview", "apply") {
            return usage;
        }
        args: dict[str, any] = {"action": words[1]};
        rest = words[2:];
        if words[1] == "apply" {
            if len(rest) < 3 {
                return usage;
            }
            args["token"] = rest[0];
            args["message"] = rest[1];
            rest = rest[2:];
        }
        if rest[0] == "--hunks" {
            if len(rest) < 3 {
                return usage;
            }
            args["hunks"] = [int(n) for n in rest[1].split(",")];
            rest = rest[2:];
        }
        args["paths"] = rest[1:] if rest[0] == "--" else rest;
        return _commit_request(cwd, args);
    } except ValueError as e {
        return f"ERROR: {e}";
    }
}

impl _commit_boundary(path: str, boundary: str) -> str {
    full = os.path.realpath(path);
    if boundary and full != boundary and not full.startswith(boundary.rstrip("/") + "/") {
        raise ValueError(f"path escapes commit sandbox: {path}");
    }
    return full;
}

impl _commit_git(repo: str, argv: list[str], idx: str = "", data: str = "") -> str {
    env: dict[str, str] = dict(os.environ);
    for key in list(env) {
        if key.startswith("GIT_") {
            env.pop(key);
        }
    }
    if idx {
        env["GIT_INDEX_FILE"] = idx;
    }
    proc: any = subprocess.run(
        ["git", "--literal-pathspecs", "-c", "core.fsmonitor=false", "-c", "core.splitIndex=false"] + argv,
        cwd=repo, env=env, input=data.encode("utf-8", "surrogateescape"), capture_output=True, timeout=30
    );
    if proc.returncode != 0 {
        if argv == ["rev-parse", "--verify", "--quiet", "HEAD"] and proc.returncode == 1 {
            return "";
        }
        reason = proc.stderr.decode("utf-8", "replace").strip();
        raise ValueError(f"git {argv[0]} failed: {reason}");
    }
    return proc.stdout.decode("utf-8", "surrogateescape");
}

impl _commit_request(cwd: str, args: dict[str, any]) -> str {
    action = args.get("action", "preview");
    if action not in ("preview", "apply") {
        return "ERROR: action must be preview or apply";
    }
    message = args.get("message", "") if action == "apply" else "";
    token = args.get("token", "") if action == "apply" else "";
    if action == "apply" and (not isinstance(token, str) or not token or not isinstance(message, str) or not message.strip()) {
        return "ERROR: apply requires a preview token and commit message";
    }
    files = args.get("paths");
    if not isinstance(files, list) or not files {
        return "ERROR: specify one or more literal file paths";
    }
    hunks = args.get("hunks", []);
    if not isinstance(hunks, list) or ("hunks" in args and not hunks) {
        return "ERROR: specify one or more hunk numbers or omit hunks";
    }
    for number in hunks {
        if not isinstance(number, int) or isinstance(number, bool) or number < 1 {
            return "ERROR: hunk numbers must be positive integers";
        }
    }
    try {
        raw = str(os.environ.get("JACKAL_SANDBOX_ROOT", "")).strip();
        sandbox = os.path.realpath(os.path.expanduser(raw)) if raw else "";
        work = _commit_boundary(cwd, sandbox);
        info = _commit_git(work, ["rev-parse", "--path-format=absolute", "--show-toplevel", "--git-dir", "--git-common-dir"]).splitlines();
        if len(info) != 3 {
            return "ERROR: expected a Git worktree";
        }
        repo = _commit_boundary(info[0], sandbox);
        gitdir = _commit_boundary(info[1], sandbox);
        common = _commit_boundary(info[2], sandbox);
        _commit_boundary(os.path.join(common, "objects"), sandbox);
        index_path = os.path.join(gitdir, "index");
        if os.path.islink(index_path) {
            return "ERROR: refusing a symlinked Git index";
        }
        for marker in ["MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "rebase-merge", "rebase-apply", "sequencer"] {
            if os.path.exists(os.path.join(gitdir, marker)) {
                return "ERROR: finish the current Git operation before committing";
            }
        }
        paths: list[str] = [];
        for name in files {
            if not isinstance(name, str) or not name or os.path.isabs(name) or ".." in name.split("/") or ".git" in name.split("/") {
                return "ERROR: specify literal relative file paths inside the workspace";
            }
            full = os.path.abspath(os.path.join(work, name));
            if _commit_boundary(full, work) != full or (os.path.exists(full) and not os.path.isfile(full)) {
                return f"ERROR: expected a regular file: {name}";
            }
            paths.append(os.path.relpath(full, repo));
        }
        if _commit_git(repo, ["ls-files", "--unmerged"]) {
            return "ERROR: resolve index conflicts before committing";
        }
        with tempfile.TemporaryDirectory(dir=gitdir, prefix="jackal-commit-") as tmp {
            if not token {
                return _commit_plan(repo, index_path, paths, hunks, token, message, tmp);
            }
            lock_path = index_path + ".lock";
            open(lock_path, "xb").close();
            published = False;
            try {
                result = _commit_plan(repo, index_path, paths, hunks, token, message, tmp);
                published = result.startswith("Committed ");
                return result;
            } finally {
                if not published {
                    os.unlink(lock_path);
                }
            }
        }
    } except (OSError, ValueError, subprocess.TimeoutExpired) as e {
        return f"ERROR: {e}";
    }
}

impl _commit_selection(patch: str, hunks: list[int]) -> tuple[str, str] {
    chosen: list[str] = [];
    display: list[str] = [];
    count = 0;
    for section in re.split(r"(?m)(?=^diff --git )", patch) {
        if not section {
            continue;
        }
        pieces = re.split(r"(?m)(?=^@@ )", section);
        header = pieces[0];
        if len(pieces) == 1 {
            header = "";
        } else {
            pieces = pieces[1:];
        }
        picked: list[str] = [];
        for piece in pieces {
            count += 1;
            if not hunks or count in hunks {
                if not picked {
                    display.append(header);
                }
                picked.append(piece);
                display.append(f"[hunk {count}]\n" + piece.split("GIT binary patch\n")[0]);
            }
        }
        if picked {
            if len(picked) != len(pieces) and "\nold mode " in header {
                raise ValueError("select all hunks of files with mode changes");
            }
            chosen.append(header + "".join(picked));
        }
    }
    if hunks and max(hunks) > count {
        raise ValueError(f"unknown hunk number; preview contains {count} hunks");
    }
    return ("".join(chosen), "".join(display));
}

impl _commit_plan(repo: str, index_path: str, paths: list[str], hunks: list[int], token: str, message: str, tmp: str) -> str {
    head = _commit_git(repo, ["rev-parse", "--verify", "--quiet", "HEAD"]).strip();
    idx = os.path.join(tmp, "selection");
    _commit_git(repo, ["read-tree", head or "--empty"], idx);
    base = _commit_git(repo, ["write-tree"], idx).strip();
    _commit_git(repo, ["add", "-A", "--"] + paths, idx);
    work_tree = _commit_git(repo, ["write-tree"], idx).strip();
    if base == work_tree {
        raise ValueError("stale commit preview" if token else "no working-tree changes in the requested files");
    }
    changed = _commit_git(repo, ["diff", "--no-renames", "--name-only", "-z", base, work_tree]).rstrip("\x00").split("\x00");
    for name in changed {
        if name not in paths {
            raise ValueError("select individual files, not directories");
        }
    }
    staged = _commit_git(repo, ["ls-files", "--stage", "-z", "--"] + paths);
    patch = _commit_git(repo, ["diff", "--binary", "--no-ext-diff", "--no-textconv", "--no-color", "--no-renames", "--src-prefix=a/", "--dst-prefix=b/", base, work_tree]);
    state = json.dumps([repo, head, paths, staged, work_tree]);
    digest = hashlib.sha256(state.encode());
    digest.update(patch.encode("utf-8", "surrogateescape"));
    full_token = digest.hexdigest();
    digest.update(json.dumps(sorted(hunks)).encode());
    selection_token = digest.hexdigest() if hunks else full_token;
    if token and token not in (full_token, selection_token) {
        raise ValueError("stale commit preview; preview the paths again");
    }
    (picked, display) = _commit_selection(patch, hunks);
    tree = work_tree;
    if picked != patch {
        _commit_git(repo, ["read-tree", base], idx);
        _commit_git(repo, ["apply", "--cached", "--whitespace=nowarn"], idx, picked);
        tree = _commit_git(repo, ["write-tree"], idx).strip();
    }
    if not token {
        return f"Preview token: {selection_token}\n" + display.encode("utf-8", "replace").decode();
    }
    return _commit_publish(repo, index_path, paths, head, base, tree, message, tmp);
}

impl _commit_publish(repo: str, index_path: str, paths: list[str], head: str, base: str, tree: str, message: str, tmp: str) -> str {
    updated = os.path.join(tmp, "updated");
    if os.path.exists(index_path) {
        shutil.copy2(index_path, updated);
    } else {
        _commit_git(repo, ["read-tree", "--empty"], updated);
    }
    different = _commit_git(repo, ["diff", "--cached", "--no-renames", "--name-only", "-z", tree, "--"] + paths, updated);
    if different {
        names = different.rstrip("\x00").split("\x00");
        delta = _commit_git(repo, ["diff", "--binary", "--no-ext-diff", "--no-textconv", "--no-color", "--no-renames", "--src-prefix=a/", "--dst-prefix=b/", base, tree, "--"] + names);
        if delta {
            _commit_git(repo, ["apply", "--cached", "--3way", "--whitespace=nowarn"], updated, delta);
        }
    }
    lock_path = index_path + ".lock";
    os.replace(updated, lock_path);
    parents = ["-p", head] if head else [];
    oid = _commit_git(repo, ["commit-tree", tree] + parents + ["-F", "-"], data=message.rstrip() + "\n").strip();
    expected = head or "0" * len(oid);
    _commit_git(repo, ["update-ref", "-m", "commit: " + message.strip().splitlines()[0], "HEAD", oid, expected]);
    try {
        os.replace(lock_path, index_path);
    } except OSError as e {
        _commit_git(repo, ["update-ref", "HEAD", expected, oid]);
        raise e;
    }
    return f"Committed {oid}: " + message.strip().splitlines()[0];
}
