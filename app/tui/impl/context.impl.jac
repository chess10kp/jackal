impl _explorer_walk(dir_path: str, base_root: str, depth: int, out: list[str]) {
    if depth > _EXPLORER_MAX_DEPTH or len(out) >= _EXPLORER_MAX_FILES {
        return;
    }
    rules: list[str] = [];
    try {
        rules = _load_ignore_rules(base_root, dir_path);
    } except Exception {
        rules = [];
    }
    try {
        entries = sorted(os.listdir(dir_path));
    } except OSError {
        return;
    }
    subdirs: list[str] = [];
    for name in entries {
        full = os.path.join(dir_path, name);
        is_dir = os.path.isdir(full);
        rel = str(os.path.relpath(full, base_root)).replace(os.sep, "/");
        rel_cmp = rel + "/" if is_dir else rel;
        try {
            if _match_ignore_pattern(rel_cmp, rules) {
                continue;
            }
        } except Exception {}
        if is_dir {
            if name.startswith(".") or name in _EXPLORER_SKIP_DIRS {
                continue;
            }
            subdirs.append(name);
        } elif len(out) < _EXPLORER_MAX_FILES {
            out.append(rel);
        }
    }
    for name in subdirs {
        _explorer_walk(os.path.join(dir_path, name), base_root, depth + 1, out);
        if len(out) >= _EXPLORER_MAX_FILES {
            return;
        }
    }
}

impl _explorer_file_entries(cwd: str) -> dict[str, list[str]] {
    out: list[str] = [];
    try {
        for p in file_index_paths(cwd) {
            if len(out) >= 1200 {
                break;
            }
            out.append(str(p));
        }
    } except Exception {
        out = [];
    }
    if not out {
        _explorer_walk(cwd, cwd, 1, out);
    }
    return {"rows": list(out), "ids": list(out)};
}

impl _skills_picker_entries(skills: list[dict[str, any]]) -> dict[str, list[str]] {
    if not skills {
        return {"rows": ["no skills found"], "ids": ["__header__"]};
    }
    rows: list[str] = [];
    ids: list[str] = [];
    for s in skills {
        name = str(s.get("name", ""));
        desc = str(s.get("description", ""));
        label = name + (" — " + desc if desc else "");
        if s.get("disableModelInvocation", False) is True {
            label += "  · hidden";
        }
        rows.append(label);
        ids.append(name);
    }
    return {"rows": rows, "ids": ids};
}

impl _format_mentions(paths: list[str]) -> str {
    parts: list[str] = [];
    seen: set[str] = set();
    for p in paths {
        rel = str(p);
        if not rel or rel in seen {
            continue;
        }
        seen.add(rel);
        if re.search(r"\s", rel) is not None {
            parts.append("@\"" + rel + "\"");
        } else {
            parts.append("@" + rel);
        }
    }
    if not parts {
        return "";
    }
    return " ".join(parts) + " ";
}

impl _take_quoted_mentions(text: str) -> tuple[str, list[dict[str, any]]] {
    mentions: list[dict[str, any]] = [];
    spans: list[tuple[int, int]] = [];
    for m in re.finditer(_QUOTED_MENTION_PATTERN, text) {
        inner: str = str(m.group(1));
        path_part: str = inner;
        rng: dict[str, any] | None = None;
        outer_start: any = m.group(2);
        outer_end: any = m.group(3);
        if outer_start {
            outer_range: str = str(outer_start) + ("-" + str(outer_end) if outer_end else "");
            parsed_outer: dict[str, any] | None = parse_line_range(outer_range);
            if parsed_outer is not None {
                rng = parsed_outer;
            }
        } else {
            cm = re.search(r":(\d+)(?:-(\d+))?$", inner);
            if cm is not None {
                inner_range: str = inner[cm.start() + 1:];
                parsed_inner: dict[str, any] | None = parse_line_range(inner_range);
                if parsed_inner is not None {
                    path_part = inner[:cm.start()];
                    rng = parsed_inner;
                }
            }
        }
        if not is_valid_file_path(path_part) {
            continue;
        }
        spans.append((m.start(), m.end()));
        mentions.append({
            "raw": str(m.group(0)),
            "path": path_part,
            "start": m.start(),
            "end": m.end(),
            "line_range": rng,
        });
    }
    if not mentions {
        return (text, []);
    }
    parts: list[str] = [];
    last: int = 0;
    for sp in spans {
        parts.append(text[last:sp[0]]);
        last = sp[1];
    }
    parts.append(text[last:]);
    return ("".join(parts), mentions);
}

