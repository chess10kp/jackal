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
    if cmd in ("/fuse", "/worktree", "/commit") {
        handlers: dict[str, any] = {
            "/fuse": fusion_command,
            "/worktree": worktree_command,
            "/commit": commit_command,
        };
        return {"message": handlers[cmd](plugins.cwd or os.getcwd(), line)};
    }
    if cmd not in ("/tree", "/fork", "/branch", "/clone", "/label") {
        return None;
    }
    if plugins.turn is not None {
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
    return plugins.turn is not None and plugins.turn.cancel();
}
