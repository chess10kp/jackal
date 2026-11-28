impl _path_abspath(p: str) -> str {
    return str(os.path.abspath(p));
}

impl _path_dirname(p: str) -> str {
    return str(os.path.dirname(p));
}

impl _sessions_dir(cwd: str) -> str {
    return os.path.join(cwd, ".jackal", "sessions");
}

impl _session_path(cwd: str, session_id: str) -> str {
    return os.path.join(_sessions_dir(cwd), session_id + _TRANSCRIPT_SUFFIX);
}

impl _legacy_session_path(cwd: str, session_id: str) -> str {
    return os.path.join(_sessions_dir(cwd), session_id + _LEGACY_TRANSCRIPT_SUFFIX);
}

impl store_messages(history: list[dict[str, any]]) -> list[dict[str, any]] {
    kept: list[dict[str, any]] = [];
    for msg in history {
        if not isinstance(msg, dict) {
            continue;
        }
        row: dict[str, any] = msg;
        if str(row.get("role", "")) == "system" {
            continue;
        }
        kept.append(dict(row));
    }
    return kept;
}

impl _norm_msg(msg: dict[str, any]) -> str {
    stable: dict[str, any] = {};
    for key in msg {
        if str(key) == "timestamp" {
            continue;
        }
        stable[str(key)] = msg[key];
    }
    return json.dumps(stable, sort_keys=True, default=str);
}

impl _common_prefix_len(
    recorded: list[dict[str, any]], incoming: list[dict[str, any]]
) -> int {
    limit: int = len(recorded);
    if len(incoming) < limit {
        limit = len(incoming);
    }
    count: int = 0;
    while count < limit {
        left: str = _norm_msg(recorded[count]);
        right: str = _norm_msg(incoming[count]);
        if left != right {
            break;
        }
        count += 1;
    }
    return count;
}

impl note_compaction(summary: str, tokens_before: int) {
    _PENDING_COMPACTION.clear();
    _PENDING_COMPACTION["summary"] = str(summary);
    _PENDING_COMPACTION["tokens_before"] = int(tokens_before);
}

impl clear_pending_compaction -> bool {
    _PENDING_COMPACTION.clear();
    return True;
}

impl pending_compaction -> dict[str, any] {
    return dict(_PENDING_COMPACTION);
}

impl _read_transcript(cwd: str, session_id: str) -> dict[str, any] {
    fresh: dict[str, any] = {"header": None, "entries": [], "legacy": False};
    path: str = _session_path(cwd, session_id);
    if os.path.isfile(path) {
        loaded: dict[str, any] = read_session_file(path);
        return {"header": loaded["header"], "entries": loaded["entries"], "legacy": False};
    }
    legacy: dict[str, any] | None = _legacy_record(cwd, session_id);
    if legacy is None {
        return fresh;
    }
    messages: any = legacy.get("messages", []);
    if not isinstance(messages, list) {
        messages = [];
    }
    header: dict[str, any] = make_header(session_id, str(legacy.get("cwd", cwd)));
    created: any = legacy.get("createdAt");
    if isinstance(created, str) and created {
        header["timestamp"] = created;
    }
    entries: list[dict[str, any]] = [];
    parent: str = "";
    legacy_name: any = legacy.get("sessionName");
    if isinstance(legacy_name, str) and legacy_name {
        if legacy_name != _DEFAULT_NAME {
            parent = "";
        }
    }
    for msg in messages {
        if not isinstance(msg, dict) {
            continue;
        }
        row_msg: dict[str, any] = msg;
        if str(row_msg.get("role", "")) == "system" {
            continue;
        }
        row: dict[str, any] = make_message_entry(row_msg, parent);
        entries.append(row);
        parent = entry_id_of(row);
    }
    if isinstance(legacy_name, str) and legacy_name and legacy_name != _DEFAULT_NAME {
        named: dict[str, any] = make_session_info_entry(legacy_name, parent);
        entries.append(named);
    }
    return {"header": header, "entries": entries, "legacy": True};
}

