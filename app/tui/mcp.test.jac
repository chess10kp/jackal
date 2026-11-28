import from tui.harness { open_tui }

test "connected server shows tools and command" {
    out = mcp_window_rows(
        {"zeta": ["jac", "mcp"]},
        {"zeta": {"state": "connected", "error": "", "tools": 3, "cmd": ["jac", "mcp"]}},
    );
    assert out["rows"] == ["zeta — connected · 3 tools · jac mcp"], str(out["rows"]);
    assert out["ids"] == ["zeta"];
}

test "connecting and failed states surface their live status" {
    out = mcp_window_rows(
        {"a": ["toolserv"]},
        {
            "a": {"state": "failed", "error": "spawn ENOENT", "tools": 0, "cmd": ["toolserv"]},
            "b": {"state": "connecting", "error": "", "tools": 0, "cmd": ["jac", "mcp"]},
        },
    );
    rows: list[str] = [str(r) for r in out["rows"]];
    assert "a — failed: spawn ENOENT · toolserv" in rows, str(rows);
    assert "b — connecting… · jac mcp" in rows, str(rows);
    assert out["ids"] == ["a", "b"];
}

test "config-only server reports not connected; status-only reports attached shape" {
    out = mcp_window_rows(
        {"alpha": ["toolserv"]},
        {"ghost": {"state": "connected", "error": "", "tools": 1, "cmd": ["g"]}},
    );
    rows: list[str] = [str(r) for r in out["rows"]];
    assert "alpha — configured · not connected · toolserv" in rows, str(rows);
    assert "ghost — connected · 1 tools · g" in rows, str(rows);
}

test "rows are name-sorted regardless of insertion order" {
    out = mcp_window_rows({"zeta": ["z"], "alpha": ["a"]}, {});
    assert out["ids"] == ["alpha", "zeta"], str(out["ids"]);
    assert out["rows"][0].startswith("alpha —"), str(out["rows"][0]);
    assert out["rows"][1].startswith("zeta —"), str(out["rows"][1]);
}

test "empty state names the config convention and carries a furniture id" {
    out = mcp_window_rows({}, {});
    assert len(out["rows"]) == 1;
    assert "no mcp servers configured" in out["rows"][0], str(out["rows"][0]);
    assert out["ids"] == [""];
}

test "window state wires the restart key and a cursor only over real rows" {
    live = _mcp_window_state(
        {"zeta": ["jac", "mcp"]},
        {"zeta": {"state": "connected", "error": "", "tools": 2, "cmd": ["jac", "mcp"]}},
    );
    assert live.spec.title == "MCP STATUS";
    assert live.selected == 0;
    assert live.keys == {"r": "restart"};
    assert live.ids == ["zeta"];

    empty = _mcp_window_state({}, {});
    assert empty.selected == -1;
    assert empty.ids == [""];
    lines = window_lines(empty);
    assert any("no mcp servers configured" in ln for ln in lines), str(lines);
}

test "connected row shows denied count when tools were filtered" {
    out = mcp_window_rows(
        {"zeta": ["jac", "mcp"]},
        {
            "zeta": {
                "state": "connected",
                "error": "",
                "tools": 2,
                "denied": 4,
                "cmd": ["jac", "mcp"],
            },
        },
    );
    assert out["rows"] == ["zeta — connected · 2 tools · 4 denied · jac mcp"], str(out["rows"]);
    out2 = mcp_window_rows(
        {"zeta": ["jac", "mcp"]},
        {
            "zeta": {
                "state": "connected",
                "error": "",
                "tools": 2,
                "denied": 0,
                "cmd": ["jac", "mcp"],
            },
        },
    );
    assert out2["rows"] == ["zeta — connected · 2 tools · jac mcp"], str(out2["rows"]);
}

test "disabled servers surface their config state" {
    out = mcp_window_rows(
        {"off": ["toolserv"]},
        {"off": {"state": "disabled", "error": "", "tools": 0, "cmd": ["toolserv"]}},
    );
    rows: list[str] = [str(r) for r in out["rows"]];
    assert "off — disabled · toolserv" in rows, str(rows);
}

test "actions menu offers sign in for a server that needs a login" {
    labels = mcp_action_labels("sentry", "needs login");
    assert "Sign in" in labels, str(labels);
    assert "Reconnect" in labels, str(labels);
    assert labels[-1] == "Back", str(labels);
    ids = mcp_action_ids("sentry", "needs login");
    assert "login" in ids, str(ids);
    assert ids[-1] == "back", str(ids);
    assert len(labels) == len(ids), str(ids);
}

test "actions menu swaps in sign out once connected" {
    labels = mcp_action_labels("local", "connected");
    assert "Sign out" in labels, str(labels);
    assert "Sign in" not in labels, str(labels);
    ids = mcp_action_ids("local", "connected");
    assert "logout" in ids, str(ids);
    assert "remove" in ids, str(ids);
}

test "add wizard rows mark the focused field" {
    labels = mcp_add_field_labels("http");
    assert labels == ["name", "type", "url", "scope"], str(labels);
    rows = mcp_add_rows(labels, ["docs", "http", "", "global"], 2);
    assert rows[0] == "  name: docs", str(rows);
    assert rows[2] == "› url: …", str(rows);
    stdio = mcp_add_field_labels("stdio");
    assert stdio == ["name", "type", "command", "scope"], str(stdio);
}

test "add summary keeps the target in field three for both kinds" {
    http = mcp_add_summary("http", ["docs", "http", "https://docs.dev/mcp", "global"], "global");
    assert http["name"] == "docs", str(http);
    assert http["target"] == "https://docs.dev/mcp", str(http);
    assert http["kind"] == "http", str(http);
    stdio = mcp_add_summary("stdio", ["files", "stdio", "npx -y fs .", "project"], "project");
    assert stdio["target"] == "npx -y fs .", str(stdio);
    assert stdio["scope"] == "project", str(stdio);
}

test "window mode defaults to list and can be replaced" {
    win = _mcp_window_state({}, {});
    assert mcp_window_mode(win)["mode"] == "list", str(win.payload);
    mcp_set_mode(win, {"mode": "actions", "server": "docs"});
    mode = mcp_window_mode(win);
    assert mode["mode"] == "actions", str(mode);
    assert mode["server"] == "docs", str(mode);
}

test "harness: /mcp window opens, adds a server, and enters actions" {
    h = open_tui(100, 30);
    try {
        h.wait_for("›");
        h.type_text("/mcp");
        h.press("enter");
        h.wait_for("MCP STATUS");
        assert "no mcp servers configured" in h.screen(), str(h.dump());
        h.press("a");
        h.wait_for("MCP ADD SERVER");
        h.type_text("demo");
        h.wait_for("name: demo");
        h.press("enter");
        h.press("enter");
        h.type_text("https://demo.dev/mcp");
        h.wait_for("url: https://demo.dev/mcp");
        h.press("enter");
        h.press("enter");
        h.wait_for("mcp: added demo");
        assert "demo" in h.screen(), str(h.dump());
        h.press("enter");
        h.wait_for("Show config");
        assert "Reconnect" in h.screen(), str(h.dump());
        h.press("escape");
        h.wait_for("MCP STATUS");
        h.press("x");
        h.wait_for("mcp: removed demo");
    } finally {
        h.close();
    }
}
