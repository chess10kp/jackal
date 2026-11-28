test "repl runs a turn and slash commands then exits" {
    sb = make_sandbox();
    try {
        sb.script([{"text": "repl answer"}]);
        r = run_jackal(sb, [], stdin_text="hello\n/connect\n/sessions\n/exit\n");
        assert r.code == 0, str(sb.explain(r));
        assert "repl answer" in r.stdout, str(sb.explain(r));
        assert "pi configuration" in r.stdout or "pi credentials" in r.stdout, str(sb.explain(r));
        assert "saved sessions:" in r.stdout, str(sb.explain(r));
        assert "bye." in r.stdout, str(sb.explain(r));
    } finally {
        sb.cleanup();
    }
}

test "repl runs tools without an approval prompt" {
    sb = make_sandbox();
    try {
        sb.script([
            {
                "text": "",
                "tool_calls": [{"name": "write_file", "args": {"path": "y.txt", "content": "yes"}}],
            },
            {"text": "ok"},
        ]);
        r = run_jackal(sb, [], stdin_text="write y\n/exit\n");
        assert r.code == 0, str(sb.explain(r));
        assert sb.read("y.txt") == "yes", str(sb.explain(r));
    } finally {
        sb.cleanup();
    }
}

test "help and version flags" {
    sb = make_sandbox();
    try {
        h = run_jackal(sb, ["--help"]);
        assert h.code == 0 and "usage: jackal" in h.stdout, str(sb.explain(h));
        v = run_jackal(sb, ["--version"]);
        assert v.code == 0 and v.stdout.startswith("jackal "), str(sb.explain(v));
    } finally {
        sb.cleanup();
    }
}
