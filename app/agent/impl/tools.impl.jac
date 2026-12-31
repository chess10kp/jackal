impl _sandbox_root -> str {
    raw: str = str(os.environ.get(SANDBOX_ROOT_ENV, "")).strip();
    return os.path.realpath(os.path.expanduser(raw)) if raw else "";
}

impl set_skill_read_allowlist(files: list[str], roots: list[str]) {
    SKILL_READ_FILES.clear();
    for f in files {
        if f {
            SKILL_READ_FILES.append(os.path.realpath(f));
        }
    }
    SKILL_READ_ROOTS.clear();
    for r in roots {
        if r {
            SKILL_READ_ROOTS.append(os.path.realpath(r));
        }
    }
}

impl clear_skill_read_allowlist {
    SKILL_READ_FILES.clear();
    SKILL_READ_ROOTS.clear();
}

impl _skill_read_allowed(target: str) -> bool {
    if SKILL_READ_FILES and os.path.realpath(target) in SKILL_READ_FILES {
        return True;
    }
    for base in SKILL_READ_ROOTS {
        if base != os.sep and path_inside(base, target, True) {
            return True;
        }
    }
    return False;
}

impl get_tool_workspace -> str {
    return str(getattr(_TOOL_SCOPE, "path", ""));
}

impl set_tool_workspace(path: str) -> str {
    previous = get_tool_workspace();
    scope: str = os.path.realpath(path) if path else "";
    if scope == previous {
        return previous;
    }
    with _EDIT_LOCK {
        if scope {
            sandbox = _sandbox_root();
            if sandbox and not path_inside(sandbox, scope, True) {
                raise ValueError(f"workspace escapes {SANDBOX_ROOT_ENV}: {path}");
            }
            if not os.path.isdir(scope) {
                raise ValueError(f"workspace is not a directory: {path}");
            }
            _ACTIVE_WORKSPACES[scope] = _ACTIVE_WORKSPACES.get(scope, 0) + 1;
        }
        if previous {
            _ACTIVE_WORKSPACES[previous] -= 1;
            if not _ACTIVE_WORKSPACES[previous] {
                _ACTIVE_WORKSPACES.pop(previous);
            }
        }
        _TOOL_SCOPE.path = scope;
    }
    return previous;
}

impl resolve_path(path: str) -> str {
    if not path {
        raise ValueError("path must not be empty");
    }
    scope = get_tool_workspace();
    if scope {
        resolved: str = os.path.realpath(os.path.join(scope, path));
        if not path_inside(scope, resolved, True) and not _spill_readable(resolved) {
            raise ValueError(f"path escapes tool workspace ({scope}): {path}");
        }
        return resolved;
    }
    full: str = path if os.path.isabs(path) else os.path.join(os.getcwd(), path);
    sandbox: str = _sandbox_root();
    if sandbox and not path_inside(sandbox, full, True) and not _skill_read_allowed(full) and not _spill_readable(full) {
        raise ValueError(f"path escapes {SANDBOX_ROOT_ENV} ({sandbox}): {path}");
    }
    return full;
}

impl read_file(path: str, offset: int = 0, limit: int = 0, hashline: bool = False) -> str {
    full = resolve_path(path);
    if offset <= 0 and limit <= 0 and not hashline {
        with open(full, "r", errors="replace") as f {
            text = f.read();
        }
        if len(text) <= MAX_TOOL_OUTPUT and text.count("\n") < READ_LINE_CAP {
            return text;
        }
        lines = text.split("\n");
        out: list[str] = [];
        size = 0;
        for line in lines[:READ_LINE_CAP] {
            if size + len(line) + 1 > MAX_TOOL_OUTPUT {
                if not out {
                    out.append(line[:MAX_TOOL_OUTPUT]);
                }
                break;
            }
            out.append(line);
            size += len(line) + 1;
        }
        out.append(f"... [truncated; continue with offset={len(out) + 1}]");
        return "\n".join(out);
    }
    with open(full, "r", encoding="utf-8", errors="replace", newline="") as f {
        raw = f.read();
    }
    (rows, nl, trailing) = _split_lines(raw);
    total = len(rows);
    start = max(offset, 1);
    if total and start > total {
        return f"ERROR: offset {start} is past end of file ({total} lines)";
    }
    stop = total if limit <= 0 else min(total, start - 1 + limit);
    stop = min(stop, start - 1 + READ_LINE_CAP);
    out: list[str] = [f"[{path}#{_file_tag(raw)}]"] if hashline else [];
    size = 0;
    i = start - 1;
    while i < stop {
        line = rows[i].rstrip("\r");
        row = f"{i + 1}:{_line_hash(line)}|{line}" if hashline else line;
        if i > start - 1 and size + len(row) + 1 > MAX_TOOL_OUTPUT {
            break;
        }
        out.append(row);
        size += len(row) + 1;
        i += 1;
    }
    if i < total and (limit <= 0 or i < start - 1 + limit) {
        out.append(f"... [truncated; continue with offset={i + 1}]");
    }
    return "\n".join(out);
}

