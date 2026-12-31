test "two sessions interleave without sharing history or accepting nested turns" {
    first = CodingSession();
    second = CodingSession();
    script = ScriptedReply(chunks=["ab", "cd"]);
    pieces: list[str] = [];
    def collect(kind: str, data: dict[str, any]) {
        pieces.append(str(data["content"]));
    }
    def interleave(kind: str, data: dict[str, any]) {
        assert first.busy and not second.busy;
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
    assert second.messages[-2]["content"] == "other" and not first.busy;
}
