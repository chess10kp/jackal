impl mcp_window_rows(
    specs: dict[str, list[str]], status: dict[str, dict[str, any]]
) -> dict[str, list[str]] {
    rows: list[str] = [];
    ids: list[str] = [];
    declared: dict[str, bool] = {};
    for name in sorted([k for k in specs]) {
        declared[str(name)] = True;
    }
    for name in sorted([k for k in status]) {
        declared.setdefault(str(name), True);
    }
    for name in sorted([k for k in declared]) {
        sname: str = str(name);
        st: dict[str, any] = status.get(sname, {})
            if isinstance(status.get(sname, {}), dict)
            else {};
        state: str = str(st.get("state", ""));
        cmd: any = st.get("cmd") if st.get("cmd") else specs.get(sname, []);
        cmd_parts: list[str] = [];
        if isinstance(cmd, list) {
            for c in cmd {
                cmd_parts.append(str(c));
            }
        }
        cmd_label: str = " ".join(cmd_parts);
        if state == "connected" {
            denied_n: int = int(st.get("denied", 0) or 0);
            row: str = sname + " — connected · " + str(st.get("tools", 0)) + " tools";
            if denied_n > 0 {
                row += " · " + str(denied_n) + " denied";
            }
            rows.append(row + " · " + cmd_label);
        } elif state == "connecting" {
            rows.append(sname + " — connecting… · " + cmd_label);
        } elif state == "failed" {
            rows.append(sname + " — failed: " + str(st.get("error", "")) + " · " + cmd_label);
        } elif state {
            rows.append(sname + " — " + state + " · " + cmd_label);
        } else {
            rows.append(sname + " — configured · not connected · " + cmd_label);
        }
        ids.append(sname);
    }
    if not rows {
        rows.append("no mcp servers configured (.jackal: \"mcp\": {\"servers\": …})");
        ids.append("");
    }
    return {"rows": rows, "ids": ids};
}

impl _mcp_window_state(
    specs: dict[str, list[str]], status: dict[str, dict[str, any]]
) -> WindowState {
    entries = mcp_window_rows(specs, status);
    has_servers: bool = False;
    if entries["ids"] and str(entries["ids"][0]) != "" {
        has_servers = True;
    }
    return WindowState(
        spec=WindowSpec(title="MCP STATUS", hint="\u2191\u2193 select · r restart · esc close"),
        rows=list(entries["rows"]),
        ids=[str(x) for x in entries["ids"]],
        selected=0 if has_servers else -1,
        keys={"r": "restart"},
    );
}

impl mcp_action_labels(server: str, state: str) -> list[str] {
    labels: list[str] = [
        "Show config",
        "Reconnect",
    ];
    if state == "needs login" or state == "signed out" {
        labels.append("Sign in");
    } elif state == "connected" {
        labels.append("Sign out");
    } else {
        labels.append("Sign in");
        labels.append("Sign out");
    }
    labels.append("Remove");
    labels.append("Back");
    return labels;
}

impl mcp_action_ids(server: str, state: str) -> list[str] {
    labels = mcp_action_labels(server, state);
    ids: list[str] = [];
    for label in labels {
        low: str = str(label).lower();
        if str(label) == "Show config" {
            ids.append("show");
        } elif str(label) == "Reconnect" {
            ids.append("restart");
        } elif str(label) == "Sign in" {
            ids.append("login");
        } elif str(label) == "Sign out" {
            ids.append("logout");
        } elif str(label) == "Remove" {
            ids.append("remove");
        } elif str(label) == "Back" {
            ids.append("back");
        } else {
            ids.append(low);
        }
    }
    return ids;
}

impl mcp_add_field_labels(kind: str) -> list[str] {
    if kind == "http" {
        return ["name", "type", "url", "scope"];
    }
    return ["name", "type", "command", "scope"];
}

impl mcp_add_rows(labels: list[str], values: list[str], focus: int) -> list[str] {
    rows: list[str] = [];
    i: int = 0;
    for label in labels {
        val: str = str(values[i]) if i < len(values) else "";
        cursor: str = " ";
        if i == focus {
            cursor = "\u203a";
        }
        shown: str = val;
        if not shown {
            shown = "\u2026";
        }
        rows.append(cursor + " " + str(label) + ": " + shown);
        i += 1;
    }
    return rows;
}

impl mcp_add_summary(kind: str, values: list[str], scope: str) -> dict[str, str] {
    out: dict[str, str] = {"name": "", "kind": kind, "target": "", "scope": scope};
    if len(values) > 0 {
        out["name"] = str(values[0]);
    }
    if len(values) > 2 {
        out["target"] = str(values[2]);
    }
    return out;
}

impl mcp_window_mode(win: WindowState) -> dict[str, any] {
    raw: any = win.payload;
    if isinstance(raw, dict) {
        return raw;
    }
    return {"mode": "list"};
}

impl mcp_set_mode(win: WindowState, payload: dict[str, any]) -> any {
    win.payload = payload;
    return payload;
}
