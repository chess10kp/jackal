impl _login_provider_entries -> dict[str, any] {
    stored = load_auth_file(resolve_auth_path());
    rows: list[str] = [];
    ids: list[str] = [];
    for prov in PROVIDER_ROUTES {
        provider_id = str(prov);
        if not route_available(provider_id) {
            continue;
        }
        route: any = PROVIDER_ROUTES[prov];
        meta: dict[str, any] = route if isinstance(route, dict) else {};
        key_env = str(meta.get("key_env", "") or "");
        auth_type = str(meta.get("authType", "api_key" if key_env else "env"));
        if auth_type == "env" {
            continue;
        }
        status = get_auth_status(
            provider_id, stored, env_api_key=os.environ.get(key_env, "") if key_env else ""
        );
        item = {
            "id": provider_id,
            "displayName": "Continue with ChatGPT" if provider_id == "openai" else provider_id,
            "authType": auth_type,
            "configured": configured_account()
                if provider_id == "openai"
                else bool(status.get("configured", False)),
            "modelCount": len(meta.get("models", []) or []),
        };
        rows.append(format_provider_label(item));
        ids.append(provider_id);
    }
    return {"rows": rows, "ids": ids, "stored": stored};
}

impl _hydrate_auth_environment {
    hydrate_auth_environment();
}

impl _login_error(app: LiveShell, message: str) {
    app.auth_flow = transition_auth_flow(
        app.auth_flow,
        "set_error",
        {
            "message": message,
            "providerId": _picker_state(app).get("providerId", "")
                if _picker_state(app) is not None
                else "",
        },
    );
    if _picker_state(app) is not None {
        _close_picker(app);
    }
    _push_turn(app, "tool", "login error: " + message);
    app.dirty = True;
}

impl _cancel_login(app: LiveShell) {
    cancel_login();
    app.auth_flow = transition_auth_flow(app.auth_flow, "cancel");
    if _picker_state(app) is not None {
        _close_picker(app);
    }
    _push_turn(app, "tool", "login cancelled");
    app.dirty = True;
}

impl _start_login_provider(app: LiveShell, provider_id: str) {
    if provider_id.startswith("openai-account:") {
        cancel_login();
        ready = select_account(provider_id[len("openai-account:"):]);
        invalidate_openai_catalog();
        if _picker_state(app) is not None {
            _close_picker(app);
        }
        if ready {
            warm_model_catalog();
            _push_turn(app, "tool", "ChatGPT account selected. Use /model to choose its models.");
        } else {
            _start_openai_login(app);
        }
        app.dirty = True;
        return;
    }
    if provider_id == "openai-new" or provider_id == "openai-reauthorize" {
        _start_openai_login(app, provider_id == "openai-new");
        return;
    }
    if provider_id == "openai" {
        data: dict[str, any] = {};
        try {
            data = read_accounts();
        } except Exception {
            _login_error(app, "Cannot read the protected ChatGPT account store");
            return;
        }
        accounts: dict[str, any] = data["accounts"];
        if accounts {
            rows: list[str] = [];
            ids: list[str] = [];
            for key in accounts {
                record: dict[str, any] = accounts[key];
                label = str(record.get("email", "") or record.get("subject", "ChatGPT account"));
                rows.append(
                    label
                        + " ("
                        + str(record.get("client_id", ""))[-8:]
                        + ")"
                        + (" [active]" if key == data.get("active") else ""),
                );
                ids.append("openai-account:" + key);
            }
            rows.append("Continue with another ChatGPT account");
            ids.append("openai-new");
            rows.append("Authorize selected account again");
            ids.append("openai-reauthorize");
            if _picker_state(app) is not None {
                _close_picker(app);
            }
            _open_picker(app, "LOGIN", rows, ids);
            return;
        }
    }
    entries = _login_provider_entries();
    stored: dict[str, any] = entries.get("stored", {});
    found: dict[str, any] | None = None;
    for item in PROVIDER_ROUTES {
        if str(item) == provider_id {
            route: any = PROVIDER_ROUTES[item];
            found = route if isinstance(route, dict) else {};
            break;
        }
    }
    if found is None {
        _login_error(app, "unknown provider: " + provider_id);
        return;
    }
    key_env = str(found.get("key_env", "") or "");
    auth_type = str(found.get("authType", "api_key" if key_env else "env"));
    app.auth_data = stored;
    app.auth_flow = transition_auth_flow(
        app.auth_flow, "set_logging_in", {"providerId": provider_id, "status": "starting"}
    );
    if auth_type == "oauth" {
        if provider_id == "anthropic" {
            p: any = _picker_state(app);
            p["mode"] = "input";
            p["providerId"] = provider_id;
            p["draft"] = "";
            app.auth_flow = transition_auth_flow(
                app.auth_flow, "set_browser_auth", {"providerId": provider_id}
            );
            start_claude_login();
            app.dirty = True;
            return;
        }
        if provider_id != "openai" {
            _login_error(app, "Account sign-in is not implemented for " + provider_id);
            return;
        }
        _start_openai_login(app);
        return;
    }
    if not key_env {
        _login_error(app, "provider " + provider_id + " has no interactive login");
        return;
    }
    if _picker_state(app) is None {
        _login_error(app, "login overlay unavailable");
        return;
    }
    _picker_state(app)["mode"] = "input";
    _picker_state(app)["providerId"] = provider_id;
    _picker_state(app)["authType"] = auth_type;
    _picker_state(app)["keyEnv"] = key_env;
    _picker_state(app)["draft"] = "";
    app.auth_flow = transition_auth_flow(
        app.auth_flow, "set_api_key_input", {"providerId": provider_id}
    );
    app.dirty = True;
}

