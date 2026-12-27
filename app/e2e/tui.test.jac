test "tui boots, streams a reply, and quits cleanly on ctrl+d" {
    sb = make_sandbox();
    tui: TuiSession | None = None;
    try {
        sb.script([{"text": "hello from the tui mock"}]);
        tui = spawn_tui(sb);
        tui.type_text("hi there");
        tui.wait_for("hi there", 10.0);
        tui.press("enter");
        tui.wait_for("hello from the tui mock", 60.0);
        assert sb.calls()[0]["last"]["content"] == "hi there";
        tui.press("ctrl+d");
        code = tui.wait_exit(30.0);
        assert code == 0, "exit " + str(code) + "\n" + tui.screen_text();
        raw = tui.raw_output();
        assert "\x1b[?1049l" in raw;
        assert "\x1b[?25h" in raw;
    } finally {
        if tui is not None {
            tui.close();
        }
        sb.cleanup();
    }
}

test "tui runs tools without an approval modal" {
    sb = make_sandbox();
    tui: TuiSession | None = None;
    try {
        sb.script([
            {
                "text": "",
                "tool_calls": [{"name": "write_file", "args": {"path": "t.txt", "content": "tui"}}],
            },
            {"text": "file written"},
        ]);
        tui = spawn_tui(sb);
        tui.type_text("make t.txt");
        tui.press("enter");
        tui.wait_for("file written", 60.0);
        assert sb.read("t.txt") == "tui";
        assert "TOOL APPROVAL" not in tui.screen_text();
    } finally {
        if tui is not None {
            tui.close();
        }
        sb.cleanup();
    }
}

test "tui slash commands render and there is no mode switch" {
    sb = make_sandbox();
    tui: TuiSession | None = None;
    try {
        tui = spawn_tui(sb);
        tui.type_text("/help");
        tui.press("enter");
        tui.wait_for("/compact", 20.0);
        tui.press("shift+tab");
        tui.type_text("/mode plan");
        tui.press("enter");
        tui.wait_for("unknown command", 10.0);
        assert sb.calls() == [];
    } finally {
        if tui is not None {
            tui.close();
        }
        sb.cleanup();
    }
}

test "tui streams a 20 KB answer without stalling" {
    sb = make_sandbox();
    tui: TuiSession | None = None;
    try {
        tail = "TAIL-MARKER-9x4";
        body = "stream word " * 1600 + "\n" + tail;
        sb.script([{"text": body}]);
        tui = spawn_tui(sb);
        tui.type_text("long answer please");
        tui.press("enter");
        tui.wait_for(tail, 90.0);
        tui.press("ctrl+d");
        code = tui.wait_exit(30.0);
        assert code == 0, "exit " + str(code) + "\n" + tui.screen_text();
    } finally {
        if tui is not None {
            tui.close();
        }
        sb.cleanup();
    }
}

test "tui previews long tool results at six lines with a more-lines footer" {
    lines: list[str] = [];
    for i in range(1, 11) {
        lines.append(f"fixture line {i}");
    }
    sb = make_sandbox(files={"big.txt": "\n".join(lines) + "\n"});
    tui: TuiSession | None = None;
    try {
        sb.script([
            {"text": "", "tool_calls": [{"name": "read_file", "args": {"path": "big.txt"}}]},
            {"text": "done reading"},
        ]);
        tui = spawn_tui(sb);
        tui.type_text("read big.txt");
        tui.press("enter");
        tui.wait_for("…  +4 lines", 60.0);
        tui.wait_for("done reading", 60.0);
        tui.wait_for("fixture line 1", 10.0);
        screen = tui.screen_text();
        assert "fixture line 7" not in screen, str(screen);
        calls = sb.calls();
        assert len(calls) >= 2, str(calls)[:2000];
        assert "fixture line 7" in calls[1]["last"]["content"], str(calls[1])[:2000];
        tui.press("ctrl+d");
        code = tui.wait_exit(30.0);
        assert code == 0, "exit " + str(code) + "\n" + tui.screen_text();
    } finally {
        if tui is not None {
            tui.close();
        }
        sb.cleanup();
    }
}