impl _resolve_write_path(path: str) -> str {
    full = os.path.realpath(resolve_path(path));
    if full in _SPILL_OWNERS {
        raise ValueError(f"saved command output is read-only: {path}");
    }
    sandbox = _sandbox_root();
    if sandbox and not path_inside(sandbox, full, True) {
        raise ValueError(f"path escapes {SANDBOX_ROOT_ENV} ({sandbox}): {path}");
    }
    return full;
}

impl _spill_readable(full: str) -> bool {
    owner = _SPILL_OWNERS.get(os.path.realpath(full));
    if owner is None {
        return False;
    }
    scope = get_tool_workspace();
    return owner == scope or (not scope and owner not in _ACTIVE_WORKSPACES);
}

impl _spill_open(owner: str) -> tuple[any, str] {
    with _EDIT_LOCK {
        if not _SPILL["dir"] {
            _SPILL["dir"] = os.path.realpath(tempfile.mkdtemp(prefix="jackal-output-"));
            atexit.register(_spill_cleanup);
        }
        _SPILL["seq"] += 1;
        path = os.path.join(_SPILL["dir"], f"cmd-{_SPILL['seq']}.log");
        handle = open(path, "xb");
        _SPILL_OWNERS[path] = owner;
    }
    return (handle, path);
}

impl _spill_cleanup {
    if _SPILL["dir"] {
        shutil.rmtree(_SPILL["dir"], ignore_errors=True);
    }
    _SPILL_OWNERS.clear();
    _SPILL["dir"] = "";
}

impl _line_hash(line: str) -> str {
    return hashlib.sha1(line.encode("utf-8", "surrogatepass")).hexdigest()[:2];
}

impl _file_tag(raw: str) -> str {
    return hashlib.sha1(raw.encode("utf-8", "surrogatepass")).hexdigest()[:4].upper();
}

impl _read_raw(full: str) -> str | None {
    if not os.path.isfile(full) {
        return None;
    }
    with open(full, "r", encoding="utf-8", newline="") as f {
        return f.read();
    }
}

impl _split_lines(raw: str) -> tuple[list[str], str, bool] {
    if raw == "" {
        return ([], "\n", True);
    }
    nl = "\r\n" if "\r\n" in raw else "\n";
    trailing = raw.endswith("\n");
    body = raw[:-1] if trailing else raw;
    return (body.split("\n"), nl, trailing);
}

impl _join_lines(lines: list[str], nl: str, trailing: bool) -> str {
    if not lines {
        return "";
    }
    text = "\n".join(lines);
    if trailing {
        return text + "\n";
    }
    if nl == "\r\n" and text.endswith("\r") {
        return text[:-1];
    }
    return text;
}

impl _text_lines(text: str) -> list[str] {
    if text == "" {
        return [];
    }
    if text.endswith("\n") {
        text = text[:-1];
    }
    return [line.rstrip("\r") for line in text.split("\n")];
}

impl _anchor_line(anchor: any, lines: list[str], allow_zero: bool) -> int {
    s = str(anchor).strip();
    if allow_zero and s in ("0", "0:") {
        return 0;
    }
    m = re.fullmatch(r"(\d+):([0-9a-fA-F]{2})(\|.*)?", s, re.S);
    if m is None {
        raise ValueError(f"bad anchor {s!r}; expected N:HH from read_file hashline output");
    }
    n = int(m.group(1));
    if n < 1 or n > len(lines) {
        raise ValueError(f"anchor {m.group(1)}:{m.group(2)} out of range (file has {len(lines)} lines)");
    }
    current = lines[n - 1].rstrip("\r");
    actual = _line_hash(current);
    if actual != m.group(2).lower() {
        raise ValueError(f"stale anchor {m.group(1)}:{m.group(2)}; line is now {n}:{actual}|{current}");
    }
    return n;
}

