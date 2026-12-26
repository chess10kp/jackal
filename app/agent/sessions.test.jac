import os;
import json;
import re;
import tempfile;
import shutil;
import time;

import from .sessions_core { note_compaction, pending_compaction }

def _make_tmp -> str {
    return tempfile.mkdtemp(prefix="jackal-sessions-test-");
}

def _cleanup(tmp: str) {
    shutil.rmtree(tmp, ignore_errors=True);
}

def _hist(*exchanges: str) -> list[dict[str, any]] {
    out: list[dict[str, any]] = [{"role": "system", "content": "sys prompt"}];
    for text in exchanges {
        out.append({"role": "user", "content": text});
        out.append({"role": "assistant", "content": "reply: " + text});
    }
    return out;
}

def _read_raw(path: str) -> any {
    fh = open(path, "r");
    try {
        return json.load(fh);
    } finally {
        fh.close();
    }
}

def _read_lines(path: str) -> list[dict[str, any]] {
    rows: list[dict[str, any]] = [];
    fh = open(path, "r", encoding="utf-8");
    try {
        for line in fh.read().split("\n") {
            trimmed: str = line.strip();
            if not trimmed {
                continue;
            }
            parsed: any = json.loads(trimmed);
            if isinstance(parsed, dict) {
                rows.append(parsed);
            }
        }
    } finally {
        fh.close();
    }
    return rows;
}

def _write_text(path: str, text: str) {
    os.makedirs(str(os.path.dirname(path)), exist_ok=True);
    fh = open(path, "w");
    try {
        fh.write(text);
    } finally {
        fh.close();
    }
}

def _write_lines(path: str, rows: list[dict[str, any]]) {
    os.makedirs(str(os.path.dirname(path)), exist_ok=True);
    fh = open(path, "w", encoding="utf-8");
    try {
        for row in rows {
            fh.write(json.dumps(row) + "\n");
        }
    } finally {
        fh.close();
    }
}

def _entries_only(rows: list[dict[str, any]]) -> list[dict[str, any]] {
    out: list[dict[str, any]] = [];
    for row in rows {
        if str(row.get("type", "")) == "session" {
            continue;
        }
        out.append(row);
    }
    return out;
}

def _message_rows(rows: list[dict[str, any]]) -> list[dict[str, any]] {
    out: list[dict[str, any]] = [];
    for row in rows {
        if str(row.get("type", "")) == "message" {
            out.append(row);
        }
    }
    return out;
}

