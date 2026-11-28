import json;
import os;
import shutil;
import tempfile;

import from .session_entries {
    branch_entries,
    build_context,
    encode_project_path,
    entry_id_of,
    labels_map,
    leaf_id_of,
    make_compaction_entry,
    make_custom_entry,
    make_custom_message_entry,
    make_header,
    make_label_entry,
    make_message_entry,
    make_model_change_entry,
    make_session_info_entry,
    make_thinking_level_entry,
    messages_of,
    model_of,
    parse_session_text,
    read_session_file,
    session_name_of,
    session_path_for,
    thinking_level_of,
    tree_of,
    write_session_file,
    append_session_entry,
}

def _chain(turns: int) -> dict[str, any] {
    parent: str = "";
    entries: list[dict[str, any]] = [];
    ids: list[str] = [];
    for i in range(turns) {
        user_row: dict[str, any] = make_message_entry(
            {"role": "user", "content": "q" + str(i)}, parent
        );
        entries.append(user_row);
        ids.append(entry_id_of(user_row));
        parent = entry_id_of(user_row);
        bot_row: dict[str, any] = make_message_entry(
            {"role": "assistant", "content": "a" + str(i)}, parent
        );
        entries.append(bot_row);
        ids.append(entry_id_of(bot_row));
        parent = entry_id_of(bot_row);
    }
    return {"entries": entries, "ids": ids, "leaf": parent};
}

test "entries round-trip through Pi's JSONL layout" {
    base: str = tempfile.mkdtemp(prefix="sessfmt-");
    try {
        header: dict[str, any] = make_header("sess_1", "/project");
        chain: dict[str, any] = _chain(2);
        path: str = os.path.join(base, "s.jsonl");
        assert write_session_file(path, header, chain["entries"]) is True;
        loaded: dict[str, any] = read_session_file(path);
        assert loaded["errors"] == 0, str(loaded);
        assert str(loaded["header"]["version"]) == "3", str(loaded["header"]);
        assert str(loaded["header"]["cwd"]) == "/project", str(loaded["header"]);
        entries: list[dict[str, any]] = loaded["entries"];
        assert len(entries) == 4, str(len(entries));
        assert str(entries[0]["message"]["role"]) == "user", str(entries[0]);
        assert entries[0]["parentId"] is None, str(entries[0]);
        assert str(entries[1]["parentId"]) == entry_id_of(entries[0]), str(entries[1]);
        msgs: list[dict[str, any]] = messages_of(entries);
        assert len(msgs) == 4, str(msgs);
        assert str(msgs[3]["content"]) == "a1", str(msgs[3]);
        assert append_session_entry(path, make_session_info_entry("named", leaf_id_of(entries))) is True;
        reloaded: dict[str, any] = read_session_file(path);
        assert session_name_of(reloaded["entries"]) == "named";
    } finally {
        shutil.rmtree(base, ignore_errors=True);
    }
}

test "branch_entries walks parentId from the leaf" {
    chain: dict[str, any] = _chain(3);
    entries: list[dict[str, any]] = chain["entries"];
    leaf: str = str(chain["leaf"]);
    path: list[dict[str, any]] = branch_entries(entries, leaf);
    assert len(path) == 6, str(len(path));
    assert entry_id_of(path[0]) == chain["ids"][0], str(path[0]);
    assert entry_id_of(path[5]) == leaf, str(path[5]);
    branch: dict[str, any] = make_message_entry({"role": "user", "content": "alt"}, chain["ids"][0]);
    branched: list[dict[str, any]] = entries + [branch];
    alt_path: list[dict[str, any]] = branch_entries(branched, entry_id_of(branch));
    assert len(alt_path) == 2, str(len(alt_path));
    assert str(alt_path[1]["message"]["content"]) == "alt", str(alt_path[1]);
}