impl _plan_line_edits(path: str, spec: dict[str, any]) -> dict[str, any] {
    full = _resolve_write_path(path);
    raw = _read_raw(full);
    if raw is None {
        raise ValueError("file not found");
    }
    tag = str(spec.get("tag") or "").strip().lstrip("#").upper();
    if tag and tag != _file_tag(raw) {
        raise ValueError(f"stale tag #{tag}, file is now #{_file_tag(raw)}; re-read it");
    }
    edits = spec.get("edits");
    if not isinstance(edits, list) or not edits {
        raise ValueError("edits must be a non-empty list");
    }
    (lines, nl, trailing) = _split_lines(raw);
    cr = "\r" if nl == "\r\n" else "";
    spans: list[tuple[int, int, int, list[str]]] = [];
    for idx in range(len(edits)) {
        e = edits[idx];
        if not isinstance(e, dict) {
            raise ValueError("each edit must be an object");
        }
        if not isinstance(e.get("text"), str) {
            raise ValueError("each edit requires text; use an empty string to delete");
        }
        if e.get("after") is not None and ("start" in e or "end" in e) {
            raise ValueError("use after or start/end, not both");
        }
        new = [line + cr for line in _text_lines(e["text"])];
        if e.get("after") is not None {
            lo = _anchor_line(e["after"], lines, True);
            hi = lo;
        } elif e.get("start") is not None {
            lo = _anchor_line(e["start"], lines, False) - 1;
            hi = _anchor_line(e.get("end") or e["start"], lines, False);
            if hi <= lo {
                raise ValueError(f"edit {idx + 1}: end is before start");
            }
        } else {
            raise ValueError(f"edit {idx + 1}: needs start or after");
        }
        spans.append((lo, hi, idx, new));
    }
    spans.sort();
    for j in range(1, len(spans)) {
        (a, b) = (spans[j - 1], spans[j]);
        if b[0] < a[1] or (b[0] == a[0] and a[0] == a[1]) {
            raise ValueError(f"edits {a[2] + 1} and {b[2] + 1} overlap");
        }
    }
    out = list(lines);
    added = 0;
    removed = 0;
    for s in reversed(spans) {
        out[s[0]:s[1]] = s[3];
        added += len(s[3]);
        removed += s[1] - s[0];
    }
    new_raw = _join_lines(out, nl, trailing);
    return {
        "path": path,
        "full": full,
        "old": raw,
        "new": new_raw,
        "mode": os.stat(full).st_mode & 0o7777,
        "summary": f"Edited {path}: -{removed} +{added} lines [{path}#{_file_tag(new_raw)}]",
    };
}

impl _write_staged(full: str, raw: str, mode: int) -> str {
    (fd, tmp) = tempfile.mkstemp(dir=os.path.dirname(full), prefix=".jackal-", suffix=".tmp");
    try {
        with os.fdopen(fd, "w", encoding="utf-8", newline="") as f {
            f.write(raw);
        }
        os.chmod(tmp, mode);
    } except BaseException {
        os.remove(tmp);
        raise;
    }
    return tmp;
}

impl _commit_plans(plans: list[dict[str, any]]) -> str {
    with _EDIT_LOCK {
        return _commit_locked(plans);
    }
}

impl _commit_locked(plans: list[dict[str, any]]) -> str {
    staged: list[str] = [];
    done: list[dict[str, any]] = [];
    try {
        for p in plans {
            os.makedirs(os.path.dirname(p["full"]), exist_ok=True);
            staged.append(_write_staged(p["full"], p["new"], p["mode"]));
        }
        for i in range(len(plans)) {
            p = plans[i];
            if _read_raw(p["full"]) != p["old"] {
                raise ValueError(f"{p['path']} changed on disk during edit");
            }
            os.replace(staged[i], p["full"]);
            staged[i] = "";
            done.append(p);
        }
    } except Exception as exc {
        failed: list[str] = [];
        for p in reversed(done) {
            try {
                if _read_raw(p["full"]) != p["new"] {
                    raise ValueError("file changed during rollback");
                }
                if p["old"] is None {
                    os.remove(p["full"]);
                } else {
                    os.replace(_write_staged(p["full"], p["old"], p["mode"]), p["full"]);
                }
            } except Exception as rb {
                failed.append(f"{p['path']} ({rb})");
            }
        }
        for t in staged {
            if t and os.path.exists(t) {
                os.remove(t);
            }
        }
        if failed {
            return f"ERROR: {exc}; rollback failed for " + ", ".join(failed);
        }
        return f"ERROR: {exc}; no files were changed";
    }
    return "";
}

impl edit_lines(files: list[dict[str, any]]) -> str {
    if not isinstance(files, list) or not files {
        return "ERROR: files must be a non-empty list";
    }
    plans: list[dict[str, any]] = [];
    seen: set[str] = set();
    for spec in files {
        if not isinstance(spec, dict) {
            return "ERROR: each files entry must be an object";
        }
        path = str(spec.get("path", ""));
        try {
            plan = _plan_line_edits(path, spec);
        } except (ValueError, OSError, UnicodeDecodeError) as exc {
            return f"ERROR: {path}: {exc}; no files were changed";
        }
        if plan["full"] in seen {
            return f"ERROR: {path} listed twice; merge its edits into one entry";
        }
        seen.add(plan["full"]);
        plans.append(plan);
    }
    err = _commit_plans(plans);
    if err {
        return err;
    }
    return "\n".join([p["summary"] for p in plans]);
}

