impl _resume_session(app: LiveShell, sid: str) -> str {
    cwd = os.getcwd();
    rec = get_session_record(cwd, sid);
    if rec is None {
        return "unknown session: " + sid;
    }
    msgs: any = rec.get("messages", []);
    if not isinstance(msgs, list) or not msgs {
        return "session has no transcript: " + sid;
    }
    restore_history(msgs as list[dict[str, any]]);
    set_current_session_id(sid);
    _show_history(app, get_history());
    return "resumed " + sid + " (" + str(len(msgs)) + " messages)";
}

impl _show_history(app: LiveShell, msgs: list[dict[str, any]]) {
    app.messages = [];
    app.rev = 0;
    apply_transcript_revision(app.proj, 0, app.messages);
    for m in msgs {
        if isinstance(m, dict) and str(m.get("role", "")) != "system" {
            _push_turn(app, str(m.get("role", "")), str(m.get("content", "")));
        }
    }
    app.dirty = True;
}

impl _show_tree_action(app: LiveShell, action: dict[str, any]) {
    _show_history(app, action["history"]);
    if action.get("editor") {
        app.shell.prompt.draft = str(action["editor"]);
        app.shell.prompt.caret = len(app.shell.prompt.draft);
        app.shell.prompt.history_index = -1;
        app.slash_dismissed = app.shell.prompt.draft;
    }
}