impl _start_openai_login(app: LiveShell, new_account: bool = False) {
    if _picker_state(app) is not None {
        _close_picker(app);
    }
    start_login(new_account=new_account);
    app.auth_flow = transition_auth_flow(
        app.auth_flow, "set_browser_auth", {"providerId": "openai"}
    );
    if _open_picker(app, "LOGIN", [], []) {
        p: any = _picker_state(app);
        p["mode"] = "input";
        p["providerId"] = "openai";
        p["draft"] = "";
        _push_turn(
            app,
            "tool",
            "Opening ChatGPT sign-in"
                + (" for another account" if new_account else "")
                + ". Press Esc or /login cancel to cancel.",
        );
    } else {
        _push_turn(
            app,
            "tool",
            "Opening ChatGPT sign-in; the paste box is unavailable while another overlay is open. Use /login cancel to cancel.",
        );
    }
    app.dirty = True;
}

impl _complete_api_key_login(app: LiveShell, provider_id: str, key: str) {
    if not key {
        _login_error(app, "API key cannot be empty");
        return;
    }
    next_data = credential_set(load_auth_file(resolve_auth_path()), provider_id, {"type": "api_key", "key": key});
    path = resolve_auth_path();
    if not save_auth_file(path, next_data) {
        _login_error(app, "could not save credentials to " + path);
        return;
    }
    app.auth_data = next_data;
    route: any = PROVIDER_ROUTES.get(provider_id, {});
    key_env = str(route.get("key_env", "") or "") if isinstance(route, dict) else "";
    if key_env {
        os.environ[key_env] = key;
        note_hydrated(key_env);
    }
    app.auth_flow = transition_auth_flow(
        app.auth_flow, "set_logged_in", {"providerId": provider_id, "nextStep": "done"}
    );
    if _picker_state(app) is not None {
        _close_picker(app);
    }
    _push_turn(app, "tool", "logged in to " + provider_id + "; credentials saved to " + path);
    app.dirty = True;
}

