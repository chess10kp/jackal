impl get_history -> list[dict[str, any]] {
    return list(history);
}

impl restore_history(msgs: list[dict[str, any]]) {
    history.clear();
    for m in msgs {
        if isinstance(m, dict) {
            history.append(dict(m));
        }
    }
}

impl set_current_session_id(sid: str) {
    if sid != plugins.session_id {
        shutdown_jobs();
    }
    plugins.session_id = sid or new_session_id();
    plugins.session_entries_sent = -1;
}

impl session_action(line: str) -> dict[str, any] | None {
    parts = line.split(None, 2);
    if not parts {
        return None;
    }
    cmd = parts[0];
    if cmd == "/agents" {
        return {"message": agent_sessions_command(session_agent_context(), line)};
    }
    if cmd == "/jobs" {
        return {"message": job_status(parts[1], session_agent_context()) if len(parts) == 2 else jobs_summary()};
    }
    if cmd == "/send" {
        return {"message": send_job_message(parts[1], parts[2], "user", session_agent_context()) if len(parts) == 3 else "usage: /send JOB_ID MESSAGE"};
    }
    if cmd == "/cancel" {
        return {"message": cancel_job(parts[1], session_agent_context()) if len(parts) == 2 else "usage: /cancel JOB_ID"};
    }
    if cmd == "/settings" {
        return {"message": settings_command(line)};
    }
    if cmd == "/permissions" {
        return {"message": permissions_summary(plugins.reg.policy)};
    }
    if cmd in ("/fuse", "/package", "/worktree", "/commit") {
        handlers: dict[str, any] = {
            "/fuse": fusion_command,
            "/package": package_command,
            "/worktree": worktree_command,
            "/commit": commit_command,
        };
        return {"message": handlers[cmd](plugins.cwd or os.getcwd(), line)};
    }
    if cmd not in ("/tree", "/fork", "/branch", "/clone", "/label") {
        return None;
    }
    if plugins.turn_active {
        return {"message": "finish or interrupt the current turn before changing branches"};
    }
    result = session_tree_command(plugins.cwd or os.getcwd(), plugins.session_id, line, get_history());
    if "history" in result {
        restore_history(result["history"]);
        set_current_session_id(str(result.get("session_id", plugins.session_id)));
    }
    return result;
}

impl cancel_active_turn -> bool {
    c = plugins.active_cancel;
    if c is not None and not c.cancelled {
        c.cancelled = True;
        return True;
    }
    return False;
}

impl list_commands -> dict[str, any] {
    b = plugins.bridge;
    if b is not None {
        plugins.commands = dict((b as PluginBridge).commands);
    }
    return dict(plugins.commands);
}

impl run_command(name: str, args: str = "") -> str {
    bridge = plugins.bridge;
    if bridge is None {
        return f"ERROR: no plugin host running (command /{name} unavailable)";
    }
    res: dict[str, any] = invoke_command(bridge as PluginBridge, name, args);
    _apply_pending_model_requests();
    lines: list[str] = [];
    for note in res.get("notifications", []) or [] {
        lines.append(str(note));
    }
    if res.get("ok") {
        result_s = str(res.get("result", ""));
        if result_s {
            lines.append(result_s);
        }
    } else {
        lines.append("ERROR: " + str(res.get("error", "command failed")));
    }
    return "\n".join(lines);
}

impl run_extension_shortcut(key: str) -> str {
    bridge = plugins.bridge;
    if bridge is None {
        return f"ERROR: no plugin host running (shortcut {key} unavailable)";
    }
    res: dict[str, any] = invoke_shortcut(bridge as PluginBridge, key);
    _apply_pending_model_requests();
    lines: list[str] = [];
    for note in res.get("notifications", []) or [] {
        lines.append(str(note));
    }
    if res.get("ok") {
        result_s = str(res.get("result", ""));
        if result_s {
            lines.append(result_s);
        }
    } else {
        lines.append("ERROR: " + str(res.get("error", "shortcut failed")));
    }
    return "\n".join(lines);
}

impl list_extension_shortcuts -> dict[str, any] {
    return list_shortcuts(plugins.bridge);
}

impl list_extension_labels -> dict[str, any] {
    return list_labels(plugins.bridge);
}

impl extension_tree_action(line: str) -> dict[str, any] {
    if not (line.startswith("/tree ") or line.startswith("/fork ")) {
        return {"message": "Expected a tree entry ID"};
    }
    action = session_action(line);
    if action is None or "history" not in action {
        return action or {"message": "Session navigation failed"};
    }
    if plugins.tree_updates is not None {
        plugins.tree_updates.put(("tree", {"history": action["history"], "editor": action.get("editor", "")}));
    }
    action["ctx_static"] = bridge_ctx_static();
    action["ctx_session"] = bridge_ctx_session();
    action["ctx_live"] = bridge_ctx_live();
    return action;
}