impl _run_slash(app: LiveShell, line: str) -> str {
    cwd = os.getcwd();
    if line in ("/exit", "/quit") {
        app.running = False;
        return "";
    }
    if line.startswith("/help ") {
        topic = line[6:].strip().lstrip("/");
        return "/" + topic + " — " + str(SLASH_BUILTINS.get(topic, "unknown command"));
    }
    if line == "/help" {
        lines: list[str] = ["commands: /help NAME for details"];
        names = sorted(SLASH_BUILTINS.keys());
        for i in range(0, len(names), 3) {
            lines.append("  ".join([("/" + n).ljust(14) for n in names[i:i + 3]]).rstrip());
        }
        lines.append("/skill:NAME — run a skill");
        lines.append("extension commands: /commands");
        return "\n".join(lines);
    }
    action = session_action(line);
    if action is not None {
        if "history" in action {
            _show_tree_action(app, action);
        }
        return str(action.get("message", ""));
    }
    if line in ("/clear", "/new") {
        if app.phase == "streaming" {
            return "a turn is running — /abort first";
        }
        clear_history();
        set_current_session_id("");
        app.messages = [];
        app.rev = 0;
        apply_transcript_revision(app.proj, 0, app.messages);
        return "new session" if line == "/new" else "history cleared";
    }
    if line == "/reload" {
        try {
            skills: list[dict[str, any]] = refresh_skills();
        } except Exception as e {
            return "ERROR: reload failed: " + str(e);
        }
        return ("reloaded skills: " + str(len(skills)) + " (" + ", ".join(skill_names()) + ")");
    }
    if line == "/compact" {
        if app.phase == "streaming" {
            return "a turn is running — /abort first";
        }
        return compact_now();
    }
    if line == "/context" {
        env_max: str = os.environ.get("JACKAL_CONTEXT_MAX", "");
        usage = compute_context_usage(get_history(), int(env_max) if env_max.isdigit() else None);
        return (
            "context: ~"
            + str(usage.get("used", 0))
            + " / "
            + str(usage.get("max", 0))
            + " tokens ("
            + str(usage.get("percent", 0))
            + "%) · "
            + str(len(get_history()))
            + " messages · /compact to shrink"
        );
    }
    if line == "/logout" or line.startswith("/logout ") {
        prov = line[len("/logout"):].strip();
        if not prov {
            have = stored_providers();
            if not have {
                return "no stored credentials";
            }
            opened = _open_picker(app, "LOGOUT", have, have);
            return "" if opened else "logout picker unavailable (another choice is open)";
        }
        if prov == "openai" {
            if app.phase != "ready" {
                return "Finish or abort the current turn before signing out";
            }
            start_logout();
            return "Signing out of ChatGPT...";
        }
        return logout_provider(prov);
    }
    if line == "/abort" {
        return "turn aborted" if cancel_active_turn() else "no active turn";
    }
    if line == "/connect" or line.startswith("/connect ") {
        arg = line[len("/connect"):].strip();
        result = connect_from_pi(arg);
        adopted: list[str] = list(result.get("adopted", []));
        if adopted and app.phase == "ready" {
            try {
                warm_model_catalog();
            } except Exception {}
        }
        return format_connect_report(result);
    }
    if line == "/login" or line.startswith("/login ") {
        arg = line[len("/login"):].strip();
        return _open_login_picker(app, arg);
    }
    if line == "/sessions" {
        rows = list_sessions(cwd);
        if not rows {
            return "no saved sessions";
        }
        lines: list[str] = ["saved sessions:"];
        for row in rows[:20] {
            lines.append("  " + str(row.get("id", "")) + "  " + str(row.get("name", "")));
        }
        return "\n".join(lines);
    }
    if line.startswith("/resume") {
        arg = line[len("/resume"):].strip();
        if not arg {
            return _open_resume_picker(app);
        }
        return _resume_session(app, arg);
    }
    if line.startswith("/export") {
        arg = line[len("/export"):].strip();
        path = arg or "jackal-transcript.md";
        hist = get_history();
        has_content = False;
        for m in hist {
            if isinstance(m, dict) and str(m.get("role", "")) != "system" {
                has_content = True;
                break;
            }
        }
        if not has_content {
            return "nothing to export yet";
        }
        if not is_valid_session_id(plugins.session_id) {
            plugins.session_id = new_session_id();
        }
        try {
            meta = save_session(cwd, hist, session_id=plugins.session_id);
        } except Exception as e {
            return "ERROR: could not save transcript: " + str(e);
        }
        if export_session(cwd, str(meta["id"]), path) {
            return "exported to " + path;
        }
        return "ERROR: could not write " + path;
    }
    if line == "/shortcuts" {
        scs = list_extension_shortcuts();
        if not scs {
            return "no extension shortcuts registered";
        }
        lines: list[str] = ["extension shortcuts:"];
        for key in scs {
            meta: dict[str, any] = scs[key] if isinstance(scs[key], dict) else {};
            lines.append(
                "  "
                    + str(key)
                    + " — "
                    + str(meta.get("description", "") or "")
                    + " ("
                    + str(meta.get("extension_id", "") or "")
                    + ")",
            );
        }
        return "\n".join(lines);
    }
    if line == "/commands" {
        cmds = list_commands();
        if not cmds {
            return "no extension commands";
        }
        lines: list[str] = ["extension commands:"];
        for cname in cmds {
            meta: dict[str, any] = cmds[cname] if isinstance(cmds[cname], dict) else {};
            lines.append("  /" + str(cname) + " — " + str(meta.get("description", "") or ""));
        }
        return "\n".join(lines);
    }
    if line == "/model" or line.startswith("/model ") {
        name = line[len("/model"):].strip();
        if not name {
            cur = get_model();
            return "current model: "
                + cur
                + " — type '/model ' then \u2191\u2193 to pick (tab completes, enter sets)";
        }
        return "model -> " + set_model(name);
    }
    if line == "/tasks" {
        return _open_tasks_picker(app);
    }
    if line == "/explorer" {
        return _open_explorer_picker(app);
    }
    if line == "/mcp" or line.startswith("/mcp ") {
        rest = line[len("/mcp"):].strip();
        if not rest {
            return _open_mcp_window(app);
        }
        hd = rest.split(None, 1);
        sub: str = str(hd[0]);
        arg: str = str(hd[1]).strip() if len(hd) > 1 else "";
        if sub == "show" {
            if not arg {
                return mcp_list_text();
            }
            return _mcp_show_with_status(arg);
        }
        if sub == "add" {
            return _mcp_add_report(app, arg);
        }
        if sub == "remove" {
            if not arg {
                return "! mcp: /mcp remove needs one server NAME";
            }
            return _mcp_remove_report(app, arg);
        }
        if sub == "login" {
            no_browser: bool = False;
            name2: str = arg;
            if name2.startswith("--no-browser") {
                no_browser = True;
                name2 = name2[len("--no-browser"):].strip();
            }
            if not name2 {
                return "! mcp: /mcp login needs one server NAME";
            }
            return _mcp_login_report(app, name2, no_browser);
        }
        if sub == "logout" {
            if not arg {
                return "! mcp: /mcp logout needs one server NAME";
            }
            return mcp_logout(arg);
        }
        if sub == "restart" {
            if not arg {
                return mcp_restart_failed();
            }
            return mcp_restart(arg);
        }
        if sub == "resources" {
            if not arg {
                return mcp_resources("", "");
            }
            stoks: list[str] = arg.split(None, 1);
            s_uri: str = stoks[1] if len(stoks) > 1 else "";
            return mcp_resources(str(stoks[0]), s_uri);
        }
        toks: list[str] = rest.split(None, 2);
        if len(toks) >= 2 and sub not in ["list", "help"] {
            args_json: str = toks[2] if len(toks) >= 3 else "";
            return mcp_prompt(str(toks[0]), str(toks[1]), args_json);
        }
        if sub == "list" {
            return mcp_list_text();
        }
        return (
            "usage: /mcp [show [NAME] | add ... | remove NAME | login NAME | logout NAME"
            + " | restart NAME | resources [SERVER [URI]] | SERVER PROMPT [JSON_ARGS]]\n"
            + mcp_add_usage()
        );
    }
    if line == "/skills" {
        return _open_skills_picker(app);
    }
    if line == "/checkpoints" {
        return _open_checkpoints_picker(app);
    }
    if line == "/checkpoint" or line.startswith("/checkpoint ") {
        arg = line[len("/checkpoint"):].strip();
        if not arg {
            return _open_checkpoints_picker(app);
        }
        return _create_checkpoint_now(app, arg);
    }
    if line.startswith("/skill:") {
        try {
            skills: list[dict[str, any]] = cached_skills();
        } except Exception as e {
            return "ERROR: failed to load skills: " + str(e);
        }
        expanded = expand_skill_command(line, skills);
        if expanded == line {
            unknown = line[7:].split(" ", 1)[0];
            return "unknown skill: " + unknown + " (/skills for the list)";
        }
        skill_name = line[7:].split(" ", 1)[0].strip();
        for skill in skills {
            if str(skill.get("name", "")) != skill_name {
                continue;
            }
            label = "● skill " + skill_name;
            desc = str(skill.get("description", ""));
            if desc {
                label += "  " + desc[:70];
            }
            _push_turn(app, "tool", label);
            _push_turn(app, "tool", "    " + str(skill.get("filePath", "")));
            break;
        }
        _begin_assistant_reply(app, line, expanded);
        return "";
    }
    if line.startswith("/") {
        parts = line[1:].split(None, 1);
        cname = parts[0] if parts else "";
        cargs = parts[1].strip() if len(parts) > 1 else "";
        cmds = list_commands();
        if cname and cname in cmds {
            if cname in plugins.commands {
                return _run_ext_command_async(app, cname, cargs);
            }
            return run_command(cname, cargs);
        }
        return "unknown command: " + line + " (/commands /shortcuts for lists)";
    }
    return "";
}

