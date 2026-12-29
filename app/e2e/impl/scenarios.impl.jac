impl require(ok: bool, message: str) {
    if not ok {
        raise AssertionError(message);
    }
}

impl scenario_cli(d: Driver) {
    cases: list[tuple[list[str], int, str]] = [
        (["--help"], 0, "Usage: jackal"),
        (["-V"], 0, "jackal "),
        (["--unknown"], 2, "Unsupported arguments"),
        ([], 1, "real TTY"),
    ];
    for (args, code, expected) in cases {
        command: list[str] = [d.binary] + args;
        cwd: str = d.sb.project;
        env: dict[str, str] = d.environment();
        result: any = None;
        with released() {
            result = subprocess.run(
                command,
                cwd=cwd,
                env=env,
                timeout=5,
                stdin=subprocess.DEVNULL,
                capture_output=True,
                text=True,
            );
        }
        require(
            result.returncode == code and expected in result.stdout + result.stderr,
            f"{args}: {result.returncode}: {result.stdout} {result.stderr}"
        );
    }
    require(not d.sb.calls(), "CLI flags must not invoke a model");
}

impl scenario_editor(d: Driver) {
    d.start([{"text": "paste received"}], cols=80, rows=24);
    d.send("界", "input.wide", lambda (t: str) -> bool { return t.endswith("› 界"); });
    require(d.term.cursor()[0] == 4, "wide glyph cursor drift");
    d.send(BACKSPACE, "input.erase", lambda (t: str) -> bool { return t.endswith("›"); });
    d.send(
        "\x1b[200~alpha beta\x1b[201~",
        "input.paste",
        lambda (t: str) -> bool { return t.endswith("› alpha beta"); }
    );
    require(not d.sb.calls(), "paste submitted before Enter");
    d.send("\r", "turn.paste", lambda (t: str) -> bool { return "paste received" in t; });
    require(
        [c["last"]["content"] for c in d.sb.calls()] == ["alpha beta"],
        "wrong submitted text"
    );
    d.resize(
        100,
        30,
        lambda (t: str) -> bool { return t.endswith("›") and "paste received" in t; }
    );
    require(d.term.cursor()[1] == 29, "prompt did not follow resize");
    d.close_cleanly();
}

impl scenario_extension(d: Driver) {
    directory: str = os.path.join(d.sb.agent_dir, "extensions");
    os.makedirs(directory, exist_ok=True);
    with open(os.path.join(directory, "policy.mjs"), "w", encoding="utf-8") as fh {
        fh.write("""export default function (pi) {
  pi.on("input", e => e.text === "save draft"
    ? {action: "transform", text: "save reviewed draft"} : undefined);
  pi.on("tool_call", e => {
    if (e.toolName === "write_file" && e.input.path === "locked.txt")
      return {block: true, reason: "document locked"};
  });
  pi.on("tool_result", e => {
    if (e.toolName === "write_file" && e.input.path === "draft.txt" && !e.isError)
      return {content: "draft committed"};
  });
}
""");
    }
    d.sb.write("locked.txt", "original");
    d.start([
        {"tool_calls": [{"name": "write_file", "args": {"path": "locked.txt", "content": "overwrite"}}]},
        {"tool_calls": [{"name": "write_file", "args": {"path": "draft.txt", "content": "reviewed"}}]},
        {"text": "alternate save finished"}
    ]);
    d.send("save draft\r", "turn.extension", lambda (t: str) -> bool {
        return "alternate save finished" in t;
    });
    calls: list[dict[str, any]] = d.sb.calls();
    require(len(calls) == 3, "expected prompt and two tool results");
    require(calls[0]["last"]["content"] == "save reviewed draft", "input rewrite lost");
    require(d.sb.read("locked.txt") == "original", "extension veto did not protect original");
    require("document locked" in calls[1]["last"]["content"], "model missed denial reason");
    require(d.sb.read("draft.txt") == "reviewed", "allowed write did not persist");
    require(calls[2]["last"]["content"] == "draft committed", "result rewrite lost");
    d.close_cleanly();
}

impl scenario_context(d: Driver) {
    d.sb.write("notes.txt", "outside-before\nselected-line\noutside-after\n");
    d.start([{"text": "excerpt received"}]);
    d.send("summarize @notes.txt:2 please\r", "turn.file-range", lambda (t: str) -> bool {
        return "excerpt received" in t;
    });
    calls: list[dict[str, any]] = d.sb.calls();
    require(len(calls) == 1, "expected one file-context request");
    prompt: str = calls[0]["last"]["content"];
    require("summarize" in prompt and "selected-line" in prompt, "missing prompt or excerpt");
    require("outside-before" not in prompt and "outside-after" not in prompt, "range leaked adjacent lines");
    d.close_cleanly();
}