def _is_iso_z(value: str) -> bool {
    return re.match(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$", value) is not None;
}

test "save writes Pi's JSONL: v3 header, chained message entries, no system prompt" {
    tmp = _make_tmp();
    try {
        hist: list[dict[str, any]] = _hist("hello", "how are you");
        meta: dict[str, any] = save_session(tmp, hist);
        assert isinstance(meta, dict);
        assert meta["name"] == "new session";
        assert meta["messageCount"] == 4, str(meta["messageCount"]);
        assert os.path.exists(str(meta["path"]));
        assert str(meta["path"]).endswith(".jsonl"), str(meta["path"]);

        rows: list[dict[str, any]] = _read_lines(str(meta["path"]));
        header: dict[str, any] = rows[0];
        assert str(header["type"]) == "session", str(header);
        assert int(header["version"]) == 3, str(header);
        assert str(header["id"]) == str(meta["id"]), str(header);
        assert str(header["cwd"]) == tmp, str(header);
        assert _is_iso_z(str(header["timestamp"])), str(header);

        entries: list[dict[str, any]] = _message_rows(rows);
        assert len(entries) == 4, str(len(entries));
        assert entries[0]["parentId"] is None, str(entries[0]);
        for pos in range(1, len(entries)) {
            assert str(entries[pos]["parentId"]) == str(entries[pos - 1]["id"]), str(pos);
        }
        for row in entries {
            assert re.match(r"^[0-9a-f]{8}$", str(row["id"])) is not None, str(row["id"]);
            body: dict[str, any] = row["message"];
            assert str(body["role"]) != "system", str(body);
        }
        assert str(entries[0]["message"]["content"]) == "hello", str(entries[0]);

        loaded: list[dict[str, any]] = load_session(tmp, str(meta["id"]));
        assert len(loaded) == 4, str(loaded);
        assert str(loaded[0]["content"]) == "hello", str(loaded[0]);
        for msg in loaded {
            assert str(msg["role"]) != "system", str(msg);
        }
    } finally {
        _cleanup(tmp);
    }
}

test "resaving appends only the new tail and keeps entry ids" {
    tmp = _make_tmp();
    try {
        meta: dict[str, any] = save_session(tmp, _hist("one"));
        first: list[dict[str, any]] = _message_rows(_read_lines(str(meta["path"])));
        again: dict[str, any] = save_session(
            tmp, _hist("one", "two"), session_id=str(meta["id"])
        );
        assert again["id"] == meta["id"];
        assert again["created"] == meta["created"];
        second: list[dict[str, any]] = _message_rows(_read_lines(str(meta["path"])));
        assert len(first) == 2, str(len(first));
        assert len(second) == 4, str(len(second));
        for pos in range(0, 2) {
            assert str(second[pos]["id"]) == str(first[pos]["id"]), str(pos);
        }
        assert len(load_session(tmp, str(meta["id"]))) == 4;
    } finally {
        _cleanup(tmp);
    }
}

test "legacy .json transcripts still load, list, and get converted on save" {
    tmp = _make_tmp();
    try {
        fixture: str = '{"sessionId": "sess_1779521512249", "sessionName": "legacy chat", "cwd": "/home/jac/repos/jackal", "createdAt": "2026-05-23T13:38:24.261Z", "updatedAt": "2026-05-23T13:45:44.126Z", "messages": [{"role": "system", "content": "old prompt"}, {"role": "user", "content": "hi"}, {"role": "assistant", "content": "hello"}]}';
        os.makedirs(_sessions_dir(tmp), exist_ok=True);
        _write_text(os.path.join(_sessions_dir(tmp), "sess_1779521512249.json"), fixture);

        loaded: list[dict[str, any]] = load_session(tmp, "sess_1779521512249");
        assert len(loaded) == 2, str(loaded);
        assert str(loaded[0]["content"]) == "hi", str(loaded[0]);

        listed: list[dict[str, any]] = list_sessions(tmp);
        assert len(listed) == 1, str(listed);
        assert str(listed[0]["id"]) == "sess_1779521512249";
        assert str(listed[0]["name"]) == "legacy chat";
        assert int(listed[0]["messageCount"]) == 2;
        assert latest_session_id(tmp) == "sess_1779521512249";

        meta: dict[str, any] = save_session(
            tmp, _hist("ours"), name="converted", session_id="sess_1779521512249"
        );
        assert os.path.exists(str(meta["path"]));
        assert not os.path.exists(
            os.path.join(_sessions_dir(tmp), "sess_1779521512249.json")
        );
        rows: list[dict[str, any]] = _read_lines(str(meta["path"]));
        assert str(rows[0]["type"]) == "session", str(rows[0]);
        names: list[str] = [];
        for row in _entries_only(rows) {
            if str(row.get("type", "")) == "session_info" {
                names.append(str(row.get("name", "")));
            }
        }
        assert "converted" in names, str(names);
    } finally {
        _cleanup(tmp);
    }
}

test "list_sessions merges index and scan newest first with counts" {
    tmp = _make_tmp();
    try {
        m1: dict[str, any] = save_session(tmp, _hist("first"), name="oldest chat");
        m2: dict[str, any] = save_session(tmp, _hist("second"), name="newest chat");
        ledger: list[dict[str, any]] = [
            {"type": "session", "version": 3, "id": "sess_111111111111", "timestamp": "2026-01-01T00:00:00.000Z", "cwd": tmp},
            {"type": "message", "id": "aaaa0001", "parentId": None, "timestamp": "2026-01-01T00:00:00.000Z", "message": {"role": "user", "content": "a"}},
            {"type": "message", "id": "aaaa0002", "parentId": "aaaa0001", "timestamp": "2026-01-01T00:00:01.000Z", "message": {"role": "assistant", "content": "b"}},
        ];
        _write_lines(
            os.path.join(_sessions_dir(tmp), "sess_111111111111.jsonl"), ledger
        );

        entries: list[dict[str, any]] = list_sessions(tmp);
        assert [str(e["id"]) for e in entries] == [
            m2["id"],
            m1["id"],
            "sess_111111111111",
        ], str([str(e["id"]) for e in entries]);
        assert str(entries[0]["name"]) == "newest chat";
        assert str(entries[1]["name"]) == "oldest chat";
        assert int(entries[0]["messageCount"]) == 2;
        assert int(entries[2]["messageCount"]) == 2;

        empty: str = _make_tmp();
        try {
            assert list_sessions(empty) == [];
            assert latest_session_id(empty) is None;
        } finally {
            _cleanup(empty);
        }
    } finally {
        _cleanup(tmp);
    }
}

test "rename appends a session_info entry and updates the index" {
    tmp = _make_tmp();
    try {
        hist: list[dict[str, any]] = _hist("a");
        meta: dict[str, any] = save_session(tmp, hist, name="before");
        assert rename_session(tmp, str(meta["id"]), "after");

        rows: list[dict[str, any]] = _entries_only(_read_lines(str(meta["path"])));
        last: dict[str, any] = rows[len(rows) - 1];
        assert str(last["type"]) == "session_info", str(last);
        assert str(last["name"]) == "after", str(last);

        index_raw: any = _read_raw(os.path.join(_sessions_dir(tmp), "index.json"));
        names: dict[str, str] = {};
        for item in index_raw {
            names[str(item["id"])] = str(item["name"]);
        }
        assert names[str(meta["id"])] == "after", str(names);

        listed: list[dict[str, any]] = list_sessions(tmp);
        assert str(listed[0]["name"]) == "after";
        assert len(load_session(tmp, str(meta["id"]))) == 2;
        assert not rename_session(tmp, "sess_999999999999", "nope");
        assert not rename_session(tmp, str(meta["id"]), "   ");
        assert not rename_session(tmp, "../escape", "nope");
    } finally {
        _cleanup(tmp);
    }
}

test "delete removes the transcript and the index entry" {
    tmp = _make_tmp();
    try {
        keep: dict[str, any] = save_session(tmp, _hist("keep"), name="kept");
        gone: dict[str, any] = save_session(tmp, _hist("gone"), name="deleted");
        assert delete_session(tmp, str(gone["id"]));
        assert not os.path.exists(str(gone["path"]));

        index_raw: any = _read_raw(os.path.join(_sessions_dir(tmp), "index.json"));
        ids: list[str] = [];
        for item in index_raw {
            ids.append(str(item["id"]));
        }
        assert gone["id"] not in ids, str(ids);
        assert keep["id"] in ids, str(ids);

        listed: list[str] = [str(e["id"]) for e in list_sessions(tmp)];
        assert gone["id"] not in listed;
        assert keep["id"] in listed;
        assert load_session(tmp, str(gone["id"])) == [];
        assert not delete_session(tmp, str(gone["id"]));
        assert not delete_session(tmp, "sess_424242424242");
        assert not delete_session(tmp, "../escape");
    } finally {
        _cleanup(tmp);
    }
}

test "corrupt lines and non-session files are skipped without crashing" {
    tmp = _make_tmp();
    try {
        good: dict[str, any] = save_session(tmp, _hist("good"), name="good one");
        _write_text(os.path.join(_sessions_dir(tmp), "sess_123456789012.jsonl"), "{not json\n");
        _write_text(
            os.path.join(_sessions_dir(tmp), "sess_123456789013.json"), "[1, 2, 3]"
        );
        _write_text(
            os.path.join(_sessions_dir(tmp), "sess_123456789014.json"),
            '{"sessionId": "other-id", "sessionName": "mismatch", "cwd": "x", "updatedAt": "2026-01-01T00:00:00.000Z", "messages": []}',
        );
        _write_text(os.path.join(_sessions_dir(tmp), "not-a-session.txt"), "ignored");

        listed: list[str] = [str(e["id"]) for e in list_sessions(tmp)];
        assert listed == [str(good["id"])], str(listed);
        assert load_session(tmp, "sess_123456789012") == [];
        assert load_session(tmp, "sess_123456789013") == [];
        assert load_session(tmp, "sess_123456789014") == [];
        assert len(load_session(tmp, str(good["id"]))) == 2;
    } finally {
        _cleanup(tmp);
    }
}

test "missing or corrupt index falls back to scan and gets rebuilt" {
    tmp = _make_tmp();
    try {
        m1: dict[str, any] = save_session(tmp, _hist("one"), name="first");
        m2: dict[str, any] = save_session(tmp, _hist("two"), name="second");
        index_path: str = os.path.join(_sessions_dir(tmp), "index.json");

        os.remove(index_path);
        entries: list[dict[str, any]] = list_sessions(tmp);
        assert [str(e["id"]) for e in entries] == [m2["id"], m1["id"]];
        rebuilt: any = _read_raw(index_path);
        assert len(rebuilt) == 2, str(rebuilt);

        _write_text(index_path, "}{ total garbage {");
        entries2: list[dict[str, any]] = list_sessions(tmp);
        assert [str(e["id"]) for e in entries2] == [m2["id"], m1["id"]];
        assert latest_session_id(tmp) == m2["id"];

        assert delete_session(tmp, str(m2["id"]));
        assert delete_session(tmp, str(m1["id"]));
        assert latest_session_id(tmp) is None;
    } finally {
        _cleanup(tmp);
    }
}

test "ids stay sess_<epoch_ms> digits-only and reject traversal" {
    tmp = _make_tmp();
    try {
        first: str = new_session_id();
        second: str = new_session_id();
        assert re.match(r"^sess_[0-9]+$", first) is not None;
        assert re.match(r"^sess_[0-9]+$", second) is not None;
        assert first != second;
        assert int(first[5:]) <= int(second[5:]);

        failed: bool = False;
        try {
            save_session(tmp, [], name="bad", session_id="../escape");
        } except ValueError {
            failed = True;
        }
        assert failed;
        assert load_session(tmp, "../../etc/passwd") == [];
        assert load_session(tmp, "") == [];
    } finally {
        _cleanup(tmp);
    }
}

test "latest_session_id resolves the most recently saved session" {
    tmp = _make_tmp();
    try {
        m1: dict[str, any] = save_session(tmp, _hist("one"), name="one");
        m2: dict[str, any] = save_session(tmp, _hist("two"), name="two");
        m3: dict[str, any] = save_session(tmp, _hist("three"), name="three");
        assert latest_session_id(tmp) == m3["id"];
        assert rename_session(tmp, str(m1["id"]), "touched");
        assert latest_session_id(tmp) == m1["id"];
        assert delete_session(tmp, str(m1["id"]));
        assert delete_session(tmp, str(m2["id"]));
        assert delete_session(tmp, str(m3["id"]));
        assert latest_session_id(tmp) is None;
    } finally {
        _cleanup(tmp);
    }
}

test "model persists as a model_change entry and survives later saves" {
    tmp = _make_tmp();
    try {
        meta: dict[str, any] = save_session(tmp, _hist("a"), name="plain");
        rows: list[dict[str, any]] = _entries_only(_read_lines(str(meta["path"])));
        models: list[str] = [];
        for row in rows {
            if str(row.get("type", "")) == "model_change" {
                models.append(str(row.get("modelId", "")));
            }
        }
        assert models == [], str(models);
        assert meta["model"] == "";

        m2: dict[str, any] = save_session(
            tmp,
            _hist("b"),
            name="with-model",
            session_id=str(meta["id"]),
            model="openrouter/anthropic/claude-sonnet-5",
        );
        assert m2["model"] == "openrouter/anthropic/claude-sonnet-5", str(m2);
        rec: dict[str, any] | None = get_session_record(tmp, str(m2["id"]));
        assert rec is not None;
        assert str(rec["model"]) == "openrouter/anthropic/claude-sonnet-5", str(rec);

        m3: dict[str, any] = save_session(tmp, _hist("c"), session_id=str(m2["id"]));
        assert m3["model"] == "openrouter/anthropic/claude-sonnet-5", str(m3);
    } finally {
        _cleanup(tmp);
    }
}

test "a pending compaction records a compaction entry and shrinks the context" {
    tmp = _make_tmp();
    try {
        meta: dict[str, any] = save_session(tmp, _hist("one", "two"));
        assert len(load_session(tmp, str(meta["id"]))) == 4;
        compacted: list[dict[str, any]] = [
            {"role": "system", "content": "sys prompt"},
            {"role": "user", "content": "SUMMARY OF EARLIER"},
            {"role": "user", "content": "latest"},
            {"role": "assistant", "content": "reply: latest"},
        ];
        note_compaction("SUMMARY OF EARLIER", 4242);
        meta2: dict[str, any] = save_session(
            tmp, compacted, session_id=str(meta["id"])
        );
        pending: dict[str, any] = pending_compaction();
        assert pending == {}, str(pending);
        rows: list[dict[str, any]] = _entries_only(_read_lines(str(meta2["path"])));
        comps: list[dict[str, any]] = [row for row in rows if str(row.get("type", "")) == "compaction"];
        assert len(comps) == 1, str(rows);
        assert str(comps[0]["summary"]) == "SUMMARY OF EARLIER", str(comps[0]);
        assert int(comps[0]["tokensBefore"]) == 4242, str(comps[0]);
        assert str(comps[0]["firstKeptEntryId"]) == str(comps[0]["id"]), str(comps[0]);
        assert len(_message_rows(rows)) == 6, str(rows);

        loaded: list[dict[str, any]] = load_session(tmp, str(meta2["id"]));
        contents: list[str] = [];
        for msg in loaded {
            contents.append(str(msg.get("content", "")));
        }
        assert contents == ["SUMMARY OF EARLIER", "latest", "reply: latest"], str(contents);
    } finally {
        _cleanup(tmp);
    }
}

test "get_session_record returns None for unknown or invalid ids" {
    tmp = _make_tmp();
    try {
        assert get_session_record(tmp, "sess_123456789") is None;
        assert get_session_record(tmp, "../escape") is None;
        meta: dict[str, any] = save_session(tmp, _hist("x"));
        rec: dict[str, any] | None = get_session_record(tmp, str(meta["id"]));
        assert rec is not None;
        assert str(rec["sessionId"]) == str(meta["id"]);
    } finally {
        _cleanup(tmp);
    }
}

test "export_session writes readable markdown from a transcript" {
    tmp = _make_tmp();
    out_path: str = os.path.join(tmp, "export", "out.md");
    try {
        hist: list[dict[str, any]] = [
            {"role": "system", "content": "hidden system prompt"},
            {"role": "user", "content": "list the files"},
            {
                "role": "assistant",
                "content": "",
                "tool_calls": [
                    {
                        "id": "c1",
                        "type": "function",
                        "function": {"name": "list_dir", "arguments": "{\"path\": \".\"}"},
                    },
                ],
            },
            {"role": "tool", "tool_call_id": "c1", "content": "src/\napp.jac"},
            {"role": "assistant", "content": "here they are"},
        ];
        meta: dict[str, any] = save_session(
            tmp, hist, name="probe run", model="openrouter/anthropic/claude-sonnet-5"
        );
        assert export_session(tmp, str(meta["id"]), out_path);
        text: str = "";
        fh: any = open(out_path, "r");
        try {
            text = str(fh.read());
        } finally {
            fh.close();
        }
        assert "# probe run" in text, text[:200];
        assert "- model: openrouter/anthropic/claude-sonnet-5" in text, text[:200];
        assert "## user" in text and "list the files" in text;
        assert "**tool call: list_dir**" in text;
        assert "### tool result" in text and "src/" in text;
        assert "here they are" in text;
        assert "hidden system prompt" not in text;
        assert not export_session(tmp, "sess_987654321", out_path);
        assert not export_session(tmp, str(meta["id"]), "/proc/nope/out.md");
    } finally {
        _cleanup(tmp);
    }
}

def _backdate_transcript(tmp: str, session_id: str, updated_iso: str) {
    path: str = os.path.join(tmp, ".jackal", "sessions", session_id + ".jsonl");
    rows: list[dict[str, any]] = _read_lines(path);
    if len(rows) > 1 {
        rows[len(rows) - 1]["timestamp"] = updated_iso;
    } else {
        rows[0]["timestamp"] = updated_iso;
    }
    _write_lines(path, rows);
    ipath: str = os.path.join(tmp, ".jackal", "sessions", "index.json");
    idx: any = _read_raw(ipath);
    pos: int = 0;
    while pos < len(idx) {
        ent: dict[str, any] = idx[pos];
        if str(ent.get("id")) == session_id {
            ent["updatedAt"] = updated_iso;
        }
        pos += 1;
    }
    _write_text(ipath, json.dumps(idx));
}

test "prune_sessions is disabled when both limits are zero" {
    tmp = _make_tmp();
    try {
        save_session(tmp, _hist("a"));
        assert prune_sessions(tmp, max_count=0, retention_days=0) == 0;
        assert len(list_sessions(tmp)) == 1;
    } finally {
        _cleanup(tmp);
    }
}

test "prune_sessions keeps newest N and rewrites the index" {
    tmp = _make_tmp();
    try {
        ids: list[str] = [];
        for text in ["one", "two", "three"] {
            meta: dict[str, any] = save_session(tmp, _hist(text));
            ids.append(str(meta["id"]));
            time.sleep(0.01);
        }
        pruned: int = prune_sessions(tmp, max_count=1);
        assert pruned == 2, str(pruned);
        remaining: list[dict[str, any]] = list_sessions(tmp);
        assert [str(e["id"]) for e in remaining] == [ids[2]];
        idx: any = _read_raw(os.path.join(_sessions_dir(tmp), "index.json"));
        assert [str(e["id"]) for e in idx] == [ids[2]];
        for sid in ids[:2] {
            assert not os.path.exists(os.path.join(_sessions_dir(tmp), sid + ".jsonl"));
        }
        assert os.path.exists(os.path.join(_sessions_dir(tmp), ids[2] + ".jsonl"));
    } finally {
        _cleanup(tmp);
    }
}

test "prune_sessions deletes sessions older than retention_days" {
    tmp = _make_tmp();
    try {
        old_meta: dict[str, any] = save_session(tmp, _hist("ancient"));
        new_meta: dict[str, any] = save_session(tmp, _hist("fresh"));
        old_id: str = str(old_meta["id"]);
        new_id: str = str(new_meta["id"]);
        _backdate_transcript(tmp, old_id, "2020-01-01T00:00:00.000Z");

        assert prune_sessions(tmp, retention_days=30) == 1;
        remaining: list[dict[str, any]] = list_sessions(tmp);
        assert [str(e["id"]) for e in remaining] == [new_id];
        assert not os.path.exists(os.path.join(_sessions_dir(tmp), old_id + ".jsonl"));
        assert os.path.exists(os.path.join(_sessions_dir(tmp), new_id + ".jsonl"));
    } finally {
        _cleanup(tmp);
    }
}

test "prune_sessions combines age and count limits safely on junk timestamps" {
    tmp = _make_tmp();
    try {
        a: dict[str, any] = save_session(tmp, _hist("a"));
        b: dict[str, any] = save_session(tmp, _hist("b"));
        c: dict[str, any] = save_session(tmp, _hist("c"));
        time.sleep(0.01);
        path: str = os.path.join(_sessions_dir(tmp), str(a["id"]) + ".jsonl");
        rows: list[dict[str, any]] = _read_lines(path);
        rows[len(rows) - 1]["timestamp"] = "";
        _write_lines(path, rows);
        assert prune_sessions(tmp, max_count=2) == 1;
        remaining: list[dict[str, any]] = list_sessions(tmp);
        assert len(remaining) == 2, str(len(remaining));
        kept_ids: set[str] = set(str(e["id"]) for e in remaining);
        assert str(b["id"]) in kept_ids and str(c["id"]) in kept_ids, str(kept_ids);
    } finally {
        _cleanup(tmp);
    }
}

def _ids_by_content(path: str) -> dict[str, str] {
    ids: dict[str, str] = {};
    for row in _message_rows(_read_lines(path)) {
        ids[str(row["message"].get("content", ""))] = str(row["id"]);
    }
    return ids;
}

def _contents(history: list[dict[str, any]]) -> list[str] {
    return [str(msg.get("content", "")) for msg in history];
}

test "diverging history branches durably and /tree, /branch navigate across resume" {
    tmp = _make_tmp();
    try {
        meta: dict[str, any] = save_session(tmp, _hist("one", "two"));
        sid: str = str(meta["id"]);
        save_session(tmp, _hist("one", "alt"), session_id=sid);
        assert _contents(load_session(tmp, sid)) == ["one", "reply: one", "alt", "reply: alt"];
        ids: dict[str, str] = _ids_by_content(str(meta["path"]));
        assert len(ids) == 6, str(ids);
        listing: str = session_tree_command(tmp, sid, "/tree", _hist("one", "alt"))["message"];
        assert ids["two"] in listing and ids["alt"] in listing, listing;
        assert ids["reply: alt"] + " assistant: reply: alt <- current" in listing, listing;

        moved: dict[str, any] = session_tree_command(tmp, sid, "/tree " + ids["two"], _hist("one", "alt"));
        assert moved["session_id"] == sid;
        assert moved["editor"] == "two", str(moved);
        assert _contents(moved["history"]) == ["sys prompt", "one", "reply: one"], str(moved);
        assert _contents(load_session(tmp, sid)) == ["one", "reply: one"];

        back: dict[str, any] = session_tree_command(tmp, sid, "/branch " + ids["two"][:5], moved["history"]);
        assert _contents(back["history"]) == ["sys prompt", "one", "reply: one", "two", "reply: two"], str(back);
        assert _contents(load_session(tmp, sid)) == ["one", "reply: one", "two", "reply: two"];
        tips: str = session_tree_command(tmp, sid, "/branch", back["history"])["message"];
        assert "* " + ids["reply: two"] in tips and ids["reply: alt"] in tips, tips;
        assert len(_message_rows(_read_lines(str(meta["path"])))) == 6;
    } finally {
        _cleanup(tmp);
    }
}

test "navigating to the first user entry empties context and new input starts a root" {
    tmp = _make_tmp();
    try {
        meta: dict[str, any] = save_session(tmp, _hist("one"));
        sid: str = str(meta["id"]);
        ids: dict[str, str] = _ids_by_content(str(meta["path"]));
        moved: dict[str, any] = session_tree_command(tmp, sid, "/tree " + ids["one"], _hist("one"));
        assert _contents(moved["history"]) == ["sys prompt"], str(moved);
        assert load_session(tmp, sid) == [];
        save_session(tmp, _hist("fresh"), session_id=sid);
        assert _contents(load_session(tmp, sid)) == ["fresh", "reply: fresh"];
        rows: list[dict[str, any]] = _message_rows(_read_lines(str(meta["path"])));
        roots: list[dict[str, any]] = [row for row in rows if row.get("parentId") is None];
        assert len(roots) == 2, str(rows);
    } finally {
        _cleanup(tmp);
    }
}

test "navigation refuses to split a tool call group" {
    tmp = _make_tmp();
    try {
        calls: list[dict[str, any]] = [
            {"id": "c1", "type": "function", "function": {"name": "read", "arguments": "{}"}},
            {"id": "c2", "type": "function", "function": {"name": "grep", "arguments": "{}"}},
        ];
        hist: list[dict[str, any]] = [
            {"role": "system", "content": "sys prompt"},
            {"role": "user", "content": "run"},
            {"role": "assistant", "content": "", "tool_calls": calls},
            {"role": "tool", "tool_call_id": "c1", "content": "r1"},
            {"role": "tool", "tool_call_id": "c2", "content": "r2"},
            {"role": "assistant", "content": "done"},
        ];
        meta: dict[str, any] = save_session(tmp, hist);
        sid: str = str(meta["id"]);
        ids: dict[str, str] = _ids_by_content(str(meta["path"]));
        split: dict[str, any] = session_tree_command(tmp, sid, "/tree " + ids["r1"], hist);
        assert "tool call group" in split["message"] and "history" not in split, str(split);
        call_row: dict[str, any] = session_tree_command(tmp, sid, "/fork " + ids[""], hist);
        assert "tool call group" in call_row["message"] and "session_id" not in call_row, str(call_row);
        assert "[tools: read, grep]" in session_tree_command(tmp, sid, "/tree", hist)["message"];
        whole: dict[str, any] = session_tree_command(tmp, sid, "/tree " + ids["r2"], hist);
        assert _contents(whole["history"]) == ["sys prompt", "run", "", "r1", "r2"], str(whole);
    } finally {
        _cleanup(tmp);
    }
}

test "invalid session ids, entry refs, and labels are rejected without writes" {
    tmp = _make_tmp();
    try {
        assert "No valid session" in session_tree_command(tmp, "../escape", "/tree", [])["message"];
        meta: dict[str, any] = save_session(tmp, _hist("one", "two"));
        sid: str = str(meta["id"]);
        hist: list[dict[str, any]] = _hist("one", "two");
        ids: dict[str, str] = _ids_by_content(str(meta["path"]));
        before: int = len(_read_lines(str(meta["path"])));
        assert "Unknown entry" in session_tree_command(tmp, sid, "/tree ../../etc", hist)["message"];
        assert "Unknown entry" in session_tree_command(tmp, sid, "/tree " + ids["one"][:3], hist)["message"];
        assert "Usage" in session_tree_command(tmp, sid, "/nope", hist)["message"];
        assert "Usage" in session_tree_command(tmp, sid, "/clone extra", hist)["message"];
        assert "look like an entry id" in session_tree_command(tmp, sid, "/label " + ids["one"] + " beef", hist)["message"];
        assert "has no label" in session_tree_command(tmp, sid, "/label " + ids["one"], hist)["message"];
        assert len(_read_lines(str(meta["path"]))) == before;

        assert "Labeled" in session_tree_command(tmp, sid, "/label " + ids["one"] + "  start   point ", hist)["message"];
        assert "already used" in session_tree_command(tmp, sid, "/label " + ids["two"] + " start point", hist)["message"];
        moved: dict[str, any] = session_tree_command(tmp, sid, "/tree start point", hist);
        assert moved["editor"] == "one", str(moved);
        assert "[start point]" in session_tree_command(tmp, sid, "/tree", moved["history"])["message"];
        assert "Cleared" in session_tree_command(tmp, sid, "/label " + ids["one"], moved["history"])["message"];
        assert "No labels" in session_tree_command(tmp, sid, "/label", moved["history"])["message"];
    } finally {
        _cleanup(tmp);
    }
}

test "fork copies the selected path with labels and clone copies every branch" {
    tmp = _make_tmp();
    try {
        meta: dict[str, any] = save_session(tmp, _hist("one", "two"), name="work");
        sid: str = str(meta["id"]);
        save_session(tmp, _hist("one", "alt"), session_id=sid);
        hist: list[dict[str, any]] = _hist("one", "alt");
        ids: dict[str, str] = _ids_by_content(str(meta["path"]));
        session_tree_command(tmp, sid, "/label " + ids["reply: one"] + " base", hist);

        forked: dict[str, any] = session_tree_command(tmp, sid, "/fork " + ids["two"], hist);
        new_sid: str = str(forked["session_id"]);
        assert new_sid != sid and is_valid_session_id(new_sid), str(forked);
        assert forked["editor"] == "two";
        assert _contents(forked["history"]) == ["sys prompt", "one", "reply: one"];
        rec: dict[str, any] | None = get_session_record(tmp, new_sid);
        assert rec is not None and rec["sessionName"] == "work", str(rec);
        assert _contents(rec["messages"]) == ["one", "reply: one"];
        fork_rows: list[dict[str, any]] = _read_lines(os.path.join(tmp, ".jackal", "sessions", new_sid + ".jsonl"));
        assert fork_rows[0]["parentSession"] == sid, str(fork_rows[0]);
        assert "[base]" in session_tree_command(tmp, new_sid, "/tree", forked["history"])["message"];
        assert _contents(load_session(tmp, sid)) == ["one", "reply: one", "alt", "reply: alt"];

        cloned: dict[str, any] = session_tree_command(tmp, sid, "/clone", hist);
        clone_sid: str = str(cloned["session_id"]);
        assert _contents(cloned["history"]) == ["sys prompt", "one", "reply: one", "alt", "reply: alt"];
        clone_rows: list[dict[str, any]] = _read_lines(os.path.join(tmp, ".jackal", "sessions", clone_sid + ".jsonl"));
        assert len(_message_rows(clone_rows)) == 6, str(clone_rows);

        active: dict[str, any] = session_tree_command(tmp, clone_sid, "/fork", cloned["history"]);
        assert active["session_id"] != clone_sid and "editor" not in active, str(active);
        assert _contents(active["history"]) == _contents(hist);
        active_rows: list[dict[str, any]] = _read_lines(os.path.join(tmp, ".jackal", "sessions", active["session_id"] + ".jsonl"));
        assert len(_message_rows(active_rows)) == 4, str(active_rows);
    } finally {
        _cleanup(tmp);
    }
}