impl _ui_open_modal(app: LiveShell, rec: dict[str, any]) -> bool {
    if _ui_modal_state(app) is not None or app.shell.approval is not None {
        return False;
    }
    m: dict[str, any] = dict(rec);
    m["selected"] = 0;
    m["draft"] = "";
    m["filter"] = "";
    method = str(rec.get("method", ""));
    if not _open_window(
        app,
        WindowState(
            spec=WindowSpec(title="? [ui] " + method.upper(), width=46), kind="ui_modal", payload=m
        ),
    ) {
        return False;
    }
    label = str(rec.get("title", "")) or str(rec.get("message", ""));
    _push_turn(app, "tool", "? [ui] " + method + ": " + label[:80]);
    app.dirty = True;
    return True;
}

impl _ui_settle(app: LiveShell, value: any, use_cancel: bool = False) {
    m: any = _ui_modal_state(app);
    if m is None {
        return;
    }
    _close_top_window(app);
    if m.get("method") == "permission" {
        req = app.permission_request;
        if req is not None and req["decision"] is m["decision"] {
            req["allowed"] = not use_cancel and value is True;
            req["decision"].set();
        }
        app.dirty = True;
        return;
    }
    b = plugins.bridge;
    delivered = False;
    if b is not None {
        bb: any = b;
        if use_cancel {
            delivered = cancel_ui(bb, str(m.get("corr", "")), "escape");
        } else {
            delivered = respond_ui(bb, str(m.get("corr", "")), value);
        }
    }
    if not delivered {
        _push_turn(app, "tool", "[ui] request expired");
    } elif not use_cancel {
        _push_turn(app, "tool", "✓ answered");
    }
    app.dirty = True;
}