impl _open_login_picker(app: LiveShell, provider_arg: str = "") -> str {
    if provider_arg == "cancel" {
        _cancel_login(app);
        return "";
    }
    if provider_arg == "openai new" {
        _start_openai_login(app, True);
        return "";
    }
    entries = _login_provider_entries();
    rows: list[str] = list(entries.get("rows", []));
    if provider_arg {
        if provider_arg not in PROVIDER_ROUTES {
            return "unknown login provider: " + provider_arg;
        }
        app.auth_flow = initial_auth_flow_state();
        if not _open_picker(app, "LOGIN", [], []) {
            return "login unavailable (overlay busy)";
        }
        _picker_state(app)["providerId"] = provider_arg;
        app.auth_data = entries.get("stored", {});
        _start_login_provider(app, provider_arg);
        return "";
    }
    ids: list[str] = list(entries.get("ids", []));
    if not rows {
        return "no interactive providers available";
    }
    if not _open_picker(app, "LOGIN", rows, ids) {
        return "login unavailable (overlay busy)";
    }
    app.auth_data = entries.get("stored", {});
    app.auth_flow = transition_auth_flow(
        initial_auth_flow_state(),
        "open_provider_picker",
        {
            "providers": [
                {
                    "id": ids[i],
                    "displayName": ids[i],
                    "authType": "api_key",
                    "configured": False,
                    "modelCount": 0,
                }
                for i in range(len(ids))
            ],
        },
    );
    app.dirty = True;
    return "";
}

impl _open_resume_picker(app: LiveShell) -> str {
    rows = list_sessions(os.getcwd());
    if not rows {
        return "no saved sessions";
    }
    labels: list[str] = [];
    ids: list[str] = [];
    for row in rows[:20] {
        sid = str(row.get("id", ""));
        sname = str(row.get("name", ""));
        labels.append(sid[:18] + "  " + sname[:38]);
        ids.append(sid);
    }
    opened = _open_picker(app, "RESUME SESSION", labels, ids);
    if not opened {
        return "picker unavailable (overlay busy)";
    }
    return "";
}

impl _task_picker_entries(cwd: str) -> dict[str, any] {
    tasks = load_tasks(cwd);
    if not tasks {
        return {"rows": ["No tasks yet."], "ids": ["__header__"]};
    }
    counts = task_counts(tasks);
    total: int = int(counts["pending"]) + int(counts["in_progress"]) + int(counts["completed"]);
    ratio: float = float(counts["completed"]) / float(total) if total else 0.0;
    rows: list[str] = [
        str(total)
            + " tasks  "
            + _meter(ratio, 14)
            + "  "
            + str(counts["completed"])
            + "/"
            + str(total)
            + " done",
    ];
    ids: list[str] = ["__header__"];
    idx = 0;
    for ln in format_tasks_list(tasks).split("\n") {
        rows.append(ln);
        if idx >= 2 {
            ids.append(str(idx - 2));
        } else {
            ids.append("__header__");
        }
        idx += 1;
    }
    return {"rows": rows, "ids": ids};
}

impl _checkpoint_picker_entries(cwd: str) -> dict[str, any] {
    items = list_checkpoints(cwd);
    rows: list[str] = [];
    ids: list[str] = [];
    for item in items[:20] {
        rows.append(format_checkpoint_overlay_row(item));
        ids.append(str(item.get("name", "")));
    }
    return {"rows": rows, "ids": ids};
}

impl _open_skills_picker(app: LiveShell) -> str {
    skills: list[dict[str, any]] = [];
    try {
        skills = list(cached_skills());
    } except Exception as e {
        return "ERROR: failed to load skills: " + str(e)[:80];
    }
    entries = _skills_picker_entries(skills);
    ids: list[str] = list(entries["ids"]);
    selectable = False;
    for rid in ids {
        if str(rid) != "__header__" {
            selectable = True;
            break;
        }
    }
    if not selectable {
        return str(entries["rows"][0]) if entries["rows"] else "no skills found";
    }
    rows: list[str] = list(entries["rows"]);
    opened = _open_picker(app, "SKILLS", rows, ids);
    if not opened {
        return "picker unavailable (overlay busy)";
    }
    return "";
}

impl _open_tasks_picker(app: LiveShell) -> str {
    entries = _task_picker_entries(os.getcwd());
    opened = _open_picker(app, "TASKS", entries["rows"], entries["ids"]);
    if not opened {
        return "picker unavailable (overlay busy)";
    }
    return "";
}

impl _open_checkpoints_picker(app: LiveShell) -> str {
    entries = _checkpoint_picker_entries(os.getcwd());
    if not entries["rows"] {
        return "no checkpoints yet (/checkpoint NAME to create one)";
    }
    opened = _open_picker(app, "CHECKPOINTS", entries["rows"], entries["ids"]);
    if not opened {
        return "picker unavailable (overlay busy)";
    }
    return "";
}