impl atomic_replace_files(changes: list[dict[str, any]]) -> str {
    if not isinstance(changes, list) or not changes {
        return "ERROR: changes must be a non-empty list";
    }
    plans: list[dict[str, any]] = [];
    seen: set[str] = set();
    for c in changes {
        if not isinstance(c, dict) {
            return "ERROR: each change must be an object";
        }
        path = str(c.get("path", ""));
        (old, new) = (c.get("old_text"), c.get("new_text"));
        if not isinstance(old, str) or not isinstance(new, str) {
            return f"ERROR: {path}: old_text and new_text must be strings";
        }
        try {
            full = _resolve_write_path(path);
            current = _read_raw(full);
            mode = 0o600 if current is None else os.stat(full).st_mode & 0o7777;
        } except (ValueError, OSError, UnicodeDecodeError) as exc {
            return f"ERROR: {path}: {exc}; no files were changed";
        }
        if full in seen {
            return f"ERROR: {path} listed twice";
        }
        seen.add(full);
        if current is None and old != "" {
            return f"ERROR: {path}: file not found; no files were changed";
        }
        if current is not None and current != old {
            return f"ERROR: {path}: file changed since it was read; no files were changed";
        }
        if current != new {
            plans.append({"path": path, "full": full, "old": current, "new": new, "mode": mode});
        }
    }
    if not plans {
        return "No changes";
    }
    err = _commit_plans(plans);
    if err {
        return err;
    }
    return f"Replaced {len(plans)} file(s): " + ", ".join([p["path"] for p in plans]);
}

impl write_file(path: str, content: str) -> str {
    full: str = _resolve_write_path(path);
    d: str = os.path.dirname(full);
    if d {
        os.makedirs(d, exist_ok=True);
    }
    with _EDIT_LOCK {
        with open(full, "w") as f {
            f.write(content);
        }
    }
    return f"Wrote {len(content)} bytes to {path}";
}

impl edit_file(path: str, old_text: str, new_text: str) -> str {
    full = _resolve_write_path(path);
    with _EDIT_LOCK {
        with open(full, "r", errors="replace") as f {
            text = f.read();
        }
        result = apply_edit(text, old_text, new_text);
        if result.startswith("ERROR:") {
            return result;
        }
        with open(full, "w") as f {
            f.write(result);
        }
    }
    return f"Edited {path} ({len(old_text)} -> {len(new_text)} chars)";
}

impl list_dir(path: str) -> str {
    full = resolve_path(path);
    names = sorted(os.listdir(full));
    out: list[str] = [];
    for n in names {
        if n.startswith(".") {
            continue;
        }
        label = n + "/" if os.path.isdir(os.path.join(full, n)) else n;
        out.append(label);
    }
    return "\n".join(out[:500]);
}

impl _kill_group(proc: any) {
    try {
        os.killpg(proc.pid, signal.SIGTERM);
    } except OSError {}
    try {
        with released() {
            proc.wait(timeout=2);
        }
        return;
    } except subprocess.TimeoutExpired {}
    try {
        os.killpg(proc.pid, signal.SIGKILL);
    } except OSError {}
    try {
        with released() {
            proc.wait(timeout=2);
        }
    } except subprocess.TimeoutExpired {}
}