impl _run_ext_command_async(app: LiveShell, name: str, args: str) -> str {
    if app.cmd_q is None {
        app.cmd_q = queue.Queue();
    }
    q = app.cmd_q;

    def worker_main {
        try {
            out = run_command(name, args);
            q.put(("__cmd_done__", {"name": name, "ok": True, "output": str(out)}));
        } except Exception as e {
            q.put(("__cmd_done__", {"name": name, "ok": False, "output": str(e)}));
        }
    }

    threading.Thread(target=worker_main, daemon=True).start();
    _push_turn(app, "tool", "[ext] /" + name + " running\u2026");
    app.dirty = True;
    return "";
}

impl _handle_ui_modal_key(app: LiveShell, key: str) {
    m: any = _ui_modal_state(app);
    if m is None {
        return;
    }
    method = str(m.get("method", ""));
    if method == "select" and key == "escape" and str(m.get("filter", "")) {
        m["filter"] = "";
        m["selected"] = 0;
        app.dirty = True;
        return;
    }
    if key == "escape" {
        _ui_settle(app, None, use_cancel=True);
        return;
    }
    if method == "select" {
        options: list[any] = list(m.get("options", []));
        filt = str(m.get("filter", ""));
        if key == "backspace" or key == "\x7f" {
            if filt {
                m["filter"] = filt[:-1];
                m["selected"] = 0;
                app.dirty = True;
            }
            return;
        }
        if len(key) == 1 and key >= " " {
            m["filter"] = filt + key;
            m["selected"] = 0;
            app.dirty = True;
            return;
        }
        visible: list[any] = [];
        q = filt.lower();
        for option in options {
            label = str(option);
            if not q or q in label.lower() {
                visible.append(option);
            }
        }
        sel = int(m.get("selected", 0));
        moved = False;
        if (key == "up" or key == "k") and len(visible) > 0 {
            m["selected"] = (sel - 1) % len(visible);
            moved = True;
        } elif (key == "down" or key == "j") and len(visible) > 0 {
            m["selected"] = (sel + 1) % len(visible);
            moved = True;
        } elif key == "enter" and len(visible) > 0 {
            _ui_settle(app, visible[min(sel, len(visible) - 1)]);
            return;
        }
        if moved {
            app.dirty = True;
        }
        return;
    }
    if method == "permission" {
        if key == "y" or key == "n" {
            _ui_settle(app, key == "y");
        } elif key in ("up", "down") {
            m["selected"] = max(0, min(int(m["selected"]) + (1 if key == "down" else -1), int(m.get("last", 0))));
            app.dirty = True;
        }
        return;
    }
    if method == "confirm" {
        if key == "y" or key == "enter" {
            _ui_settle(app, True);
        } elif key == "n" {
            _ui_settle(app, False);
        }
        return;
    }
    if method == "input" {
        draft = str(m.get("draft", ""));
        if key == "enter" {
            _ui_settle(app, draft);
        } elif key == "backspace" or key == "\x7f" {
            if draft {
                m["draft"] = draft[:-1];
                app.dirty = True;
            }
        } elif len(key) == 1 and key >= " " {
            m["draft"] = draft + key;
            app.dirty = True;
        }
    }
}

impl _tick_ui_modal(app: LiveShell) {
    current = _ui_modal_state(app);
    req = app.permission_request;
    if current is not None and current.get("method") == "permission" {
        if req is None or current["decision"] is not req["decision"] {
            _close_top_window(app);
            app.dirty = True;
        }
        return;
    }
    if _ui_modal_state(app) is not None
        or _picker_state(app) is not None
        or app.shell.approval is not None
    {
        return;
    }
    if req is not None and not req["decision"].is_set() {
        _ui_open_modal(app, req);
        return;
    }
    b = plugins.bridge;
    if b is None {
        return;
    }
    polled: any = poll_ui_request(b);
    if polled is not None {
        _ui_open_modal(app, polled);
    }
}

