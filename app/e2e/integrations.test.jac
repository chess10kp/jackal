import os;
import json;
import subprocess;

def _drive(
    sb: Sandbox,
    steps: list[tuple[str, str]],
    env_extra: dict[str, str] | None = None,
) -> str {
    tui: TuiSession = spawn_tui(sb, env_extra=env_extra);
    try {
        for (prompt, expected) in steps {
            if prompt {
                tui.type_text(prompt);
            }
            tui.press("enter");
            tui.wait_for(expected);
            if prompt == "/mcp" {
                tui.wait_for("MCP STATUS");
                tui.press("esc");
                tui.wait_gone("MCP STATUS");
            }
        }
        screen = tui.screen_text();
        tui.press("ctrl+d");
        code = tui.wait_exit();
        assert code == 0, "exit " + str(code) + "\n" + tui.screen_text();
        return screen;
    } finally {
        tui.close();
    }
}

def _mcp_cfg(env_fail: bool = False) -> dict[str, any] {
    return {
        "mcp": {
            "servers": {
                "fake": {
                    "command": [
                        "python3" if not env_fail else "false",
                        fixture_path("fake_mcp.py"),
                    ],
                },
            },
        },
    };
}
test "mcp tools are offered on the first request and callable" {
    sb = make_sandbox();
    try {
        write_project_config(sb, _mcp_cfg());
        sb.script([
            {"text": "", "tool_calls": [{"name": "mcp_fake_echo", "args": {"text": "ping"}}]},
            {"text": "mcp said hi"},
        ]);
        _drive(sb, [("use mcp", "mcp said hi")]);
        calls = sb.calls();
        assert "mcp_fake_echo" in calls[0]["tools"];
        assert "mcp_fake_add" in calls[0]["tools"];
        assert calls[1]["last"]["content"] == "echo: ping";
    } finally {
        sb.cleanup();
    }
}

test "a failing mcp server degrades without breaking the turn" {
    sb = make_sandbox();
    try {
        write_project_config(sb, _mcp_cfg(env_fail=True));
        sb.script([{"text": "still works"}]);
        _drive(sb, [("q", "still works")]);
        for t in sb.calls()[0]["tools"] {
            assert not str(t).startswith("mcp_fake_");
        }
    } finally {
        sb.cleanup();
    }
}

test "tui /mcp reports server status" {
    sb = make_sandbox();
    try {
        write_project_config(sb, _mcp_cfg());
        sb.script([{"text": "warm"}]);
        _drive(sb, [("hi", "warm"), ("/mcp", "fake — connected · 6 tools")]);
    } finally {
        sb.cleanup();
    }
}

test "mcp env and cwd reach the server subprocess" {
    sb = make_sandbox();
    try {
        sub = os.path.join(sb.project, "sub");
        os.makedirs(sub);
        write_project_config(
            sb,
            {
                "mcp": {
                    "servers": {
                        "fake": {
                            "command": ["python3", fixture_path("fake_mcp.py")],
                            "env": {"FAKE_MCP_TOKEN": "xyz42"},
                            "cwd": "sub",
                        },
                    },
                },
            },
        );
        sb.script([
            {"text": "", "tool_calls": [{"name": "mcp_fake_envpeek", "args": {}}]},
            {"text": "", "tool_calls": [{"name": "mcp_fake_where", "args": {}}]},
            {"text": "probed"},
        ]);
        _drive(sb, [("probe the server", "probed")]);
        calls = sb.calls();
        assert calls[1]["last"]["content"] == "token=xyz42";
        assert calls[2]["last"]["content"] == sub;
    } finally {
        sb.cleanup();
    }
}

test "an enabled:false mcp server never attaches" {
    sb = make_sandbox();
    try {
        write_project_config(
            sb,
            {
                "mcp": {
                    "servers": {
                        "off": {
                            "command": ["python3", fixture_path("fake_mcp.py")],
                            "enabled": False,
                        },
                    },
                },
            },
        );
        sb.script([{"text": "warm"}]);
        _drive(sb, [("hi", "warm"), ("/mcp", "off — disabled")]);
        for t in sb.calls()[0]["tools"] {
            assert not str(t).startswith("mcp_off_");
        }
    } finally {
        sb.cleanup();
    }
}

test "legacy mcp.json import attaches imported servers with a notice" {
    sb = make_sandbox();
    try {
        home = os.path.join(sb.base_dir, "home");
        os.makedirs(home);
        legacy = os.path.join(sb.agent_dir, "mcp.json");
        with open(legacy, "w") as f {
            f.write(
                json.dumps({
                    "mcpServers": {
                        "leg": {
                            "command": "python3",
                            "args": [fixture_path("fake_mcp.py")],
                        },
                    },
                }),
            );
        }
        sb.script([{"text": "warm"}]);
        env = {"JACKAL_MCP_NO_IMPORT": "", "HOME": home};
        notice = "imported 1 server(s) from legacy";
        first = _drive(sb, [("hi", "warm"), ("/mcp", "leg — connected · 6 tools")], env);
        assert notice in first, first;
        assert "mcp_leg_echo" in sb.calls()[0]["tools"];
        second = _drive(sb, [("hi", "warm"), ("/mcp", "leg — connected · 6 tools")], env);
        assert notice not in second;
    } finally {
        sb.cleanup();
    }
}

test "a dead mcp server degrades, then recovers on the next call" {
    sb = make_sandbox();
    try {
        write_project_config(sb, _mcp_cfg());
        sb.script([
            {"text": "", "tool_calls": [{"name": "mcp_fake_die", "args": {}}]},
            {"text": "", "tool_calls": [{"name": "mcp_fake_echo", "args": {"text": "back"}}]},
            {"text": "recovered"},
        ]);
        _drive(sb, [("kill then use", "recovered")]);
        calls = sb.calls();
        assert calls[1]["last"]["content"] == "dying";
        assert calls[2]["last"]["content"] == "echo: back";
    } finally {
        sb.cleanup();
    }
}

