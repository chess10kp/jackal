import os;

impl current_mode -> str {
    if plugins.session_mode {
        return str(plugins.session_mode);
    }
    if plugins.interactive_ui {
        return "tui";
    }
    return "print";
}

impl _system_prompt_text -> str {
    if history and str(history[0].get("role", "")) == "system" {
        return str(history[0].get("content", ""));
    }
    return "";
}

impl _context_usage_block -> dict[str, any] {
    ctx_max: any = None;
    env_max: str = os.environ.get("JACKAL_CONTEXT_MAX", "");
    if env_max.isdigit() {
        ctx_max = int(env_max);
    }
    usage: dict[str, int] = compute_context_usage(history, ctx_max);
    return {
        "tokens": int(usage.get("used", 0)),
        "contextWindow": int(usage.get("max", 0)),
        "percent": int(usage.get("percent", 0)),
    };
}

impl theme_state -> dict[str, any] {
    snap: dict[str, any] = ext_ui_snapshot();
    theme: any = snap.get("theme", {});
    return theme if isinstance(theme, dict) else {};
}

impl bridge_ctx_static -> dict[str, any] {
    return {
        "cwd": plugins.cwd or os.getcwd(),
        "has_ui": bool(plugins.interactive_ui),
        "mode": current_mode(),
        "project_trusted": bool(plugins.project_trusted),
        "system_prompt": _system_prompt_text(),
        "theme": theme_state(),
    };
}

impl bridge_ctx_session -> dict[str, any] {
    snap: dict[str, any] = session_snapshot(
        plugins.cwd or os.getcwd(),
        plugins.session_id,
        history,
        str(plugins.session_name),
        get_model_state(),
    );
    entries: any = snap.get("entries", []);
    count: int = len(entries) if isinstance(entries, list) else 0;
    plugins.session_entries_sent = count;
    return snap;
}

impl bridge_ctx_session_dirty -> dict[str, any] {
    snap: dict[str, any] = session_snapshot(
        plugins.cwd or os.getcwd(),
        plugins.session_id,
        history,
        str(plugins.session_name),
        get_model_state(),
    );
    entries: any = snap.get("entries", []);
    count: int = len(entries) if isinstance(entries, list) else 0;
    if count == plugins.session_entries_sent {
        return {};
    }
    plugins.session_entries_sent = count;
    return snap;
}

impl session_name -> str {
    return str(plugins.session_name);
}

impl set_session_name_state(name: str) {
    plugins.session_name = str(name);
}

impl bridge_ctx_live -> dict[str, any] {
    pending: int = len(plugins.prompt_queue);
    return {
        "model": get_model_state(),
        "thinking_level": get_thinking_level_state(),
        "scoped_models": [],
        "is_idle": not plugins.turn_active,
        "has_pending_messages": pending > 0,
        "context_usage": _context_usage_block(),
    };
}
