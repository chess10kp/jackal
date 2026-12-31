import json;
import os;
import shutil;
import tempfile;


def _msg(role: str, text: str) -> dict[str, any] {
    return {"role": role, "content": text};
}

def _file(cwd: str, sid: str) -> str {
    return os.path.join(cwd, ".jackal", "sessions", sid + ".jsonl");
}

def _write(path: str, text: str) {
    os.makedirs(os.path.dirname(path), exist_ok=True);
    with open(path, "w", encoding="utf-8") as fh {
        fh.write(text);
    }
}

test "save then load round-trips through the project session file" {
    cwd: str = tempfile.mkdtemp(prefix="corestore-");
    try {
        store: ConversationStore = ConversationStore(cwd=cwd, sid="sess_1");
        assert store.load() == [];
        assert store.recover() == "";
        store.save([_msg("user", "hi"), _msg("assistant", "yo")]);
        assert store.path() == _file(cwd, "sess_1");
        parsed: dict[str, any] = read_session_file(_file(cwd, "sess_1"));
        assert parsed["header"]["id"] == "sess_1";
        assert parsed["header"]["leafId"] == entry_id_of(parsed["entries"][1]);
        loaded: list[dict[str, any]] = ConversationStore(cwd=cwd, sid="sess_1").load();
        assert [m["content"] for m in loaded] == ["hi", "yo"];
        assert os.listdir(os.path.join(cwd, ".jackal", "sessions")) == ["sess_1.jsonl"];
    } finally {
        shutil.rmtree(cwd, ignore_errors=True);
    }
}

test "invalid session ids are rejected before touching disk" {
    cwd: str = tempfile.mkdtemp(prefix="corestore-");
    try {
        for bad in ["../x", "sess_1/../../y", "", "sess_a"] {
            store: ConversationStore = ConversationStore(cwd=cwd, sid=bad);
            raised: bool = False;
            try {
                store.save([_msg("user", "x")]);
            } except ValueError {
                raised = True;
            }
            assert raised;
        }
        assert not os.path.exists(os.path.join(cwd, ".jackal"));
    } finally {
        shutil.rmtree(cwd, ignore_errors=True);
    }
}

test "repeated saves append only new messages" {
    cwd: str = tempfile.mkdtemp(prefix="corestore-");
    try {
        store: ConversationStore = ConversationStore(cwd=cwd, sid="sess_2");
        convo: list[dict[str, any]] = [_msg("user", "a")];
        store.save(convo);
        convo.append(_msg("assistant", "b"));
        store.save(convo);
        store.save(convo);
        entries: list[dict[str, any]] = read_session_file(store.path())["entries"];
        assert len(entries) == 2;
        assert entries[1]["parentId"] == entry_id_of(entries[0]);
    } finally {
        shutil.rmtree(cwd, ignore_errors=True);
    }
}

test "explicit leafId selects the branch and divergence forks from it" {
    cwd: str = tempfile.mkdtemp(prefix="corestore-");
    try {
        first: dict[str, any] = make_message_entry(_msg("user", "q"), "");
        kept: dict[str, any] = make_message_entry(_msg("assistant", "kept"), entry_id_of(first));
        other: dict[str, any] = make_message_entry(_msg("assistant", "other"), entry_id_of(first));
        header: dict[str, any] = make_header("sess_3", cwd);
        header["leafId"] = entry_id_of(kept);
        _write(_file(cwd, "sess_3"), encode_session_text(header, [first, kept, other]));
        store: ConversationStore = ConversationStore(cwd=cwd, sid="sess_3");
        resumed: list[dict[str, any]] = store.load();
        assert [m["content"] for m in resumed] == ["q", "kept"];
        store.save(resumed);
        assert read_session_file(store.path())["header"]["leafId"] == entry_id_of(kept);
        store.save([resumed[0], _msg("assistant", "new")]);
        parsed: dict[str, any] = read_session_file(store.path());
        assert len(parsed["entries"]) == 4;
        assert parsed["entries"][3]["parentId"] == entry_id_of(first);
        assert parsed["header"]["leafId"] == entry_id_of(parsed["entries"][3]);
        assert [m["content"] for m in store.load()] == ["q", "new"];
    } finally {
        shutil.rmtree(cwd, ignore_errors=True);
    }
}