test "tui mcp window opens, closes, and restart feedback flows" {
    sb = make_sandbox();
    tui: TuiSession | None = None;
    try {
        tui = spawn_tui(sb);
        tui.type_text("/mcp");
        tui.press("enter");
        tui.wait_for("MCP STATUS", 20.0);
        tui.wait_for("no mcp servers configured", 10.0);
        tui.press("esc");
        tui.wait_gone("MCP STATUS", 20.0);
        tui.wait_gone("no mcp servers configured", 10.0);
        tui.type_text("/mcp restart ghost");
        tui.press("enter");
        tui.wait_for("unknown mcp server: ghost", 20.0);
        tui.press("ctrl+d");
        code = tui.wait_exit(30.0);
        assert code == 0, "exit " + str(code) + "\n" + tui.screen_text();
    } finally {
        if tui is not None {
            tui.close();
        }
        sb.cleanup();
    }
}

test "tui login api-key input accepts a bracketed paste" {
    sb = make_sandbox();
    tui: TuiSession | None = None;
    try {
        with open(os.path.join(sb.pi_agent_dir, "auth.json"), "w") as target {
            target.write('{"deepseek":{"type":"api_key","key":"sk-from-pi"}}');
        }
        tui = spawn_tui(sb);
        tui.type_text("/login");
        tui.press("enter");
        tui.wait_for("LOGIN", 30.0);
        tui.type_text("deepseek");
        tui.press("enter");
        tui.wait_for("paste API key", 15.0);
        key: str = "sk-e2e-paste-1234567890";
        tui.send("\x1b[200~" + key + "\x1b[201~");
        tui.wait_for("*" * len(key), 10.0);
        tui.press("enter");
        tui.wait_for("logged in to deepseek", 15.0);
        auth_path: str = os.path.join(sb.agent_dir, "auth.json");
        fh: any = open(auth_path, "r", encoding="utf-8");
        stored: str = fh.read();
        fh.close();
        assert key in stored, str(stored);
        assert "sk-from-pi" not in stored, "pi's credential is not imported";
        tui.type_text("/login openrouter");
        tui.press("enter");
        tui.wait_for("paste API key", 15.0);
    } finally {
        if tui is not None {
            tui.close();
        }
        sb.cleanup();
    }
}

test "Claude login masks a pasted callback and cancels without storing it" {
    sb = make_sandbox();
    tui: TuiSession | None = None;
    try {
        tui = spawn_tui(sb, env_extra={"BROWSER": "/bin/true"});
        tui.type_text("/login anthropic");
        tui.press("enter");
        tui.wait_for("paste redirect URL or code", 20.0);
        tui.send("\x1b[200~fixture#state\x1b[201~");
        tui.wait_for("*************", 10.0);
        tui.press("esc");
        tui.wait_for("login cancelled", 20.0);
        assert not os.path.exists(os.path.join(sb.agent_dir, "auth.json"));
        assert sb.calls() == [];
    } finally {
        if tui is not None {
            tui.close();
        }
        sb.cleanup();
    }
}

test "tui picker is owned by the window stack and closes cleanly" {
    sb = make_sandbox();
    tui: TuiSession | None = None;
    try {
        tui = spawn_tui(sb);
        tui.type_text("/login");
        tui.press("enter");
        tui.wait_for("LOGIN", 30.0);
        tui.press("esc");
        tui.wait_gone("LOGIN", 20.0);
        tui.type_text("/help");
        tui.press("enter");
        tui.wait_for("/compact", 20.0);
    } finally {
        if tui is not None {
            tui.close();
        }
        sb.cleanup();
    }
}

test "ChatGPT login picker exposes saved registrations and cancels without a model call" {
    sb = make_sandbox();
    tui: TuiSession | None = None;
    try {
        with open(os.path.join(sb.agent_dir, "openai-accounts.json"), "w") as target {
            target.write(
                '{"accounts":{"oaiapp_saved:subject":{"client_id":"oaiapp_saved","subject":"subject","email":"person@example.invalid"}},"active":"oaiapp_saved:subject"}',
            );
        }
        tui = spawn_tui(sb);
        tui.type_text("/login");
        tui.press("enter");
        tui.wait_for("Continue with ChatGPT", 20.0);
        tui.press("esc");
        tui.wait_for("login cancelled", 20.0);
        tui.type_text("/login openai");
        tui.press("enter");
        tui.wait_for("person@example.invalid", 20.0);
        tui.wait_for("another ChatGPT", 20.0);
        tui.press("esc");
        assert sb.calls() == [], "account selection does not invoke a model";
    } finally {
        if tui is not None {
            tui.close();
        }
        sb.cleanup();
    }
}
