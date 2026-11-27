test "format_turn prefixes the first user line with a gutter" {
    out = format_turn("user", "hello\nworld");
    assert out == "› hello\n  world", str(out);
    assert format_turn("user", "one line") == "› one line";
}

test "format_turn leaves assistant text unadorned" {
    assert format_turn("assistant", "hello\nworld") == "hello\nworld";
}

test "format_turn passes tool blocks through without a header" {
    out = format_turn("tool", "⏺ read\n    path /tmp/a");
    assert out == "⏺ read\n    path /tmp/a", str(out);
}

test "format_tool_call lists args on separate lines" {
    out = format_tool_call("read", {"path": "/tmp/a.txt"});
    assert out == "⏺ read\n    path /tmp/a.txt", str(out);
    assert format_tool_call("pwd", {}) == "⏺ pwd";
}

test "format_tool_result wraps preview with a result arrow" {
    out = format_tool_result("line one\nline two");
    assert out == "  ↳ line one\n    line two", str(out);
    assert format_tool_result("(no output)") == "  ↳ (empty)";
}