test "tui /mcp SERVER PROMPT expands the server prompt" {
    sb = make_sandbox();
    try {
        write_project_config(sb, _mcp_cfg());
        sb.script([{"text": "warm"}]);
        _drive(sb, [("hi", "warm"), ('/mcp fake greet {"who": "jackal"}', "Hello, jackal!")]);
    } finally {
        sb.cleanup();
    }
}

test "an http mcp server attaches and its tools are callable" {
    sb = make_sandbox();
    proc: any = None;
    try {
        proc = subprocess.Popen(
            ["python3", fixture_path("fake_mcp_http.py")],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            bufsize=1,
        );
        out_pipe: any = proc.stdout;
        ready: str = out_pipe.readline().strip();
        assert ready.startswith("READY "), str(ready);
        port: str = ready.split(" ")[1];
        write_project_config(
            sb,
            {
                "mcp": {
                    "servers": {
                        "rem": {"type": "http", "url": "http://127.0.0.1:" + port + "/mcp"},
                    },
                },
            },
        );
        sb.script([
            {"text": "", "tool_calls": [{"name": "mcp_rem_echo", "args": {"text": "hi"}}]},
            {"text": "remote done"},
        ]);
        _drive(sb, [
            ("use the remote server", "remote done"),
            ("/mcp", "rem — connected · 1 tools"),
        ]);
        calls = sb.calls();
        assert "mcp_rem_echo" in calls[0]["tools"];
        assert calls[1]["last"]["content"] == "echo:hi";
    } finally {
        if proc is not None {
            proc.terminate();
            try {
                proc.wait(timeout=5.0);
            } except Exception {
                proc.kill();
            }
        }
        sb.cleanup();
    }
}

test "mcp resources surface as a generated read-only tool" {
    sb = make_sandbox();
    try {
        write_project_config(sb, _mcp_cfg());
        sb.script([
            {
                "text": "",
                "tool_calls": [{"name": "mcp_fake_read_resource", "args": {"uri": "memo://1"}}],
            },
            {"text": "read the memo"},
        ]);
        _drive(sb, [("read the resource", "read the memo")]);
        calls = sb.calls();
        assert "mcp_fake_read_resource" in calls[0]["tools"];
        assert calls[1]["last"]["content"] == "the memo body";
    } finally {
        sb.cleanup();
    }
}

test "tui /mcp resources lists and reads" {
    sb = make_sandbox();
    try {
        write_project_config(sb, _mcp_cfg());
        sb.script([{"text": "warm"}]);
        _drive(sb, [
            ("hi", "warm"),
            ("/mcp resources", "memo://1 — memo (text/plain)"),
            ("/mcp resources fake memo://1", "the memo body"),
        ]);
    } finally {
        sb.cleanup();
    }
}

test "subagent runs a nested loop and returns its report" {
    sb = make_sandbox({"README.md": "secret word: kumquat\n"});
    try {
        sb.script([
            {
                "text": "",
                "tool_calls": [
                    {"name": "subagent", "args": {"task": "find the secret word in README.md"}},
                ],
            },
            {"text": "", "tool_calls": [{"name": "read_file", "args": {"path": "README.md"}}]},
            {"text": "the word is kumquat"},
            {"text": "subagent found kumquat"},
        ]);
        _drive(sb, [("delegate it", "subagent found kumquat")]);
        calls = sb.calls();
        assert len(calls) == 4;
        assert calls[1]["messages"] == 2;
        assert calls[1]["last"]["content"] == "find the secret word in README.md";
        assert "subagent" not in calls[1]["tools"];
        assert calls[3]["last"]["role"] == "tool";
        assert calls[3]["last"]["content"] == "the word is kumquat";
    } finally {
        sb.cleanup();
    }
}


test "tool loop edits a file" {
    sb = make_sandbox({"notes.txt": "alpha\n"});
    try {
        sb.script([
            {"text": "", "tool_calls": [{"name": "read_file", "args": {"path": "notes.txt"}}]},
            {
                "text": "",
                "tool_calls": [
                    {
                        "name": "edit_file",
                        "args": {"path": "notes.txt", "old_text": "alpha", "new_text": "beta"},
                    },
                ],
            },
            {"text": "done"},
        ]);
        _drive(sb, [("rename alpha", "done")]);
        assert sb.read("notes.txt") == "beta\n";
        calls = sb.calls();
        assert len(calls) == 3;
        assert calls[1]["last"]["role"] == "tool";
        assert "alpha" in calls[1]["last"]["content"];
    } finally {
        sb.cleanup();
    }
}

test "provider errors are visible in the conversation" {
    sb = make_sandbox();
    try {
        sb.script([{"error": "HTTP 400: bad request"}]);
        _drive(sb, [("q", "HTTP 400")]);
    } finally {
        sb.cleanup();
    }
}

test "resuming a saved session restores the transcript on the next request" {
    sb = make_sandbox();
    try {
        sb.script([{"text": "first answer"}]);
        _drive(sb, [("first question", "first answer")]);
        sb.script([{"text": "second answer"}]);
        _drive(sb, [
            ("/resume", "RESUME SESSION"),
            ("", "resumed "),
            ("second question", "second answer"),
        ]);
        calls = sb.calls();
        assert calls[-1]["messages"] >= 4;
        assert calls[-1]["last"]["content"] == "second question";
    } finally {
        sb.cleanup();
    }
}