impl _capture_command(cmd: str, timeout_secs: int, cancel: any, cwd: str | None, limit: int) -> tuple[str, int, str] {
    proc = subprocess.Popen(
        cmd,
        shell=True,
        cwd=cwd,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        start_new_session=True,
        env=_jac_child_env()
    );
    owner = get_tool_workspace() or (os.path.realpath(cwd) if cwd else "");
    tail_cap = max(0, limit // 4);
    state: dict[str, any] = {
        "limit": limit,
        "tail_cap": tail_cap,
        "buf": bytearray(),
        "head": b"",
        "tail": bytearray(),
        "total": 0,
        "lines": 0,
        "ends_nl": False,
        "written": 0,
        "file": None,
        "path": "",
        "owner": owner,
        "spilled": False
    };
    reader = start_session_thread(_drain_output, (proc.stdout, state), "jackal-output");
    deadline = time.monotonic() + timeout_secs if timeout_secs > 0 else None;
    outcome = "";
    while proc.poll() is None {
        if cancel is not None and cancel.cancelled {
            outcome = "cancelled";
            _kill_group(proc);
            break;
        }
        if deadline is not None and time.monotonic() >= deadline {
            outcome = "timeout";
            _kill_group(proc);
            break;
        }
        pause(0.05);
    }
    try {
        os.killpg(proc.pid, signal.SIGKILL);
    } except OSError {}
    join_thread(reader, 2.0);
    proc.stdout.close();
    text = _command_preview(state);
    if not outcome {
        observe_command(cwd or os.getcwd(), cmd, proc.returncode, text);
    }
    return (outcome, proc.returncode, text);
}

impl _drain_output(stream: any, state: dict[str, any]) {
    try {
        while True {
            with released() {
                data = stream.read1(65536);
            }
            if not data {
                return;
            }
            state["total"] += len(data);
            state["lines"] += data.count(b"\n");
            state["ends_nl"] = data.endswith(b"\n");
            if not state["spilled"] {
                state["buf"] += data;
                if len(state["buf"]) <= state["limit"] {
                    continue;
                }
                buf = state["buf"];
                state["spilled"] = True;
                state["head"] = bytes(buf[:state["limit"] - state["tail_cap"]]);
                state["tail"] = bytearray(buf[len(buf) - state["tail_cap"]:]) if state["tail_cap"] else bytearray();
                state["buf"] = bytearray();
                try {
                    opened: tuple[any, str] = _spill_open(state["owner"]);
                    state["file"] = opened[0];
                    state["path"] = opened[1];
                } except OSError {
                    state["path"] = "";
                }
                data = bytes(buf);
            } elif state["tail_cap"] {
                cap = state["tail_cap"];
                if len(data) >= cap {
                    state["tail"] = data[len(data) - cap:];
                } else {
                    tail = bytes(state["tail"]);
                    state["tail"] = tail[len(data):] + data;
                }
            }
            handle = state["file"];
            if handle is not None and state["written"] < SPILL_FILE_CAP {
                piece = data[:SPILL_FILE_CAP - state["written"]];
                try {
                    handle.write(piece);
                    state["written"] += len(piece);
                } except OSError {
                    state["file"] = None;
                    try {
                        handle.close();
                    } except OSError {}
                }
            }
        }
    } finally {
        if state["file"] is not None {
            state["file"].close();
        }
    }
}

impl _command_preview(state: dict[str, any]) -> str {
    if not state["spilled"] {
        return bytes(state["buf"]).decode("utf-8", "replace");
    }
    head = state["head"];
    tail = bytes(state["tail"]);
    total = state["total"];
    omitted = total - len(head) - len(tail);
    lines = state["lines"] + (0 if state["ends_nl"] else 1);
    if state["path"] {
        where = f"full output ({total} bytes, {lines} lines) saved to {state['path']}; read_file it with offset/limit";
        if state["written"] < total {
            where += f" (file capped at {state['written']} bytes)";
        }
    } else {
        where = "full output could not be saved";
    }
    return (
        head.decode("utf-8", "replace")
        + f"\n...[output truncated: {omitted} bytes omitted; {where}]...\n"
        + tail.decode("utf-8", "replace")
    );
}

impl run_command(cmd: str, timeout_secs: int = 120) -> str {
    seconds = timeout_secs if timeout_secs > 0 else 120;
    (outcome, code, text) = _capture_command(
        cmd, seconds, getattr(_TOOL_SCOPE, "cancel", None), get_tool_workspace() or None, MAX_TOOL_OUTPUT - 512
    );
    if outcome == "timeout" {
        return f"ERROR: command timed out after {seconds}s";
    }
    if outcome == "cancelled" {
        return "ERROR: cancelled by user";
    }
    return f"exit={code}\n{text.strip()}";
}

impl _jac_child_env -> dict[str, str] {
    return _child_env(False, False);
}

impl _git_child_env(strict: bool = False) -> dict[str, str] {
    return _child_env(True, strict);
}

impl _child_env(strip_git: bool, strict: bool) -> dict[str, str] {
    env: dict[str, str] = dict(os.environ);
    for key in JAC_CHILD_ENV_DROP {
        env.pop(key, None);
    }
    scope = get_tool_workspace();
    if scope {
        env["PWD"] = scope;
    }
    if strict {
        for key in [k for k in env] {
            if key.startswith("GIT_") {
                env.pop(key);
            }
        }
    } elif scope or strip_git {
        for key in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR", "GIT_PREFIX"] {
            env.pop(key, None);
        }
    }
    return env;
}