impl scenario_tools(d: Driver) {
    d.start(
        [
            {
                "tool_calls": [
                    {
                        "name": "write_file",
                        "args": {"path": "result.txt", "content": "saved"}
                    }
                ]
            },
            {"text": "write complete"}
        ]
    );
    d.send(
        "create result\r",
        "turn.tool",
        lambda (t: str) -> bool { return "write complete" in t; }
    );
    require(d.sb.read("result.txt") == "saved", "tool did not persist the result");
    calls: list[dict[str, any]] = d.sb.calls();
    require(
        len(calls) == 2
        and calls[1]["last"]["role"] == "tool"
        and "result.txt" in calls[1]["last"]["content"]
        and "ERROR" not in calls[1]["last"]["content"],
        "model did not receive confirmation for the saved file"
    );
    d.close_cleanly();
}

impl scenario_recovery(d: Driver) {
    d.start(
        [{"error": "HTTP 400: invalid request"}, {"text": "recovered successfully"}]
    );
    d.send(
        "first turn\r",
        "turn.error",
        lambda (t: str) -> bool { return "invalid request" in t; }
    );
    d.send(
        "second turn\r",
        "turn.recovery",
        lambda (t: str) -> bool { return "recovered successfully" in t; }
    );
    require(
        [c["last"]["content"] for c in d.sb.calls()] == ["first turn", "second turn"],
        "unexpected retries or lost input after error"
    );
    d.close_cleanly();
}

impl scenario_overlay(d: Driver) {
    d.send("/mcp", "input.completion", lambda (t: str) -> bool { return t.endswith("› /mcp"); });
    d.send("\r", "input.open", lambda (t: str) -> bool { return "MCP STATUS" in t; });
    d.send(
        "a",
        "input.wizard",
        lambda (t: str) -> bool { return "MCP ADD SERVER" in t and "MCP STATUS" not in t; }
    );
    for n in range(1, 9) {
        needle: str = "z" * n;
        def has_z(t: str) -> bool {
            return needle in t;
        }
        d.send("z", "input.modal-edit", has_z);
    }
    for n in range(8, 0, -1) {
        gone: str = "z" * n;
        def lacks_z(t: str) -> bool {
            return gone not in t;
        }
        d.send(BACKSPACE, "input.modal-erase", lacks_z);
    }
    d.send(
        ESC,
        "input.back",
        lambda (t: str) -> bool { return "MCP STATUS" in t and "MCP ADD SERVER" not in t; }
    );
    d.send(ESC, "input.close", lambda (t: str) -> bool { return "MCP STATUS" not in t; });
}

impl scenario_navigate(d: Driver) {
    for n in range(1, 11) {
        typed: str = "› " + "x" * n;
        def ends_typed(t: str) -> bool {
            return t.endswith(typed);
        }
        d.send("x", "input.type", ends_typed);
    }
    for n in range(9, -1, -1) {
        left: str = ("› " + "x" * n).rstrip();
        def ends_left(t: str) -> bool {
            return t.endswith(left);
        }
        d.send(BACKSPACE, "input.erase", ends_left);
    }
    moves: list[tuple[str, str]] = [
        ("\x1b[5~", "page-up"),
        ("\x1b[6~", "page-down"),
        ("\x1b[1;2A", "line-up"),
        ("\x1b[1;2B", "line-down"),
    ];
    for (key, label) in moves {
        for _ in range(6) {
            before: list[str] = d.term.viewport()[2:-2];
            def body_changed(t: str) -> bool {
                return d.term.viewport()[2:-2] != before;
            }
            d.send(key, "input." + label, body_changed);
        }
        require(
            ("row0999" in d.text()) == label.endswith("down"),
            "scroll did not leave or regain tail"
        );
    }
    snapshot: list[str] = d.term.viewport()[2:-2];
    scenario_overlay(d);
    require(
        d.term.viewport()[2:-2] == snapshot,
        "closing overlay left stale cells on transcript"
    );
    d.close_cleanly();
}

impl scenario_long_reply(d: Driver) {
    rows: list[str] = [f"row{i:04} " + "abcdefghij " * 7 for i in range(1000)];
    d.start([{"text": "\n".join(rows)}]);
    d.send(
        "large reply\r",
        "turn.1000-lines",
        lambda (t: str) -> bool { return "row0999" in t and "working" not in t; }
    );
    scenario_navigate(d);
}