impl _write_transcript(
    cwd: str,
    session_id: str,
    header: dict[str, any],
    entries: list[dict[str, any]],
) -> bool {
    wrote: bool = write_session_file(_session_path(cwd, session_id), header, entries);
    if wrote {
        legacy_path: str = _legacy_session_path(cwd, session_id);
        if os.path.isfile(legacy_path) {
            try {
                os.remove(legacy_path);
            } except OSError {}
        }
    }
    return wrote;
}

impl _legacy_record(cwd: str, session_id: str) -> dict[str, any] | None {
    raw = _read_json(_legacy_session_path(cwd, session_id));
    if not _is_record(raw) {
        return None;
    }
    rec: dict[str, any] = raw;
    if str(rec.get("sessionId", "")) != session_id {
        return None;
    }
    return rec;
}

impl _stamp_of(entries: list[dict[str, any]]) -> str {
    if not entries {
        return "";
    }
    last: dict[str, any] = entries[len(entries) - 1];
    return str(last.get("timestamp", ""));
}

impl _record_from_transcript(
    cwd: str, session_id: str, transcript: dict[str, any]
) -> dict[str, any] | None {
    header: any = transcript.get("header");
    entries: list[dict[str, any]] = transcript["entries"];
    header_ok: bool = isinstance(header, dict);
    if not header_ok and not entries {
        return None;
    }
    header_row: dict[str, any] = header if header_ok else {};
    messages: list[dict[str, any]] = messages_of(entries);
    created: str = str(header_row.get("timestamp", ""));
    if not created {
        created = _stamp_of(entries);
    }
    updated: str = _stamp_of(entries);
    if not updated {
        updated = created;
    }
    name: str = session_name_of(entries);
    if not name {
        name = _DEFAULT_NAME;
    }
    record_cwd: str = str(header_row.get("cwd", "")) or cwd;
    record: dict[str, any] = {
        "sessionId": session_id,
        "sessionName": name,
        "cwd": record_cwd,
        "createdAt": created,
        "updatedAt": updated,
        "messages": messages,
    };
    model_name: str = model_of(entries);
    if model_name {
        record["model"] = model_name;
    }
    return record;
}

impl _index_path(cwd: str) -> str {
    return os.path.join(_sessions_dir(cwd), _INDEX_NAME);
}

impl is_valid_session_id(session_id: str) -> bool {
    return isinstance(session_id, str) and re.match(_SESSION_ID_PATTERN, session_id) is not None;
}

impl _next_epoch_ms -> int {
    ms = int(time.time() * 1000);
    if ms <= _last_id_ms {
        ms = _last_id_ms + 1;
    }
    _last_id_ms = ms;
    return ms;
}

impl new_session_id -> str {
    return "sess_" + str(_next_epoch_ms());
}