impl _run_jac_cli(args: list[str], timeout_secs: int = 120) -> str {
    effective = timeout_secs if timeout_secs > 0 else 120;
    argv: list[str] = ["jac"] + args;
    if shutil.which("jac") is None and shutil.which("neojac") is not None {
        argv = ["neojac"] + [("fmt" if a == "format" else a) for a in args];
    }
    try {
        workdir = get_tool_workspace() or None;
        child_env = _jac_child_env();
        with released() {
            r = subprocess.run(
                argv,
                cwd=workdir,
                capture_output=True,
                text=True,
                timeout=effective,
                env=child_env,
                stdin=subprocess.DEVNULL,
            );
        }
    } except FileNotFoundError {
        return "ERROR: jac CLI not found on PATH";
    } except subprocess.TimeoutExpired {
        return f"ERROR: jac {' '.join(args)} timed out after {effective}s";
    }
    out = (r.stdout or "") + (r.stderr or "");
    if len(out) > MAX_TOOL_OUTPUT {
        out = out[:MAX_TOOL_OUTPUT] + "\n... [truncated]";
    }
    status = "ok" if r.returncode == 0 else f"failed (exit {r.returncode})";
    body = out.strip() if out.strip() else "(no output)";
    return f"jac {' '.join(args)} -> {status}\n{body}";
}

impl jac_check(path: str = ".") -> str {
    full = resolve_path(path);
    if not os.path.exists(full) {
        return f"ERROR: no such file or directory: {path}";
    }
    return _run_jac_cli(["check", full]);
}

impl jac_format(path: str = ".") -> str {
    full = resolve_path(path);
    if not os.path.exists(full) {
        return f"ERROR: no such file or directory: {path}";
    }
    return _run_jac_cli(["format", full]);
}

impl _skip_walk_dir(name: str) -> bool {
    return name.startswith(".") or name in ["node_modules", ".jac", "__pycache__"];
}

impl _search_limit(limit: int) -> int {
    if limit <= 0 {
        return MAX_SEARCH_RESULTS;
    }
    return min(limit, MAX_SEARCH_RESULTS);
}

impl file_glob(pattern: str, base_dir: str = ".", max_results: int = MAX_SEARCH_RESULTS) -> str {
    if not pattern {
        return "ERROR: pattern must not be empty";
    }
    base_path = resolve_path(base_dir);
    if not os.path.isdir(base_path) {
        return f"ERROR: directory not found: {base_dir}";
    }
    cap = _search_limit(max_results);
    matches: list[str] = [];
    for walk_item in os.walk(base_path) {
        current = walk_item[0];
        dirs = walk_item[1];
        files = walk_item[2];
        dirs[:] = [d for d in dirs if not _skip_walk_dir(d)];
        for name in files {
            if name.startswith(".") {
                continue;
            }
            full = os.path.join(current, name);
            rel: str = str(os.path.relpath(str(full), str(base_path))).replace(os.sep, "/");
            if fnmatch.fnmatch(rel, pattern) or fnmatch.fnmatch(name, pattern) {
                matches.append(rel);
            }
        }
        let_others_run();
    }
    matches.sort();
    truncated = len(matches) > cap;
    visible = matches[:cap];
    out: str = "\n".join(visible);
    if truncated {
        out += ("\n" if out else "") + f"... [truncated at {cap} results]";
    }
    return out;
}

impl content_grep(
    pattern: str, base_dir: str = ".", regex: bool = False, max_results: int = MAX_SEARCH_RESULTS
) -> str {
    if not pattern {
        return "ERROR: pattern must not be empty";
    }
    base_path = resolve_path(base_dir);
    if not os.path.isdir(base_path) {
        return f"ERROR: directory not found: {base_dir}";
    }
    cap = _search_limit(max_results);
    matcher: any = None;
    if regex {
        try {
            matcher = re.compile(pattern);
        } except re.error as e {
            return f"ERROR: invalid regex: {e}";
        }
    }
    matches: list[str] = [];
    scoped = bool(get_tool_workspace() or _sandbox_root());
    for walk_item in os.walk(base_path) {
        current = walk_item[0];
        dirs = walk_item[1];
        files = walk_item[2];
        dirs[:] = [d for d in dirs if not _skip_walk_dir(d)];
        for name in files {
            if name.startswith(".") {
                continue;
            }
            full = os.path.join(current, name);
            if scoped and os.path.islink(full) {
                continue;
            }
            rel: str = str(os.path.relpath(str(full), str(base_path))).replace(os.sep, "/");
            try {
                with released() {
                    with open(full, "r", errors="replace") as f {
                        lines = f.readlines();
                    }
                }
            } except (OSError, UnicodeError) {
                continue;
            }
            for line_item in enumerate(lines, 1) {
                line_no = line_item[0];
                line = line_item[1];
                text = line.rstrip("\n");
                found = matcher.search(text) if regex else pattern in text;
                if found {
                    matches.append(f"{rel}:{line_no}:{text[:500]}");
                }
            }
        }
    }
    matches.sort();
    truncated = len(matches) > cap;
    visible = matches[:cap];
    out: str = "\n".join(visible);
    if truncated {
        out += ("\n" if out else "") + f"... [truncated at {cap} matches]";
    }
    return out;
}