test "compaction keeps firstKeptEntryId..leaf and replaces the rest with its summary" {
    chain: dict[str, any] = _chain(3);
    entries: list[dict[str, any]] = [{"type": "message", "id": "sys00001", "parentId": None, "timestamp": "t", "message": {"role": "system", "content": "SYS"}}];
    entries.extend(chain["entries"]);
    kept_id: str = str(chain["ids"][2]);
    comp: dict[str, any] = make_compaction_entry("SUMMARY", kept_id, 1234, str(chain["leaf"]));
    entries.append(comp);
    ctx: dict[str, any] = build_context(entries);
    msgs: list[dict[str, any]] = ctx["messages"];
    assert str(msgs[0]["content"]) == "SUMMARY", str(msgs[0]);
    assert str(msgs[1]["content"]) == "q1", str(msgs[1]);
    assert len(msgs) == 5, str(len(msgs));
    for m in msgs {
        assert str(m.get("role", "")) != "system", str(m);
    }
}

test "labels, model, thinking level and session name take the latest value" {
    chain: dict[str, any] = _chain(1);
    target: str = str(chain["ids"][0]);
    entries: list[dict[str, any]] = list(chain["entries"]);
    entries.append(make_label_entry(target, "checkpoint-1", str(chain["leaf"])));
    entries.append(make_label_entry(target, "", entry_id_of(entries[-1])));
    assert labels_map(entries) == {}, str(labels_map(entries));
    entries.append(make_label_entry(target, "final", entry_id_of(entries[-1])));
    entries.append(make_model_change_entry("openai", "gpt-4o", entry_id_of(entries[-1])));
    entries.append(make_model_change_entry("anthropic", "claude-x", entry_id_of(entries[-1])));
    entries.append(make_thinking_level_entry("low", entry_id_of(entries[-1])));
    entries.append(make_thinking_level_entry("high", entry_id_of(entries[-1])));
    entries.append(make_session_info_entry("first", entry_id_of(entries[-1])));
    entries.append(make_session_info_entry("second", entry_id_of(entries[-1])));
    labels: dict[str, str] = labels_map(entries);
    assert labels.get(target) == "final", str(labels);
    assert model_of(entries) == "claude-x", model_of(entries);
    assert thinking_level_of(entries) == "high", thinking_level_of(entries);
    assert session_name_of(entries) == "second", session_name_of(entries);
}

test "custom entries stay out of context, custom messages join it" {
    chain: dict[str, any] = _chain(1);
    leaf: str = str(chain["leaf"]);
    entries: list[dict[str, any]] = list(chain["entries"]);
    entries.append(make_custom_entry("my-ext", {"count": 2}, leaf));
    entries.append(
        make_custom_message_entry("my-ext", "injected", True, entry_id_of(entries[-1]))
    );
    entries.append(make_label_entry(leaf, "mark", entry_id_of(entries[-1])));
    msgs: list[dict[str, any]] = messages_of(entries);
    assert len(msgs) == 3, str(len(msgs));
    assert str(msgs[2]["content"]) == "injected", str(msgs[2]);
    tree: dict[str, any] = tree_of(entries);
    assert len(tree["roots"]) == 1, str(tree);
    assert str(tree["roots"][0]) == str(chain["ids"][0]), str(tree);
    assert len(tree["children"].get(leaf, [])) == 1, str(tree["children"]);
    assert len(entries) == 5, str(len(entries));
}

test "parse tolerates corrupt lines and counts them" {
    good: dict[str, any] = make_header("sess_2", "/x");
    row: dict[str, any] = make_message_entry({"role": "user", "content": "hi"}, "");
    text: str = json.dumps(good) + "\n{not json\n" + json.dumps(row) + "\n\n";
    parsed: dict[str, any] = parse_session_text(text);
    assert parsed["errors"] == 1, str(parsed);
    assert len(parsed["entries"]) == 1, str(parsed);
    assert str(parsed["header"]["id"]) == "sess_2", str(parsed["header"]);
}

test "session paths use Pi's project encoding" {
    assert encode_project_path("/data/home/repos/jackal") == "--data-home-repos-jackal--";
    path: str = session_path_for("/agent", "/data/home/repos/jackal", "sess_9", 1733234400000);
    assert "/agent/sessions/--data-home-repos-jackal--/" in path, path;
    assert path.endswith("_sess_9.jsonl"), path;
    assert "2024-12-03T14-00-00" in path, path;
}