impl _expand_quoted_context(cwd: str, text: str) -> str {
    lifted: tuple[str, list[dict[str, any]]] = _take_quoted_mentions(text);
    cleaned: str = lifted[0];
    quotes: list[dict[str, any]] = lifted[1];
    if not quotes {
        return expand_context_input(cwd, text);
    }
    base: str = "";
    body: str = cleaned.strip();
    if body {
        try {
            base = expand_context_input(cwd, body);
        } except Exception {
            base = body;
        }
    }
    blocks: list[str] = [];
    for q in quotes {
        qpath: str = str(q.get("path", ""));
        qrng: any = q.get("line_range");
        try {
            got: tuple[str, int] = _load_file_slice(cwd, qpath, qrng);
            blocks.append(got[0]);
        } except (OSError, ValueError) as exc {
            blocks.append('<file path="' + qpath + '" error="' + str(exc) + '" />');
        }
    }
    if "Attached context:" in base {
        return base + "\n" + "\n".join(blocks);
    }
    head: str = base + "\n\n" if base else "";
    return head + "Attached context:\n" + "\n".join(blocks);
}

impl _insert_into_draft(app: LiveShell, addition: str) {
    if not addition {
        return;
    }
    draft = app.shell.prompt.draft + addition;
    app.shell.prompt.draft = draft;
    app.shell.prompt.caret = len(draft);
    app.shell.prompt.history_index = -1;
    app.dirty = True;
}

impl _open_explorer_picker(app: LiveShell) -> str {
    entries = _explorer_file_entries(os.getcwd());
    if not entries["rows"] {
        return "no readable project files";
    }
    opened = _open_picker(app, "EXPLORER", entries["rows"], entries["ids"], multi=True);
    if not opened {
        return "picker unavailable (overlay busy)";
    }
    return "";
}