impl _read_file_tool(args: dict[str, any]) -> str {
    return read_file(
        str(args.get("path", "")),
        int(args.get("offset") or 0),
        int(args.get("limit") or 0),
        bool(args.get("hashline", False)),
    );
}

impl _edit_lines_tool(args: dict[str, any]) -> str {
    files = args.get("files");
    return edit_lines(files if isinstance(files, list) else []);
}

impl _write_file_tool(args: dict[str, any]) -> str {
    return write_file(str(args.get("path", "")), str(args.get("content", "")));
}

impl _edit_file_tool(args: dict[str, any]) -> str {
    return edit_file(
        str(args.get("path", "")), str(args.get("old_text", "")), str(args.get("new_text", ""))
    );
}

impl _list_dir_tool(args: dict[str, any]) -> str {
    return list_dir(str(args.get("path", "")));
}

impl _run_command_tool(args: dict[str, any]) -> str {
    timeout_raw: any = args.get("timeout_secs", 120);
    timeout_secs = int(timeout_raw) if timeout_raw is not None else 120;
    return run_command(str(args.get("cmd", "")), timeout_secs);
}

impl _jac_check_tool(args: dict[str, any]) -> str {
    return jac_check(str(args.get("path", ".")));
}

impl _jac_format_tool(args: dict[str, any]) -> str {
    return jac_format(str(args.get("path", ".")));
}

impl _glob_tool(args: dict[str, any]) -> str {
    max_raw: any = args.get("max_results", MAX_SEARCH_RESULTS);
    max_results = int(max_raw) if max_raw is not None else MAX_SEARCH_RESULTS;
    return file_glob(str(args.get("pattern", "")), str(args.get("base_dir", ".")), max_results);
}

impl _grep_tool(args: dict[str, any]) -> str {
    max_raw: any = args.get("max_results", MAX_SEARCH_RESULTS);
    max_results = int(max_raw) if max_raw is not None else MAX_SEARCH_RESULTS;
    return content_grep(
        str(args.get("pattern", "")),
        str(args.get("base_dir", ".")),
        bool(args.get("regex", False)),
        max_results,
    );
}

