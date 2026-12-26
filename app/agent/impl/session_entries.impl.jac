import json;
import os;
import secrets;
import time;
import datetime;

impl now_iso -> str {
    stamp = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="milliseconds");
    return stamp.replace("+00:00", "Z");
}

impl entry_iso(ms: int) -> str {
    secs: int = ms // 1000;
    try {
        stamp = datetime.datetime.fromtimestamp(secs, datetime.timezone.utc);
        return stamp.isoformat(timespec="milliseconds").replace("+00:00", "Z");
    } except Exception {
        return now_iso();
    }
}

impl new_entry_id -> str {
    return secrets.token_hex(4);
}

impl encode_project_path(cwd: str) -> str {
    body: str = str(cwd).replace(os.sep, "-").replace("/", "-").replace(":", "-");
    while body.startswith("-") {
        body = body[1:];
    }
    return "--" + body + "--";
}

impl session_dir_for(agent_dir: str, cwd: str) -> str {
    return os.path.join(str(agent_dir), "sessions", encode_project_path(cwd));
}

impl session_file_name(sid: str, created_ms: int = 0) -> str {
    ms: int = created_ms if created_ms > 0 else int(time.time() * 1000);
    return entry_iso(ms).replace(":", "-").replace(".", "-") + "_" + str(sid) + ".jsonl";
}

impl session_path_for(agent_dir: str, cwd: str, sid: str, created_ms: int = 0) -> str {
    return os.path.join(session_dir_for(agent_dir, cwd), session_file_name(sid, created_ms));
}

def _base(kind: str, parent_id: str) -> dict[str, any];

impl _base(kind: str, parent_id: str) -> dict[str, any] {
    parent_value: any = None;
    if parent_id {
        parent_value = parent_id;
    }
    return {
        "type": kind,
        "id": new_entry_id(),
        "parentId": parent_value,
        "timestamp": now_iso(),
    };
}

impl make_header(sid: str, cwd: str, parent_session: str = "") -> dict[str, any] {
    header: dict[str, any] = {
        "type": SESSION_HEADER_TYPE,
        "version": SESSION_FORMAT_VERSION,
        "id": str(sid),
        "timestamp": now_iso(),
        "cwd": str(cwd),
    };
    if parent_session {
        header["parentSession"] = str(parent_session);
    }
    return header;
}

impl make_message_entry(message: dict[str, any], parent_id: str) -> dict[str, any] {
    row: dict[str, any] = _base("message", parent_id);
    body: dict[str, any] = dict(message);
    if body.get("timestamp") is None {
        body["timestamp"] = int(time.time() * 1000);
    }
    row["message"] = body;
    return row;
}

impl make_custom_entry(custom_type: str, data: any, parent_id: str) -> dict[str, any] {
    row: dict[str, any] = _base("custom", parent_id);
    row["customType"] = str(custom_type);
    row["data"] = data if data is not None else {};
    return row;
}

impl make_custom_message_entry(
    custom_type: str, content: any, display: bool, parent_id: str, details: any = None
) -> dict[str, any] {
    row: dict[str, any] = _base("custom_message", parent_id);
    row["customType"] = str(custom_type);
    row["content"] = content;
    row["display"] = bool(display);
    if details is not None {
        row["details"] = details;
    }
    return row;
}

impl make_label_entry(target_id: str, label: str, parent_id: str) -> dict[str, any] {
    row: dict[str, any] = _base("label", parent_id);
    row["targetId"] = str(target_id);
    row["label"] = str(label);
    return row;
}

impl make_session_info_entry(name: str, parent_id: str) -> dict[str, any] {
    row: dict[str, any] = _base("session_info", parent_id);
    row["name"] = str(name);
    return row;
}

impl make_model_change_entry(provider: str, model_id: str, parent_id: str) -> dict[str, any] {
    row: dict[str, any] = _base("model_change", parent_id);
    row["provider"] = str(provider);
    row["modelId"] = str(model_id);
    return row;
}

impl make_thinking_level_entry(level: str, parent_id: str) -> dict[str, any] {
    row: dict[str, any] = _base("thinking_level_change", parent_id);
    row["thinkingLevel"] = str(level);
    return row;
}

impl make_compaction_entry(
    summary: str,
    first_kept_entry_id: str,
    tokens_before: int,
    parent_id: str,
    from_hook: bool = False,
    details: any = None,
) -> dict[str, any] {
    row: dict[str, any] = _base("compaction", parent_id);
    row["summary"] = str(summary);
    row["firstKeptEntryId"] = str(first_kept_entry_id);
    row["tokensBefore"] = int(tokens_before);
    row["fromHook"] = bool(from_hook);
    if details is not None {
        row["details"] = details;
    }
    return row;
}