impl _git_file_list(cwd: str) -> list[str] | None {
    proc: any = None;
    try {
        with released() {
            proc = subprocess.run(
                ["git", "-C", cwd, "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
                capture_output=True,
                text=True,
                timeout=10.0,
            );
        }
    } except Exception {
        return None;
    }
    if int(proc.returncode) != 0 {
        return None;
    }
    out: list[str] = [];
    for part in str(proc.stdout).split("\x00") {
        if len(out) >= _FILE_INDEX_LIMIT {
            break;
        }
        if part {
            out.append(part);
        }
    }
    if not out {
        return None;
    }
    return out;
}

impl _index_walk(dir_path: str, base_root: str, depth: int, out: list[str]) {
    if depth > 16 or len(out) >= _FILE_INDEX_LIMIT {
        return;
    }
    rules: list[str] = [];
    try {
        rules = _load_ignore_rules(base_root, dir_path);
    } except Exception {
        rules = [];
    }
    try {
        entries = sorted(os.listdir(dir_path));
    } except OSError {
        return;
    }
    subdirs: list[str] = [];
    for name in entries {
        full = os.path.join(dir_path, name);
        is_dir = os.path.isdir(full);
        rel = str(os.path.relpath(full, base_root)).replace(os.sep, "/");
        rel_cmp = rel + "/" if is_dir else rel;
        try {
            if _match_ignore_pattern(rel_cmp, rules) {
                continue;
            }
        } except Exception {}
        if is_dir {
            if name.startswith(".") or name in _EXPLORER_SKIP_DIRS {
                continue;
            }
            subdirs.append(name);
        } elif len(out) < _FILE_INDEX_LIMIT {
            out.append(rel);
        }
    }
    for name in subdirs {
        _index_walk(os.path.join(dir_path, name), base_root, depth + 1, out);
        if len(out) >= _FILE_INDEX_LIMIT {
            return;
        }
    }
}

impl _walk_file_list(cwd: str) -> list[str] {
    out: list[str] = [];
    _index_walk(cwd, cwd, 1, out);
    return out;
}

impl file_index_paths(cwd: str) -> list[str] {
    now = time.time();
    bucket: any = _FILE_INDEX_CACHE.get(cwd);
    if isinstance(bucket, dict) {
        age = now - float(bucket.get("stamp", 0.0));
        if age >= 0.0 and age < _FILE_INDEX_TTL_S {
            paths: list[str] = list(bucket.get("paths", []));
            return paths;
        }
    }
    listed = _git_file_list(cwd);
    paths = listed if listed is not None else _walk_file_list(cwd);
    _FILE_INDEX_CACHE[cwd] = {"paths": list(paths), "stamp": now};
    return paths;
}

impl _frecency_path -> str {
    base = os.environ.get("JACKAL_AGENT_DIR");
    if not base {
        base = os.path.join(os.path.expanduser("~"), ".jackal");
    }
    return os.path.join(base, _FILE_FRECENCY_FILE);
}

impl _load_frecency -> dict[str, any] {
    if _FILE_FRECENCY_LOADED {
        return _FILE_FRECENCY_CACHE;
    }
    _FILE_FRECENCY_LOADED = True;
    try {
        fh = open(_frecency_path());
        raw = fh.read();
        fh.close();
        data: any = json.loads(raw);
        if isinstance(data, dict) {
            for key in data.keys() {
                _FILE_FRECENCY_CACHE[str(key)] = data[key];
            }
        }
    } except Exception {}
    return _FILE_FRECENCY_CACHE;
}

impl _frecency_bonus(cwd: str, rel: str) -> int {
    store = _load_frecency();
    bucket: any = store.get(cwd);
    if not isinstance(bucket, dict) {
        return 0;
    }
    score: any = bucket.get(rel);
    if not isinstance(score, dict) {
        return 0;
    }
    uses = int(score.get("uses", 0));
    return min(30, uses * 6);
}

impl record_file_use(cwd: str, rel: str) {
    if not rel {
        return;
    }
    store = _load_frecency();
    bucket: any = store.get(cwd);
    if not isinstance(bucket, dict) {
        bucket = {};
        store[cwd] = bucket;
    }
    cur: any = bucket.get(rel);
    uses = 1;
    if isinstance(cur, dict) {
        uses = int(cur.get("uses", 0)) + 1;
    }
    bucket[rel] = {"uses": uses, "stamp": float(time.time())};
    if len(bucket) > 400 {
        keep: dict[str, any] = {};
        names: list[str] = [k for k in bucket];
        start = len(names) - 400;
        for i in range(start, len(names)) {
            keep[str(names[i])] = bucket[names[i]];
        }
        store[cwd] = keep;
    }
    try {
        os.makedirs(os.path.dirname(_frecency_path()), exist_ok=True);
        fh = open(_frecency_path(), "w");
        fh.write(json.dumps(store));
        fh.close();
    } except Exception {}
}

impl file_search(cwd: str, query: str, limit: int = 8) -> list[list[str]] {
    if limit <= 0 {
        return [];
    }
    paths = file_index_paths(cwd);
    if not paths {
        return [];
    }
    needle = query.strip().lower();
    strong: list[str] = [];
    if needle {
        for p in paths {
            if needle in p.lower() {
                strong.append(p);
                if len(strong) >= _FILE_SEARCH_SCAN {
                    break;
                }
            }
        }
    }
    pool: list[str] = paths;
    if strong {
        pool = strong;
    } elif needle {
        pool = paths[:_FILE_SEARCH_SCAN];
    }
    scored: list[list[any]] = [];
    for p in pool {
        path = str(p);
        if not needle {
            scored.append([0, path]);
            if len(scored) == limit {
                break;
            }
            continue;
        }
        fm = fuzzy_match(needle, path);
        if fm is None {
            continue;
        }
        score = int(fm.score) + _frecency_bonus(cwd, path);
        j = len(scored);
        if j == limit and score <= int(scored[j - 1][0]) {
            continue;
        }
        while j > 0 and score > int(scored[j - 1][0]) {
            j -= 1;
        }
        scored.insert(j, [score, path]);
        if len(scored) > limit {
            scored.pop();
        }
    }
    out: list[list[str]] = [];
    for pair in scored {
        path = str(pair[1]);
        parent = os.path.dirname(path);
        if not parent {
            parent = "./";
        }
        out.append([path, parent]);
    }
    return out;
}

impl _mention_token(app: LiveShell) -> dict[str, any] | None {
    draft = str(app.shell.prompt.draft);
    if not draft {
        return None;
    }
    if draft.lstrip().startswith("/") {
        return None;
    }
    if draft == app.mention_dismissed {
        return None;
    }
    mention = get_current_file_mention(draft, int(app.shell.prompt.caret));
    if mention is None {
        return None;
    }
    if str(mention.get("rangeSuffix", "")) {
        return None;
    }
    start = int(mention.get("start", 0));
    if start > 0 {
        prev = draft[start - 1];
        if prev != " " and prev != "\t" and prev != "\n" and prev != "(" and prev != '"' {
            return None;
        }
    }
    return mention;
}

impl _mention_popup_state(app: LiveShell) -> dict[str, any] | None {
    if _picker_state(app) is not None
        or _ui_modal_state(app) is not None
        or app.shell.approval is not None
        or app.windows
    {
        return None;
    }
    mention = _mention_token(app);
    if mention is None {
        return None;
    }
    matches = file_search(os.getcwd(), str(mention.get("mention", "")), 8);
    if not matches {
        return None;
    }
    return {
        "matches": matches,
        "start": int(mention.get("start", 0)),
        "end": int(mention.get("end", 0)),
        "cwd": os.getcwd(),
    };
}

impl _mention_popup_rows(app: LiveShell, state: dict[str, any]) -> list[str] {
    max_w = max(10, app.columns - 2);
    matches: list[list[str]] = list(state.get("matches", []));
    sel = int(app.slash_sel);
    if sel >= len(matches) {
        sel = len(matches) - 1;
    }
    if sel < 0 {
        sel = 0;
    }
    rows: list[str] = [];
    for i in range(len(matches)) {
        mark = "→" if i == sel else " ";
        path = str(matches[i][0]);
        parent = str(matches[i][1]) if len(matches[i]) > 1 else "";
        label = "@" + path;
        if parent {
            label += "  • " + parent;
        }
        rows.append(truncate_text(mark + " " + label, max_w, ellipsis="…"));
    }
    return rows;
}

impl _accept_mention(app: LiveShell) -> bool {
    state = _mention_popup_state(app);
    if state is None {
        return False;
    }
    matches: list[list[str]] = list(state.get("matches", []));
    if not matches {
        return False;
    }
    sel = int(app.slash_sel);
    if sel >= len(matches) {
        sel = len(matches) - 1;
    }
    if sel < 0 {
        sel = 0;
    }
    rel = str(matches[sel][0]);
    draft = str(app.shell.prompt.draft);
    start = int(state.get("start", 0));
    end = int(state.get("end", 0));
    if start < 0 or start >= len(draft) or end < start {
        return False;
    }
    insert = "@" + rel + " ";
    if re.search(r"\s", rel) is not None {
        insert = '@"' + rel + '" ';
    }
    updated = draft[:start] + insert + draft[end:];
    caret = start + len(insert);
    app.shell.prompt.draft = updated;
    app.shell.prompt.caret = caret;
    app.shell.prompt.history_index = -1;
    app.slash_sel = 0;
    app.mention_dismissed = "";
    record_file_use(str(state.get("cwd", os.getcwd())), rel);
    app.dirty = True;
    return True;
}

impl _dismiss_mention(app: LiveShell) {
    app.mention_dismissed = str(app.shell.prompt.draft);
    app.dirty = True;
}
