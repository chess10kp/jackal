impl read_transcript(path: str, sid: str) -> dict[str, any] {
    parsed: dict[str, any] = read_session_file(path);
    header: any = parsed["header"];
    entries: list[dict[str, any]] = parsed["entries"];
    if parsed["errors"] {
        raise ValueError("unreadable session transcript: " + path);
    }
    if header is None {
        if entries {
            raise ValueError("session transcript has no header: " + path);
        }
        return {"header": None, "entries": [], "leafId": ""};
    }
    if str(header.get("id", "")) != sid {
        raise ValueError("session transcript belongs to another session: " + path);
    }
    leaf: str = leaf_id_of(entries);
    if "leafId" in header {
        stored: any = header.get("leafId");
        if stored is None or stored == "" {
            leaf = "";
        } elif isinstance(stored, str) and any(entry_id_of(row) == stored for row in entries) {
            leaf = stored;
        } else {
            raise ValueError("session transcript leafId is unknown: " + path);
        }
    }
    return {"header": header, "entries": entries, "leafId": leaf};
}

impl stable_message(msg: dict[str, any]) -> str {
    trimmed: dict[str, any] = dict(msg);
    trimmed.pop("timestamp", None);
    return json.dumps(trimmed, sort_keys=True, default=str);
}

impl write_atomic(path: str, text: str) {
    folder: str = os.path.dirname(path);
    os.makedirs(folder, exist_ok=True);
    (handle, staging) = tempfile.mkstemp(dir=folder, prefix=".jackal-", suffix=".tmp");
    try {
        with os.fdopen(handle, "w", encoding="utf-8") as fh {
            fh.write(text);
            fh.flush();
            os.fsync(fh.fileno());
        }
        os.replace(staging, path);
    } except BaseException as exc {
        if os.path.exists(staging) {
            os.remove(staging);
        }
        raise exc;
    }
}

impl ConversationStore.path -> str {
    if not is_valid_session_id(self.sid) {
        raise ValueError("invalid session id: " + str(self.sid));
    }
    return os.path.join(str(self.cwd), ".jackal", "sessions", self.sid + ".jsonl");
}

impl ConversationStore.partial_path -> str {
    base: str = self.path();
    return base[:len(base) - len(".jsonl")] + ".partial.json";
}

impl ConversationStore._read -> dict[str, any] {
    return read_transcript(self.path(), self.sid);
}

impl ConversationStore.load -> list[dict[str, any]] {
    current: dict[str, any] = self._read();
    return branch_context(current["entries"], current["leafId"])["messages"];
}

impl ConversationStore.save(messages: list[dict[str, any]]) {
    current: dict[str, any] = self._read();
    entries: list[dict[str, any]] = list(current["entries"]);
    leaf: str = current["leafId"];
    ctx: dict[str, any] = branch_context(entries, leaf);
    stored: list[dict[str, any]] = ctx["messages"];
    rows: list[dict[str, any]] = ctx["rows"];
    shared: int = 0;
    while shared < len(stored) and shared < len(messages)
    and stable_message(stored[shared]) == stable_message(messages[shared]) {
        shared += 1;
    }
    if current["header"] is not None and shared == len(stored) and shared == len(messages) {
        self.clear_checkpoint();
        return;
    }
    if shared < len(stored) {
        fork_parent: any = rows[shared].get("parentId");
        leaf = fork_parent if isinstance(fork_parent, str) else "";
    }
    idx: int = shared;
    while idx < len(messages) {
        row: dict[str, any] = make_message_entry(messages[idx], leaf);
        entries.append(row);
        leaf = entry_id_of(row);
        idx += 1;
    }
    header: dict[str, any] = current["header"] if current["header"] is not None else make_header(self.sid, self.cwd);
    header = dict(header);
    header["leafId"] = leaf or None;
    write_atomic(self.path(), encode_session_text(header, entries));
    self.clear_checkpoint();
}

impl ConversationStore.clear_checkpoint {
    side: str = self.partial_path();
    if os.path.exists(side) {
        os.remove(side);
    }
}

impl ConversationStore.checkpoint(text: str) {
    record: dict[str, any] = {
        "sid": self.sid,
        "leafId": self._read()["leafId"],
        "text": str(text),
        "timestamp": int(time.time() * 1000),
    };
    write_atomic(self.partial_path(), json.dumps(record, separators=(",", ":")));
}

impl ConversationStore.recover -> str {
    side: str = self.partial_path();
    if not os.path.isfile(side) {
        return "";
    }
    record: any = None;
    try {
        with open(side, "r", encoding="utf-8") as fh {
            record = json.loads(fh.read());
        }
    } except Exception {
        record = None;
    }
    leaf: str = self._read()["leafId"];
    if not isinstance(record, dict) or record.get("sid") != self.sid
    or record.get("leafId") != leaf or not isinstance(record.get("text"), str) {
        self.clear_checkpoint();
        return "";
    }
    return record["text"];
}