test "invalid existing transcripts are never overwritten" {
    cwd: str = tempfile.mkdtemp(prefix="corestore-");
    try {
        first: dict[str, any] = make_message_entry(_msg("user", "q"), "");
        dangling: dict[str, any] = make_header("sess_4", cwd);
        dangling["leafId"] = "missing";
        bodies: list[str] = [
            "not json\n",
            encode_session_text(make_header("sess_9", cwd), [first]),
            json.dumps(first) + "\n",
            encode_session_text(dangling, [first]),
        ];
        for body in bodies {
            _write(_file(cwd, "sess_4"), body);
            store: ConversationStore = ConversationStore(cwd=cwd, sid="sess_4");
            for action in ["load", "save", "checkpoint"] {
                raised: bool = False;
                try {
                    if action == "load" {
                        store.load();
                    } elif action == "save" {
                        store.save([_msg("user", "x")]);
                    } else {
                        store.checkpoint("p");
                    }
                } except ValueError {
                    raised = True;
                }
                assert raised;
            }
            with open(_file(cwd, "sess_4"), "r", encoding="utf-8") as fh {
                assert fh.read() == body;
            }
            assert sorted(os.listdir(os.path.dirname(store.path()))) == ["sess_4.jsonl"];
        }
    } finally {
        shutil.rmtree(cwd, ignore_errors=True);
    }
}

test "interrupted and failed assistant messages are retained" {
    cwd: str = tempfile.mkdtemp(prefix="corestore-");
    try {
        store: ConversationStore = ConversationStore(cwd=cwd, sid="sess_5");
        cut: dict[str, any] = {"role": "assistant", "content": "par", "stopReason": "interrupted"};
        bad: dict[str, any] = {"role": "assistant", "content": "", "stopReason": "failed"};
        store.save([_msg("user", "go"), cut, _msg("user", "again"), bad]);
        loaded: list[dict[str, any]] = ConversationStore(cwd=cwd, sid="sess_5").load();
        assert [m.get("stopReason", "") for m in loaded] == ["", "interrupted", "", "failed"];
    } finally {
        shutil.rmtree(cwd, ignore_errors=True);
    }
}

test "checkpoint recovers partial text until save clears it" {
    cwd: str = tempfile.mkdtemp(prefix="corestore-");
    try {
        store: ConversationStore = ConversationStore(cwd=cwd, sid="sess_6");
        store.save([_msg("user", "go")]);
        store.checkpoint("partial ans");
        assert ConversationStore(cwd=cwd, sid="sess_6").recover() == "partial ans";
        store.save([_msg("user", "go"), _msg("assistant", "full")]);
        assert store.recover() == "";
        assert not os.path.exists(store.partial_path());
    } finally {
        shutil.rmtree(cwd, ignore_errors=True);
    }
}

test "partial recorded on an older leaf is discarded as stale" {
    cwd: str = tempfile.mkdtemp(prefix="corestore-");
    try {
        store: ConversationStore = ConversationStore(cwd=cwd, sid="sess_7");
        store.save([_msg("user", "go")]);
        store.checkpoint("stale");
        side: str = store.partial_path();
        with open(side, "r", encoding="utf-8") as fh {
            saved: str = fh.read();
        }
        store.save([_msg("user", "go"), _msg("assistant", "done")]);
        _write(side, saved);
        assert store.recover() == "";
        assert not os.path.exists(side);
    } finally {
        shutil.rmtree(cwd, ignore_errors=True);
    }
}

test "stores for different sessions are isolated" {
    cwd: str = tempfile.mkdtemp(prefix="corestore-");
    try {
        one: ConversationStore = ConversationStore(cwd=cwd, sid="sess_10");
        two: ConversationStore = ConversationStore(cwd=cwd, sid="sess_11");
        one.save([_msg("user", "only a")]);
        one.checkpoint("pa");
        assert two.load() == [];
        assert two.recover() == "";
        assert one.recover() == "pa";
    } finally {
        shutil.rmtree(cwd, ignore_errors=True);
    }
}