impl scenario_history(d: Driver) {
    sid: str = "sess_1234567890123";
    messages: list[dict[str, str]] = [
        {"role": "assistant" if i % 2 else "user", "content": f"row{i:04} example"}
        for i in range(1000)
    ];
    d.sb.write(
        os.path.join(".jackal", "sessions", sid + ".json"),
        json.dumps(
            {
                "sessionId": sid,
                "sessionName": "fixture",
                "cwd": d.sb.project,
                "updatedAt": "2026-12-29T00:00:00Z",
                "messages": messages
            }
        )
    );
    d.start([]);
    d.send(
        "/resume " + sid + "\r",
        "resume.1000-messages",
        lambda (t: str) -> bool { return "row0999" in t; }
    );
    scenario_navigate(d);
    require(not d.sb.calls(), "resume/navigation made a provider request");
}

impl scenario_permissions(d: Driver) {
    with open(os.path.join(d.sb.agent_dir, "config.json"), "w", encoding="utf-8") as fh {
        fh.write(json.dumps({"permissions": {"default": "ask"}}));
    }
    target: str = os.path.join(d.sb.project, "consent.txt");
    request: dict[str, any] = {
        "tool_calls": [
            {"name": "write_file", "args": {"path": "consent.txt", "content": "once"}}
        ]
    };
    d.start(
        [
            request,
            {"text": "denial returned"},
            request,
            {"text": "approval returned"},
            request,
            {"text": "second denial returned"}
        ]
    );
    decisions: list[tuple[str, str]] = [
        ("n", "denial returned"),
        ("y", "approval returned"),
        ("n", "second denial returned"),
    ];
    for (n, (key, answer)) in enumerate(decisions) {
        d.send(
            f"attempt {n}\r",
            "turn.prompt",
            lambda (t: str) -> bool { return "Tool permission" in t and "consent.txt" in t; }
        );
        require(not os.path.exists(target), "write happened before consent");
        def answered(t: str) -> bool {
            return answer in t and "Tool permission" not in t;
        }
        d.send(key, "turn.decision", answered);
        if key == "y" {
            require(d.sb.read("consent.txt") == "once", "approved write did not execute");
            os.unlink(target);
        } else {
            require(not os.path.exists(target), "denied write executed");
            require(
                "permission denied" in d.sb.calls()[-1]["last"]["content"],
                "denial not sent to model"
            );
        }
    }
    d.close_cleanly();
}

impl scenario_accounts(d: Driver) {
    key: str = "oaiapp_fixture:fixture";
    email: str = "fixture@example.invalid";
    registration: dict[str, str] = {
        "client_id": "oaiapp_fixture",
        "subject": "fixture",
        "email": email
    };
    path: str = os.path.join(d.sb.agent_dir, "openai-accounts.json");
    saved: dict[str, any] = {"active": key, "accounts": {key: registration}};
    with open(path, "w", encoding="utf-8") as fh {
        fh.write(json.dumps(saved));
    }
    d.start([{"text": "still using mock"}]);
    d.send("/login openai\r", "input.accounts", lambda (t: str) -> bool { return email in t; });
    d.send(ESC, "input.cancel-login", lambda (t: str) -> bool { return email not in t; });
    stored: dict[str, any] = {};
    with open(path, "r", encoding="utf-8") as fh {
        stored = json.loads(fh.read());
    }
    require(stored == saved and not d.sb.calls(), "cancel changed account or invoked model");
    d.send(
        "continue\r",
        "turn.after-login-cancel",
        lambda (t: str) -> bool { return "still using mock" in t; }
    );
    d.close_cleanly();
}

impl scenario_table -> dict[str, any] {
    return {
        "cli": scenario_cli,
        "pty.editor": scenario_editor,
        "pty.extension": scenario_extension,
        "pty.context": scenario_context,
        "pty.tools": scenario_tools,
        "pty.recovery": scenario_recovery,
        "pty.permissions": scenario_permissions,
        "pty.accounts": scenario_accounts,
        "pty.long-reply": scenario_long_reply,
        "pty.history": scenario_history,
    };
}

impl scenario_names -> list[str] {
    return [name for name in scenario_table()];
}

impl run_scenario(name: str, binary: str, samples: dict[str, list[float]]) {
    table: dict[str, any] = scenario_table();
    if name not in table {
        raise KeyError(f"unknown scenario: {name}");
    }
    d: Driver = Driver(sb=make_sandbox(), binary=binary, samples=samples);
    try {
        table[name](d);
    } except Exception as error {
        if d.proc is not None {
            raise RuntimeError(str(error) + "\nLast terminal screen:\n" + d.text());
        }
        raise;
    } finally {
        d.cleanup();
    }
}