impl parse_session_text(text: str) -> dict[str, any] {
    header: any = None;
    rows: list[dict[str, any]] = [];
    errors: int = 0;
    for line in str(text).split("\n") {
        trimmed: str = line.strip();
        if not trimmed {
            continue;
        }
        parsed: any = None;
        try {
            parsed = json.loads(trimmed);
        } except Exception {
            errors += 1;
            continue;
        }
        if not isinstance(parsed, dict) {
            errors += 1;
            continue;
        }
        row: dict[str, any] = parsed;
        if header is None and str(row.get("type", "")) == SESSION_HEADER_TYPE {
            header = row;
            continue;
        }
        if not str(row.get("id", "")) {
            errors += 1;
            continue;
        }
        rows.append(row);
    }
    return {"header": header, "entries": rows, "errors": errors};
}

impl read_session_file(path: str) -> dict[str, any] {
    if not path or not os.path.isfile(path) {
        return {"header": None, "entries": [], "errors": 0};
    }
    text: str = "";
    try {
        with open(path, "r", encoding="utf-8") as fh {
            text = fh.read();
        }
    } except Exception {
        return {"header": None, "entries": [], "errors": 1};
    }
    return parse_session_text(text);
}

def _line_for(row: dict[str, any]) -> str;

impl _line_for(row: dict[str, any]) -> str {
    return json.dumps(row, separators=(",", ":"), default=str);
}

impl encode_session_text(header: dict[str, any], entries: list[dict[str, any]]) -> str {
    lines: list[str] = [_line_for(header)];
    for row in entries {
        lines.append(_line_for(row));
    }
    return "\n".join(lines) + "\n";
}

impl write_session_file(
    path: str, header: dict[str, any], entries: list[dict[str, any]]
) -> bool {
    parent: str = os.path.dirname(str(path));
    try {
        if parent and not os.path.isdir(parent) {
            os.makedirs(parent, exist_ok=True);
        }
        with open(str(path), "w", encoding="utf-8") as fh {
            fh.write(encode_session_text(header, entries));
        }
        return True;
    } except Exception {
        return False;
    }
}

impl append_session_entry(path: str, row: dict[str, any]) -> bool {
    parent: str = os.path.dirname(str(path));
    try {
        if parent and not os.path.isdir(parent) {
            os.makedirs(parent, exist_ok=True);
        }
        with open(str(path), "a", encoding="utf-8") as fh {
            fh.write(_line_for(row) + "\n");
        }
        return True;
    } except Exception {
        return False;
    }
}

impl entry_id_of(row: any) -> str {
    if isinstance(row, dict) {
        return str(row.get("id", ""));
    }
    return "";
}

impl leaf_id_of(entries: list[dict[str, any]]) -> str {
    if not entries {
        return "";
    }
    return entry_id_of(entries[len(entries) - 1]);
}

impl branch_entries(entries: list[dict[str, any]], leaf_id: str = "") -> list[dict[str, any]] {
    by_id: dict[str, dict[str, any]] = {};
    for row in entries {
        ident: str = entry_id_of(row);
        if ident {
            by_id[ident] = row;
        }
    }
    leaf: str = leaf_id or leaf_id_of(entries);
    if not leaf or by_id.get(leaf) is None {
        leaf = leaf_id_of(entries);
    }
    path: list[dict[str, any]] = [];
    guard: int = 0;
    cur: str = leaf;
    while cur and by_id.get(cur) is not None and guard < 100000 {
        row2: dict[str, any] = by_id[cur];
        path.append(row2);
        parent: any = row2.get("parentId");
        cur = str(parent) if isinstance(parent, str) else "";
        guard += 1;
    }
    ordered: list[dict[str, any]] = [];
    idx: int = len(path) - 1;
    while idx >= 0 {
        ordered.append(path[idx]);
        idx -= 1;
    }
    return ordered;
}

def _is_context_entry(row: dict[str, any]) -> bool;
def _row_to_message(row: dict[str, any]) -> dict[str, any] | None;

impl _is_context_entry(row: dict[str, any]) -> bool {
    kind: str = str(row.get("type", ""));
    if kind == "message" or kind == "compaction" or kind == "branch_summary" {
        return True;
    }
    return kind == "custom_message";
}