impl _create_checkpoint_now(app: LiveShell, name: str) -> str {
    cwd = os.getcwd();
    hist = get_history();
    try {
        active_model = get_model();
        meta = create_checkpoint(cwd, hist, provider_for(active_model), active_model, name=name);
    } except Exception as e {
        return "ERROR: checkpoint failed: " + str(e);
    }
    files_changed: any = meta.get("filesChanged", []);
    n_files = len(files_changed) if isinstance(files_changed, list) else 0;
    app.dirty = True;
    return (
        "checkpoint '"
        + str(meta.get("name", name))
        + "' saved ("
        + str(len(hist))
        + " msgs, "
        + str(n_files)
        + " files)"
    );
}

impl _restore_checkpoint(app: LiveShell, name: str) -> str {
    cwd = os.getcwd();
    try {
        payload: any = load_checkpoint(cwd, name);
    } except Exception as e {
        return "ERROR: cannot load checkpoint '" + name + "': " + str(e);
    }
    conv: any = payload.get("conversation") if isinstance(payload, dict) else None;
    msgs: any = conv.get("messages", []) if isinstance(conv, dict) else [];
    if not isinstance(msgs, list) {
        msgs = [];
    }
    note = "";
    files: any = payload.get("fileSnapshots", {}) if isinstance(payload, dict) else {};
    if isinstance(files, dict) and files {
        try {
            restore_checkpoint_files(cwd, files);
            note = ", " + str(len(files)) + " files restored";
        } except Exception as e {
            note = ", FILE RESTORE FAILED: " + str(e).split("\n")[0][:80];
        }
    }
    restore_history(msgs as list[dict[str, any]]);
    _show_history(app, msgs as list[dict[str, any]]);
    return "checkpoint '" + name + "' restored (" + str(len(msgs)) + " msgs" + note + ")";
}

impl _tick_login(app: LiveShell) {
    while True {
        event = poll_login();
        if not event {
            return;
        }
        kind = str(event.get("kind", ""));
        if kind == "claude_browser" {
            _push_turn(
                app,
                "tool",
                "Continue with Claude in your browser: "
                    + str(event["url"])
                    + "\nThen paste the full redirect address (or code#state) here and press Enter. /login cancel aborts.",
            );
        } elif kind == "callback_received" {
            _push_turn(app, "tool", "Sign-in response received; finishing sign-in…");
        } elif kind == "callback_rejected" {
            _push_turn(app, "tool", str(event["message"]));
        } elif kind == "claude_success" {
            _close_picker(app);
            app.auth_flow = transition_auth_flow(
                app.auth_flow, "set_logged_in", {"providerId": "anthropic"}
            );
            warm_model_catalog();
            _push_turn(app, "tool", "Signed in with Claude. Choose an anthropic/ model with /model.");
        } elif kind == "browser" {
            if event.get("listening") {
                note = "\nIf the browser runs elsewhere (SSH/remote) and its page fails to load, copy the full http://localhost:…/auth/callback address from its address bar, paste it here and press Enter.";
            } else {
                note = "\nPorts 1455 and 1457 are busy, so Jackal cannot receive the browser response automatically. After approving, the browser page will fail to load: copy the full http://localhost:…/auth/callback address from its address bar, paste it here and press Enter.";
            }
            _push_turn(
                app,
                "tool",
                "Continue with ChatGPT in your browser: " + str(event["url"]) + note,
            );
        } elif kind == "success" {
            if _picker_state(app) is not None
                and str(_picker_state(app).get("title", "")) == "LOGIN" {
                _close_picker(app);
            }
            app.auth_flow = transition_auth_flow(
                app.auth_flow, "set_logged_in", {"providerId": "openai"}
            );
            invalidate_openai_catalog();
            warm_model_catalog();
            _push_turn(
                app,
                "tool",
                "Signed in with ChatGPT. Use /model to choose an account model; /login openai new adds another account.",
            );
        } elif kind == "logout" {
            invalidate_openai_catalog();
            _push_turn(app, "tool", str(event["message"]));
        } elif kind == "error" {
            _login_error(app, str(event["message"]));
        }
        app.dirty = True;
    }
}