impl _mcp_current_specs -> dict[str, list[str]] {
    specs: dict[str, list[str]] = {};
    try {
        specs = mcp_configured_specs();
    } except Exception {
        specs = {};
    }
    return specs;
}

impl _mcp_status_of(name: str) -> dict[str, any] {
    raw: any = plugins.mcp_status.get(name);
    if isinstance(raw, dict) {
        return raw;
    }
    return {};
}

impl _mcp_show_with_status(name: str) -> str {
    text: str = mcp_show(name);
    if text.startswith("! mcp:") {
        return text;
    }
    st: dict[str, any] = _mcp_status_of(name);
    state: str = str(st.get("state", "configured"));
    tools_n: int = int(st.get("tools", 0) or 0);
    lines: list[str] = [text, "  status " + state + " \u00b7 " + str(tools_n) + " tools"];
    err: str = str(st.get("error", ""));
    if err {
        lines.append("  error " + err);
    }
    auth_state: dict[str, any] = mcp_auth_state(name);
    if auth_state {
        tokens: any = auth_state.get("tokens", {});
        if isinstance(tokens, dict) and tokens.get("access_token") {
            lines.append("  signed in (token on disk, /mcp logout " + name + " to drop it)");
        }
    }
    return "\n".join(lines);
}

impl _mcp_add_report(app: LiveShell, args: str) -> str {
    cwd: str = plugins.cwd or os.getcwd();
    out: str = mcp_add(args, cwd);
    if out.startswith("! mcp:") {
        return out;
    }
    parsed: dict[str, any] = mcp_parse_add(args);
    name: str = str(parsed.get("name", ""));
    if name and bool(parsed.get("no_login", False)) == False and str(parsed.get("kind", "")) == "http" {
        restarted: str = mcp_restart(name);
        if restarted and restarted.startswith("! ") {
            return out + "\n" + restarted;
        }
        st: dict[str, any] = _mcp_status_of(name);
        if str(st.get("state", "")) == "needs login" {
            began: str = _mcp_login_report(app, name, False);
            return out + "\n" + began;
        }
        return out + "\n" + restarted;
    }
    if name and bool(parsed.get("no_login", False)) == False {
        return out + "\n" + mcp_restart(name);
    }
    return out;
}

impl _mcp_remove_report(app: LiveShell, name: str) -> str {
    cwd: str = plugins.cwd or os.getcwd();
    out: str = mcp_remove(name, cwd);
    if out.startswith("! mcp:") {
        return out;
    }
    mcp_auth_clear(name);
    return out;
}

impl _mcp_login_report(app: LiveShell, name: str, no_browser: bool) -> str {
    specs: dict[str, list[str]] = _mcp_current_specs();
    if name not in specs {
        return "! mcp: no server named " + name + " (see /mcp)";
    }
    url_parts: list[str] = specs.get(name, []);
    url: str = str(url_parts[0]) if url_parts else "";
    if not url.startswith("http") {
        return "! mcp: " + name + " is a stdio server; it does not use a sign-in";
    }
    began: dict[str, any] = mcp_login_begin(name, url, not no_browser, 300.0);
    if not bool(began.get("ok", False)) {
        return "! mcp: " + str(began.get("error", "sign-in could not start"));
    }
    auth_url: str = str(began.get("url", ""));
    lines: list[str] = ["mcp: sign-in for " + name, "  open " + auth_url];
    if no_browser {
        lines.append("  waiting for the loopback callback on " + str(began.get("callback", "")));
    }
    lines.append("  the browser callback finishes it; /mcp shows the result");
    return "\n".join(lines);
}

impl _tick_mcp_login(app: LiveShell) {
    pending: list[str] = mcp_login_pending();
    for name in pending {
        polled: dict[str, any] = mcp_login_poll(name);
        state: str = str(polled.get("state", ""));
        if state == "" {
            continue;
        }
        if state == "done" {
            _push_turn(app, "tool", str(polled.get("message", "signed in to " + name)));
            reply: str = mcp_restart(name);
            if reply {
                _push_turn(app, "tool", reply);
            }
        } else {
            _push_turn(app, "tool", "! mcp: " + str(polled.get("message", "sign-in failed")));
        }
    }
}

impl _mcp_wizard_payload(name: str) -> dict[str, any] {
    return {
        "mode": "add",
        "focus": 0,
        "values": [name, "http", "", "global"],
    };
}