impl _row_to_message(row: dict[str, any]) -> dict[str, any] | None {
    kind: str = str(row.get("type", ""));
    if kind == "message" {
        body: any = row.get("message");
        if isinstance(body, dict) {
            return dict(body);
        }
        return None;
    }
    if kind == "compaction" {
        return {"role": "user", "content": str(row.get("summary", ""))};
    }
    if kind == "branch_summary" {
        return {"role": "user", "content": str(row.get("summary", ""))};
    }
    if kind == "custom_message" {
        return {"role": "user", "content": row.get("content")};
    }
    return None;
}

impl build_context(entries: list[dict[str, any]], leaf_id: str = "") -> dict[str, any] {
    path: list[dict[str, any]] = branch_entries(entries, leaf_id);
    selected: list[dict[str, any]] = [];
    compaction_at: int = -1;
    idx: int = 0;
    for row in path {
        if str(row.get("type", "")) == "compaction" {
            compaction_at = idx;
        }
        idx += 1;
    }
    if compaction_at < 0 {
        selected = path;
    } else {
        comp: dict[str, any] = path[compaction_at];
        first_kept: str = str(comp.get("firstKeptEntryId", ""));
        keep_at: int = 0;
        if first_kept {
            scan: int = 0;
            for row2 in path {
                if entry_id_of(row2) == first_kept and scan <= compaction_at {
                    keep_at = scan;
                }
                scan += 1;
            }
        }
        selected.append(comp);
        idx = keep_at;
        while idx < compaction_at {
            kept: dict[str, any] = path[idx];
            drop_row: bool = False;
            if str(kept.get("type", "")) == "message" {
                body: any = kept.get("message");
                if isinstance(body, dict) and str(body.get("role", "")) == "system" {
                    drop_row = True;
                }
            }
            if not drop_row {
                selected.append(kept);
            }
            idx += 1;
        }
        idx = compaction_at + 1;
        while idx < len(path) {
            selected.append(path[idx]);
            idx += 1;
        }
    }
    messages: list[dict[str, any]] = [];
    rows: list[dict[str, any]] = [];
    for row3 in selected {
        if not _is_context_entry(row3) {
            continue;
        }
        msg: dict[str, any] | None = _row_to_message(row3);
        if msg is not None {
            messages.append(msg);
            rows.append(row3);
        }
    }
    return {
        "messages": messages,
        "rows": rows,
        "entries": selected,
        "model": model_of(path),
        "thinkingLevel": thinking_level_of(path),
        "leafId": leaf_id_of(entries),
    };
}

impl branch_context(entries: list[dict[str, any]], leaf_id: str) -> dict[str, any] {
    if not leaf_id {
        return {"messages": [], "rows": [], "entries": [], "model": "", "thinkingLevel": "", "leafId": ""};
    }
    ctx: dict[str, any] = build_context(entries, leaf_id);
    ctx["leafId"] = leaf_id;
    return ctx;
}

impl is_context_entry(row: dict[str, any]) -> bool {
    return _is_context_entry(row);
}

impl messages_of(entries: list[dict[str, any]]) -> list[dict[str, any]] {
    return build_context(entries)["messages"];
}

impl model_of(entries: list[dict[str, any]]) -> str {
    model: str = "";
    for row in entries {
        if str(row.get("type", "")) == "model_change" {
            model = str(row.get("modelId", ""));
        }
    }
    return model;
}

impl thinking_level_of(entries: list[dict[str, any]]) -> str {
    level: str = "";
    for row in entries {
        if str(row.get("type", "")) == "thinking_level_change" {
            level = str(row.get("thinkingLevel", ""));
        }
    }
    return level;
}

impl session_name_of(entries: list[dict[str, any]]) -> str {
    name: str = "";
    for row in entries {
        if str(row.get("type", "")) == "session_info" {
            name = str(row.get("name", ""));
        }
    }
    return name;
}

impl labels_map(entries: list[dict[str, any]]) -> dict[str, str] {
    labels: dict[str, str] = {};
    for row in entries {
        if str(row.get("type", "")) != "label" {
            continue;
        }
        target: str = str(row.get("targetId", ""));
        if not target {
            continue;
        }
        label: str = str(row.get("label", ""));
        if label {
            labels[target] = label;
        } else {
            labels.pop(target, None);
        }
    }
    return labels;
}

impl tree_of(entries: list[dict[str, any]]) -> dict[str, any] {
    children: dict[str, list[str]] = {};
    roots: list[str] = [];
    for row in entries {
        ident: str = entry_id_of(row);
        if not ident {
            continue;
        }
        parent: any = row.get("parentId");
        if isinstance(parent, str) and parent {
            if children.get(parent) is None {
                children[parent] = [];
            }
            children[parent].append(ident);
        } else {
            roots.append(ident);
        }
    }
    return {"roots": roots, "children": children, "leafId": leaf_id_of(entries)};
}