impl _iso_from_ms(ms: int) -> str {
    (secs, msec) = divmod(ms, 1000);
    days: int = secs // 86400;
    rem: int = secs % 86400;
    z: int = days + 719468;
    era: int = z // 146097;
    doe: int = z - era * 146097;
    yoe: int = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365;
    y: int = yoe + era * 400;
    doy: int = doe - (365 * yoe + yoe // 4 - yoe // 100);
    mp: int = (5 * doy + 2) // 153;
    d: int = doy - (153 * mp + 2) // 5 + 1;
    m: int = mp + 3;
    if mp >= 10 {
        m = mp - 9;
    }
    if m <= 2 {
        y += 1;
    }
    hh: int = rem // 3600;
    mi: int = (rem % 3600) // 60;
    ss: int = rem % 60;
    return f"{y:04d}-{m:02d}-{d:02d}T{hh:02d}:{mi:02d}:{ss:02d}.{msec:03d}Z";
}

impl _now_iso -> str {
    return _iso_from_ms(_next_epoch_ms());
}

impl _read_json(path: str) -> any {
    try {
        fh = open(path, "r");
        try {
            return json.loads(fh.read());
        } finally {
            fh.close();
        }
    } except (OSError, ValueError) {
        return None;
    }
}

impl _write_json(path: str, data: any) -> bool {
    try {
        fh = open(path, "w");
        try {
            fh.write(json_pretty(json.dumps(data)));
            fh.write("\n");
            return True;
        } finally {
            fh.close();
        }
    } except OSError {
        return False;
    }
}

impl _is_record(rec: any) -> bool {
    if not isinstance(rec, dict) {
        return False;
    }
    d: dict[str, any] = rec;
    return (
        isinstance(d.get("sessionId"), str)
        and isinstance(d.get("sessionName"), str)
        and isinstance(d.get("cwd"), str)
        and isinstance(d.get("updatedAt"), str)
        and isinstance(d.get("messages"), list)
    );
}

impl _is_index_entry(item: any) -> bool {
    if not isinstance(item, dict) {
        return False;
    }
    d: dict[str, any] = item;
    return (
        isinstance(d.get("id"), str)
        and isinstance(d.get("name"), str)
        and isinstance(d.get("cwd"), str)
        and isinstance(d.get("updatedAt"), str)
        and isinstance(d.get("messageCount"), (int, float))
    );
}

impl _entry_sort_key(rec: dict[str, any]) -> str {
    return str(rec.get("updatedAt", "")) + "\u0000" + str(rec.get("id", ""));
}

impl _newest_first(entries: list[dict[str, any]]) -> list[dict[str, any]] {
    return sorted(entries, key=_entry_sort_key, reverse=True);
}

impl _read_index(cwd: str) -> tuple[list[dict[str, any]], bool] {
    raw = _read_json(_index_path(cwd));
    valid: list[dict[str, any]] = [];
    if not isinstance(raw, list) {
        return (valid, False);
    }
    for item in raw {
        if not _is_index_entry(item) or not is_valid_session_id(str(item["id"])) {
            continue;
        }
        sid = str(item["id"]);
        if not os.path.exists(_session_path(cwd, sid))
            and not os.path.exists(_legacy_session_path(cwd, sid))
        {
            continue;
        }
        valid.append({
            "id": sid,
            "name": str(item["name"]),
            "cwd": str(item["cwd"]),
            "updatedAt": str(item["updatedAt"]),
            "messageCount": int(item["messageCount"]),
        });
    }
    return (valid, True);
}

impl _write_index(cwd: str, entries: list[dict[str, any]]) -> bool {
    sdir = _sessions_dir(cwd);
    try {
        os.makedirs(sdir, exist_ok=True);
    } except OSError {
        return False;
    }
    return _write_json(_index_path(cwd), entries);
}

impl _iso_ms(stamp: str) -> int {
    text: str = str(stamp).strip();
    if not text {
        return 0;
    }
    if text.endswith("Z") {
        text = text[:-1] + "+00:00";
    }
    try {
        dt = datetime.datetime.fromisoformat(text);
        return int(dt.timestamp() * 1000);
    } except Exception {
        return 0;
    }
}

impl _upsert_index_entry(cwd: str, rec: dict[str, any]) -> bool {
    (entries, _ok) = _read_index(cwd);
    kept: list[dict[str, any]] = [];
    for existing in entries {
        if str(existing["id"]) != str(rec["id"]) {
            kept.append(existing);
        }
    }
    ms: int = _iso_ms(str(rec["updatedAt"]));
    if ms < _last_stamp_ms {
        ms = _last_stamp_ms;
    }
    ms += 1;
    _last_stamp_ms = ms;
    kept.append({
        "id": str(rec["id"]),
        "name": str(rec["name"]),
        "cwd": str(rec["cwd"]),
        "updatedAt": _iso_from_ms(ms),
        "messageCount": int(rec["messageCount"]),
    });
    return _write_index(cwd, kept);
}

impl _scan_directory(cwd: str) -> list[dict[str, any]] {
    found: list[dict[str, any]] = [];
    sdir: str = _sessions_dir(cwd);
    if not os.path.isdir(sdir) {
        return found;
    }
    try {
        names = os.listdir(sdir);
    } except OSError {
        return found;
    }
    seen: dict[str, bool] = {};
    for name in names {
        entry_name: str = str(name);
        sid: str = "";
        if entry_name.endswith(_TRANSCRIPT_SUFFIX) {
            sid = entry_name[: len(entry_name) - len(_TRANSCRIPT_SUFFIX)];
        } elif entry_name.endswith(_LEGACY_TRANSCRIPT_SUFFIX) {
            sid = entry_name[: len(entry_name) - len(_LEGACY_TRANSCRIPT_SUFFIX)];
        } else {
            continue;
        }
        if entry_name == _INDEX_NAME or entry_name == _LEGACY_INDEX_NAME {
            continue;
        }
        if not is_valid_session_id(sid) or seen.get(sid, False) {
            continue;
        }
        seen[sid] = True;
        rec: dict[str, any] | None = get_session_record(cwd, sid);
        if rec is None {
            continue;
        }
        messages: any = rec.get("messages", []);
        count: int = len(messages) if isinstance(messages, list) else 0;
        found.append({
            "id": sid,
            "name": str(rec.get("sessionName", "")),
            "cwd": str(rec.get("cwd", cwd)),
            "updatedAt": str(rec.get("updatedAt", "")),
            "messageCount": count,
        });
    }
    return found;
}

impl save_session(
    cwd: str, history: list[dict[str, any]], name: str = "", session_id: str = "", model: str = ""
) -> dict[str, any] {
    sid: str = session_id or new_session_id();
    if not is_valid_session_id(sid) {
        raise ValueError("invalid session id: " + str(sid));
    }
    sdir: str = _sessions_dir(cwd);
    try {
        os.makedirs(sdir, exist_ok=True);
    } except OSError as exc {
        raise ValueError("cannot create sessions dir: " + str(exc));
    }
    transcript: dict[str, any] = _read_transcript(cwd, sid);
    header: any = transcript.get("header");
    header_row: dict[str, any] = header if isinstance(header, dict) else make_header(sid, cwd);
    entries: list[dict[str, any]] = list(transcript["entries"]);
    incoming: list[dict[str, any]] = store_messages(history);

    pending: dict[str, any] = pending_compaction();
    if pending.get("summary") is not None {
        summary: str = str(pending.get("summary", ""));
        tokens: int = int(pending.get("tokens_before", 0));
        comp: dict[str, any] = make_compaction_entry(summary, "", tokens, leaf_id_of(entries));
        comp["firstKeptEntryId"] = entry_id_of(comp);
        entries = [comp];
        clear_pending_compaction();
    }

    previous_model: str = model_of(entries);
    current_name: str = session_name_of(entries);
    stored: list[dict[str, any]] = messages_of(entries);
    prefix: int = _common_prefix_len(stored, incoming);
    if prefix < len(stored) {
        entries = [];
        stored = [];
    }
    already: int = len(stored);

    final_model: str = model.strip() if isinstance(model, str) else "";
    if not final_model and previous_model {
        final_model = previous_model;
    }
    trimmed: str = name.strip();
    final_name: str = current_name;
    if trimmed {
        final_name = trimmed;
    }
    if not final_name {
        final_name = _DEFAULT_NAME;
    }

    parent: str = leaf_id_of(entries);
    index: int = already;
    while index < len(incoming) {
        row: dict[str, any] = make_message_entry(incoming[index], parent);
        entries.append(row);
        parent = entry_id_of(row);
        index += 1;
    }
    if final_model and final_model != previous_model {
        entries.append(make_model_change_entry("", final_model, leaf_id_of(entries)));
    }
    if final_name != current_name {
        entries.append(make_session_info_entry(final_name, leaf_id_of(entries)));
    }
    if not _write_transcript(cwd, sid, header_row, entries) {
        raise ValueError("cannot write transcript: " + _session_path(cwd, sid));
    }
    record: dict[str, any] | None = _record_from_transcript(
        cwd, sid, {"header": header_row, "entries": entries}
    );
    if record is None {
        raise ValueError("cannot build session record: " + sid);
    }
    rec: dict[str, any] = record;
    updated: str = str(rec.get("updatedAt", "")) or _now_iso();
    _upsert_index_entry(
        cwd,
        {
            "id": sid,
            "name": final_name,
            "cwd": str(rec.get("cwd", cwd)),
            "updatedAt": updated,
            "messageCount": len(incoming),
        },
    );
    messages: any = rec.get("messages", []);
    return {
        "id": sid,
        "name": final_name,
        "path": _session_path(cwd, sid),
        "created": str(rec.get("createdAt", "")),
        "updated": updated,
        "messageCount": len(messages) if isinstance(messages, list) else 0,
        "model": final_model,
    };
}

impl get_session_record(cwd: str, session_id: str) -> dict[str, any] | None {
    if not is_valid_session_id(session_id) {
        return None;
    }
    transcript: dict[str, any] = _read_transcript(cwd, session_id);
    record: dict[str, any] | None = _record_from_transcript(cwd, session_id, transcript);
    if record is None {
        legacy: dict[str, any] | None = _legacy_record(cwd, session_id);
        if legacy is not None {
            return legacy;
        }
        return None;
    }
    rec: dict[str, any] = record;
    name: str = str(rec.get("sessionName", ""));
    if name == _DEFAULT_NAME {
        indexed: list[dict[str, any]] = _read_index(cwd)[0];
        for item in indexed {
            if str(item.get("id", "")) == session_id {
                stored_name: str = str(item.get("name", ""));
                if stored_name and stored_name != _DEFAULT_NAME {
                    rec["sessionName"] = stored_name;
                }
            }
        }
    }
    return rec;
}

impl load_session(cwd: str, session_id: str) -> list[dict[str, any]] {
    rec: dict[str, any] | None = get_session_record(cwd, session_id);
    if rec is None {
        return [];
    }
    messages: any = rec.get("messages");
    if not isinstance(messages, list) {
        return [];
    }
    return messages;
}

impl list_sessions(cwd: str) -> list[dict[str, any]] {
    sdir = _sessions_dir(cwd);
    if not os.path.isdir(sdir) {
        return [];
    }
    (indexed, index_ok) = _read_index(cwd);
    merged: list[dict[str, any]] = [];
    seen: set[str] = set();
    for item in indexed {
        merged.append(item);
        seen.add(str(item["id"]));
    }
    for item in _scan_directory(cwd) {
        if str(item["id"]) not in seen {
            merged.append(item);
        }
    }
    ordered = _newest_first(merged);
    if not index_ok and ordered {
        _write_index(cwd, ordered);
    }
    return ordered;
}

impl rename_session(cwd: str, session_id: str, name: str) -> bool {
    trimmed: str = name.strip();
    if not trimmed or not is_valid_session_id(session_id) {
        return False;
    }
    transcript: dict[str, any] = _read_transcript(cwd, session_id);
    header: any = transcript.get("header");
    if not isinstance(header, dict) {
        return False;
    }
    entries: list[dict[str, any]] = list(transcript["entries"]);
    if session_name_of(entries) != trimmed {
        entries.append(make_session_info_entry(trimmed, leaf_id_of(entries)));
    }
    header_row: dict[str, any] = header;
    if not _write_transcript(cwd, session_id, header_row, entries) {
        return False;
    }
    updated: str = _stamp_of(entries);
    if not updated {
        updated = _now_iso();
    }
    _upsert_index_entry(
        cwd,
        {
            "id": session_id,
            "name": trimmed,
            "cwd": str(header_row.get("cwd", cwd)) or cwd,
            "updatedAt": updated,
            "messageCount": len(messages_of(entries)),
        },
    );
    return True;
}

impl delete_session(cwd: str, session_id: str) -> bool {
    if not is_valid_session_id(session_id) {
        return False;
    }
    path: str = _session_path(cwd, session_id);
    existed: bool = os.path.exists(path);
    if existed {
        try {
            os.remove(path);
        } except OSError {
            return False;
        }
    }
    legacy_path: str = _legacy_session_path(cwd, session_id);
    if os.path.isfile(legacy_path) {
        existed = True;
        try {
            os.remove(legacy_path);
        } except OSError {
            return False;
        }
    }
    (entries, _ok) = _read_index(cwd);
    remaining: list[dict[str, any]] = [];
    removed_entry = False;
    for item in entries {
        if str(item["id"]) == session_id {
            removed_entry = True;
        } else {
            remaining.append(item);
        }
    }
    if existed or removed_entry {
        _write_index(cwd, remaining);
    }
    return existed or removed_entry;
}
