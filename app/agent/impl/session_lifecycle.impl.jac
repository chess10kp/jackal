impl session_boot(sid: str = "", cwd: str = "") {
    plugins.session_id = sid or new_session_id();
    plugins.cwd = cwd or os.getcwd();
    clear_turn_inputs();
    plugins.reg = native_tools(session_agent_context());
    refresh_skills();
    plugins.mcp_status.clear();
    plugins.mcp_notices.clear();
    plugins.mcp_specs.clear();
    plugins.mcp_read_only.clear();
    plugins.mcp_owned.clear();
    try {
        _attach_mcp_servers();
    } except Exception {}
    _load_model_prefs();
    apply_settings();
}

impl session_dispose {
    clear_turn_inputs();
    shutdown_jobs();
    stop_language_servers();
    for (_mc_name, mc) in plugins.mcp_clients.items() {
        try {
            mcp_stop(mc);
        } except Exception {}
    }
    plugins.mcp_clients.clear();
    plugins.mcp_tools = 0;
    plugins.mcp_status.clear();
    plugins.mcp_notices.clear();
    plugins.mcp_specs.clear();
    plugins.mcp_read_only.clear();
    plugins.mcp_owned.clear();
    plugins.reg = None;
}