impl tool_specs -> list[ToolSpec] {
    return [
        make_tool_spec(
            name="read_file",
            description="Read a text file and return its contents. Use this before editing a file you have not seen this session. Set hashline=true to get a [path#TAG] header and N:HH|text lines for edit_lines; offset/limit select a 1-based line range.",
            parameters={
                "type": "object",
                "properties": {
                    "path": {
                        "type": "string",
                        "description": "Filesystem path to read, relative to the project root.",
                    },
                    "offset": {
                        "type": "integer",
                        "description": "1-based first line to return (default: start of file).",
                    },
                    "limit": {
                        "type": "integer",
                        "description": "Maximum number of lines to return (default: all).",
                    },
                    "hashline": {
                        "type": "boolean",
                        "description": "Prefix lines with N:HH anchors for edit_lines.",
                    },
                },
                "required": ["path"],
            },
            handler=_read_file_tool,
        ),
        make_tool_spec(
            name="write_file",
            description="Create or completely overwrite a file with the given content. Prefer edit_file for small changes to existing files.",
            parameters={
                "type": "object",
                "properties": {
                    "path": {"type": "string", "description": "Filesystem path to write."},
                    "content": {"type": "string", "description": "Full file content to write."},
                },
                "required": ["path", "content"],
            },
            handler=_write_file_tool,
        ),
        make_tool_spec(
            name="edit_file",
            description="Replace an exact, unique snippet in a file. old_text must match the file byte-for-byte and appear exactly once.",
            parameters={
                "type": "object",
                "properties": {
                    "path": {
                        "type": "string",
                        "description": "Filesystem path of the file to edit.",
                    },
                    "old_text": {
                        "type": "string",
                        "description": "Exact existing text to replace, including indentation.",
                    },
                    "new_text": {"type": "string", "description": "Replacement text."},
                },
                "required": ["path", "old_text", "new_text"],
            },
            handler=_edit_file_tool,
        ),
        make_tool_spec(
            name="edit_lines",
            description="Atomically edit one or more files by hashline anchors from read_file(hashline=true). Replace lines start..end (inclusive) with text, or insert text after a line ('0' = top). Empty text deletes. Anchor numbers refer to the file as read; if any anchor or tag is stale nothing is written, so re-read and retry.",
            parameters={
                "type": "object",
                "properties": {
                    "files": {
                        "type": "array",
                        "items": {
                            "type": "object",
                            "properties": {
                                "path": {"type": "string", "description": "File to edit."},
                                "tag": {
                                    "type": "string",
                                    "description": "Optional TAG from the [path#TAG] header; rejects the edit if the file changed.",
                                },
                                "edits": {
                                    "type": "array",
                                    "items": {
                                        "type": "object",
                                        "properties": {
                                            "start": {
                                                "type": "string",
                                                "description": "First line to replace, as N:HH.",
                                            },
                                            "end": {
                                                "type": "string",
                                                "description": "Last line to replace, as N:HH (default: start).",
                                            },
                                            "after": {
                                                "type": "string",
                                                "description": "Insert after this N:HH line, or '0' for the top; use instead of start/end.",
                                            },
                                            "text": {
                                                "type": "string",
                                                "description": "New lines, newline-separated, without anchor prefixes.",
                                            },
                                        },
                                        "required": ["text"],
                                    },
                                },
                            },
                            "required": ["path", "edits"],
                        },
                    },
                },
                "required": ["files"],
            },
            handler=_edit_lines_tool,
        ),
        make_tool_spec(
            name="list_dir",
            description="List immediate entries of a directory (dotfiles hidden, directories suffixed with /).",
            parameters={
                "type": "object",
                "properties": {
                    "path": {"type": "string", "description": "Directory path to list."},
                },
                "required": ["path"],
            },
            handler=_list_dir_tool,
        ),
        make_tool_spec(
            name="run_command",
            description="Run a shell command in the project root and return exit code plus combined stdout/stderr.",
            parameters={
                "type": "object",
                "properties": {
                    "cmd": {"type": "string", "description": "The shell command line to execute."},
                    "timeout_secs": {
                        "type": "integer",
                        "description": "Seconds before the command is killed (default 120).",
                    },
                },
                "required": ["cmd"],
            },
            handler=_run_command_tool,
        ),
        make_tool_spec(
            name="jac_check",
            description="Check Jac files for syntax and type errors using the Jac toolchain (jac check). Prefer this over run_command for validating .jac edits.",
            parameters={
                "type": "object",
                "properties": {
                    "path": {
                        "type": "string",
                        "description": "File or directory to check (default: project root).",
                    },
                },
                "required": [],
            },
            handler=_jac_check_tool,
        ),
        make_tool_spec(
            name="jac_format",
            description="Format Jac files in place with the Jac formatter (jac format).",
            parameters={
                "type": "object",
                "properties": {
                    "path": {
                        "type": "string",
                        "description": "File or directory to format (default: project root).",
                    },
                },
                "required": [],
            },
            handler=_jac_format_tool,
        ),
        make_tool_spec(
            name="glob",
            description="Find files matching a pattern under the project root, skipping hidden and generated directories.",
            parameters={
                "type": "object",
                "properties": {
                    "pattern": {
                        "type": "string",
                        "description": "Shell-style file pattern such as **/*.jac.",
                    },
                    "base_dir": {
                        "type": "string",
                        "description": "Directory to search (default .).",
                    },
                    "max_results": {
                        "type": "integer",
                        "description": "Maximum results, capped at 100.",
                    },
                },
                "required": ["pattern"],
            },
            handler=_glob_tool,
        ),
        make_tool_spec(
            name="grep",
            description="Search file contents for a literal or regular-expression pattern under the project root.",
            parameters={
                "type": "object",
                "properties": {
                    "pattern": {
                        "type": "string",
                        "description": "Text or regular expression to search for.",
                    },
                    "base_dir": {
                        "type": "string",
                        "description": "Directory to search (default .).",
                    },
                    "regex": {
                        "type": "boolean",
                        "description": "Use regex matching instead of literal matching.",
                    },
                    "max_results": {
                        "type": "integer",
                        "description": "Maximum matches, capped at 100.",
                    },
                },
                "required": ["pattern"],
            },
            handler=_grep_tool,
        ),
    ] + [
        make_tool_spec(
            name="web_search",
            description="Search the web and return result titles, URLs, and snippets.",
            parameters={
                "type": "object",
                "properties": {
                    "query": {"type": "string", "description": "Search query."},
                    "num_results": {"type": "integer", "description": "Maximum results."},
                },
                "required": ["query"],
            },
            handler=_web_search_tool,
        ),
        make_tool_spec(
            name="web_fetch",
            description="Fetch an http(s) URL and return readable text.",
            parameters={
                "type": "object",
                "properties": {"url": {"type": "string", "description": "http(s) URL to fetch."}},
                "required": ["url"],
            },
            handler=_web_fetch_tool,
        ),
    ];
}

impl default_registry -> ToolRegistry {
    reg = create_registry();
    for spec in tool_specs() {
        register_native_spec(reg, spec);
    }
    return reg;
}
