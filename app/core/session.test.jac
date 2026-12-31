import tempfile;
import shutil;

test "two sessions interleave without sharing history or accepting nested turns" {
    first = CodingSession();
    second = CodingSession();
    script = ScriptedReply(chunks=["ab", "cd"]);
    pieces: list[str] = [];
    def collect(kind: str, data: dict[str, any]) {
        pieces.append(str(data["content"]));
    }
    def interleave(kind: str, data: dict[str, any]) {
        assert first.active is not None and second.active is None;
        if not pieces {
            assert second.prompt("other", script as Transport, collect) == "abcd";
        }
        try {
            first.prompt("nested", script as Transport, collect);
            assert False, "accepted nested turn";
        } except ValueError {}
    }
    assert first.prompt("start", script as Transport, interleave) == "abcd";
    assert pieces == ["ab", "cd"];
    assert first.messages[-2]["content"] == "start" and len(first.messages) == 3;
    assert second.messages[-2]["content"] == "other" and first.active is None;
}

obj RetryReply(Transport) {
    has attempts: int = 0;
    override def stream(
        messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
    ) -> Iterator[dict[str, any]] {
        self.attempts += 1;
        if self.attempts == 1 {
            yield {"content": "discard"};
            yield {"error": "503"};
        } else {
            yield {"content": "kept"};
        }
    }
}

test "a retry replaces provisional text and can be interrupted before reissuing" {
    s = CodingSession();
    kinds: list[str] = [];
    def collect(kind: str, data: dict[str, any]) {
        kinds.append(kind);
    }
    assert s.prompt("go", RetryReply() as Transport, collect) == "kept";
    assert kinds == ["chunk", "retry", "chunk"];
    assert s.messages[-1]["content"] == "kept" and len(s.messages) == 3;
    provider = RetryReply();
    def abort_retry(kind: str, data: dict[str, any]) {
        if kind == "retry" { s.cancel(); }
    }
    s.prompt("again", provider as Transport, abort_retry);
    assert provider.attempts == 1 and s.status == "interrupted";
    assert s.messages[-1]["content"] == "again";
}

test "cancellation preserves only delivered text and excludes late chunks" {
    s = CodingSession();
    def stop(kind: str, data: dict[str, any]) {
        if kind == "chunk" { s.cancel(); }
    }
    s.prompt("go", ScriptedReply(chunks=["first", "late"]) as Transport, stop);
    assert s.messages[-1]["stopReason"] == "interrupted";
    assert s.messages[-1]["content"] == "first";
    assert s.active is None;
}

test "recovered and exhausted attempts remain visible without replay" {
    cwd = tempfile.mkdtemp();
    try {
        store = ConversationStore(cwd=cwd, sid="sess_84");
        store.save([{"role": "user", "content": "original"}]);
        store.checkpoint("partial");
        s = CodingSession(retries=0);
        s.restore(store);
        assert s.active is None and s.messages[-1]["stopReason"] == "interrupted";
        assert store.recover() == "";
        def observe(kind: str, data: dict[str, any]) {
            if kind == "chunk" {
                assert store.recover() == "discard";
            }
        }
        s.prompt("next", RetryReply() as Transport, observe);
        saved = store.load();
        assert saved[-1]["stopReason"] == "failed" and saved[-1]["content"] == "discard";
        assert saved[1]["content"] == "partial" and saved[1]["stopReason"] == "interrupted";
    } finally {
        shutil.rmtree(cwd);
    }
}