impl _mcp_wizard_rows(payload: dict[str, any]) -> list[str] {
    values: list[str] = [str(v) for v in payload.get("values", [])];
    kind: str = str(values[1]) if len(values) > 1 else "http";
    labels: list[str] = mcp_add_field_labels(kind);
    focus: int = int(payload.get("focus", 0));
    return mcp_add_rows(labels, values, focus);
}

impl _mcp_window_refresh(app: LiveShell, win: any) {
    payload: dict[str, any] = mcp_window_mode(win);
    mode: str = str(payload.get("mode", "list"));
    if mode == "add" {
        win.rows = _mcp_wizard_rows(payload);
        win.ids = [];
        win.keys = {"enter": "advance", "tab": "next", "backspace": "back"};
        win.spec = WindowSpec(
            title="MCP ADD SERVER",
            width=52,
            hint="type to edit \u00b7 enter next \u00b7 tab type \u00b7 esc back",
            max_rows=8,
        );
        return;
    }
    if mode == "actions" {
        name: str = str(payload.get("server", ""));
        st: dict[str, any] = _mcp_status_of(name);
        labels: list[str] = mcp_action_labels(name, str(st.get("state", "")));
        win.rows = labels;
        win.ids = mcp_action_ids(name, str(st.get("state", "")));
        win.keys = {"enter": "run"};
        win.spec = WindowSpec(
            title="MCP " + name, width=52, hint="\u2191\u2193 select \u00b7 enter run \u00b7 esc back", max_rows=8
        );
        if int(win.selected) < 0 {
            win.selected = 0;
        }
        return;
    }
    entries = _mcp_window_state(_mcp_current_specs(), plugins.mcp_status);
    win.rows = entries.rows;
    win.ids = entries.ids;
    win.keys = {
        "r": "restart",
        "enter": "select",
        "a": "add",
        "i": "login",
        "o": "logout",
        "x": "remove",
        "d": "show",
    };
    win.spec = WindowSpec(
        title="MCP STATUS",
        width=52,
        hint="\u2191\u2193 select \u00b7 enter actions \u00b7 a add \u00b7 esc close",
        max_rows=8,
    );
}

impl _mcp_action_for(app: LiveShell, win: any) -> str {
    idx: int = int(win.selected);
    if idx < 0 or idx >= len(win.ids) {
        return "";
    }
    return str(win.ids[idx]);
}

impl _mcp_server_at(win: any) -> str {
    idx: int = int(win.selected);
    if idx < 0 or idx >= len(win.ids) {
        return "";
    }
    return str(win.ids[idx]);
}

impl _mcp_run_selected_action(app: LiveShell, win: any, action: str) -> str {
    payload: dict[str, any] = mcp_window_mode(win);
    name: str = str(payload.get("server", ""));
    if not name {
        return "";
    }
    if action == "back" {
        mcp_set_mode(win, {"mode": "list"});
        win.selected = 0;
        return "";
    }
    if action == "show" {
        return _mcp_show_with_status(name);
    }
    if action == "restart" {
        return mcp_restart(name);
    }
    if action == "login" {
        return _mcp_login_report(app, name, False);
    }
    if action == "logout" {
        out: str = mcp_logout(name);
        mcp_restart(name);
        return out;
    }
    if action == "remove" {
        mcp_set_mode(win, {"mode": "list"});
        win.selected = 0;
        return _mcp_remove_report(app, name);
    }
    return "";
}

impl _mcp_window_action(app: LiveShell, win: any, action: str) -> str {
    payload: dict[str, any] = mcp_window_mode(win);
    mode: str = str(payload.get("mode", "list"));
    if mode == "actions" {
        if action == "run" {
            return _mcp_run_selected_action(app, win, _mcp_action_for(app, win));
        }
        return _mcp_run_selected_action(app, win, action);
    }
    if mode == "add" {
        return _mcp_wizard_action(app, win, action);
    }
    name: str = _mcp_server_at(win);
    if action == "add" {
        mcp_set_mode(win, _mcp_wizard_payload(""));
        win.selected = -1;
        return "";
    }
    if not name {
        return "";
    }
    if action == "select" {
        st: dict[str, any] = _mcp_status_of(name);
        mcp_set_mode(win, {"mode": "actions", "server": name});
        win.selected = 0;
        return "";
    }
    if action == "restart" {
        return mcp_restart(name);
    }
    if action == "show" {
        return _mcp_show_with_status(name);
    }
    if action == "login" {
        return _mcp_login_report(app, name, False);
    }
    if action == "logout" {
        out: str = mcp_logout(name);
        mcp_restart(name);
        return out;
    }
    if action == "remove" {
        return _mcp_remove_report(app, name);
    }
    return "";
}

impl _mcp_wizard_action(app: LiveShell, win: any, action: str) -> str {
    payload: dict[str, any] = mcp_window_mode(win);
    values: list[str] = [str(v) for v in payload.get("values", [])];
    while len(values) < 4 {
        values.append("");
    }
    kind: str = str(values[1]) if values[1] else "http";
    if action == "next" {
        if str(payload.get("mode", "")) == "add" and int(payload.get("focus", 0)) == 1 {
            values[1] = "stdio" if kind == "http" else "http";
            payload["values"] = values;
            return "";
        }
        return _mcp_wizard_advance(app, win, payload);
    }
    if action == "advance" {
        return _mcp_wizard_advance(app, win, payload);
    }
    return "";
}

impl _mcp_wizard_advance(app: LiveShell, win: any, payload: dict[str, any]) -> str {
    values: list[str] = [str(v) for v in payload.get("values", [])];
    while len(values) < 4 {
        values.append("");
    }
    focus: int = int(payload.get("focus", 0));
    last: int = len(values) - 1;
    if focus < last {
        payload["focus"] = focus + 1;
        win.selected = -1;
        return "";
    }
    name: str = str(values[0]).strip();
    kind: str = str(values[1]).strip() if str(values[1]).strip() else "http";
    target: str = str(values[2]).strip();
    scope: str = str(values[3]).strip() if str(values[3]).strip() else "global";
    if not name {
        return "! mcp: add needs a name (esc backs out)";
    }
    if not target {
        return "! mcp: add needs a " + ("url" if kind == "http" else "command") + " (esc backs out)";
    }
    scope_flag: str = "--global";
    if scope == "project" {
        scope_flag = "--project";
    }
    args: str = scope_flag + " " + name + " ";
    if kind == "http" {
        args = args + target;
    } else {
        args = args + "-- " + target;
    }
    out: str = _mcp_add_report(app, args);
    mcp_set_mode(win, {"mode": "list"});
    win.selected = 0;
    return out;
}

impl _mcp_window_key(app: LiveShell, win: any, key: str) -> bool {
    payload: dict[str, any] = mcp_window_mode(win);
    mode: str = str(payload.get("mode", "list"));
    if mode == "add" {
        if key == "escape" {
            mcp_set_mode(win, {"mode": "list"});
            win.selected = 0;
            return True;
        }
        values: list[str] = [str(v) for v in payload.get("values", [])];
        while len(values) < 4 {
            values.append("");
        }
        focus: int = int(payload.get("focus", 0));
        if focus < 0 or focus > len(values) - 1 {
            focus = 0;
            payload["focus"] = 0;
        }
        if key == "backspace" {
            cur: str = str(values[focus]);
            if cur {
                values[focus] = cur[:len(cur) - 1];
                payload["values"] = values;
            }
            return True;
        }
        if key == "space" {
            values[focus] = str(values[focus]) + " ";
            payload["values"] = values;
            return True;
        }
        if len(key) == 1 and key.isprintable() {
            values[focus] = str(values[focus]) + key;
            payload["values"] = values;
            return True;
        }
        return False;
    }
    if mode == "actions" {
        if key == "escape" or key == "q" or key == "left" {
            mcp_set_mode(win, {"mode": "list"});
            win.selected = 0;
            return True;
        }
        return False;
    }
    return False;
}

impl _open_mcp_window(app: LiveShell) -> str {
    win = _mcp_window_state(_mcp_current_specs(), plugins.mcp_status);
    mcp_set_mode(win, {"mode": "list"});
    win.on_action = _mcp_window_action;
    win.on_key = _mcp_window_key;
    win.refresh = _mcp_window_refresh;
    if not _open_window(app, win) {
        return "window unavailable (overlay busy)";
    }
    return "";
}
