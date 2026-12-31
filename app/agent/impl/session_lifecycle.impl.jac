impl _load_skills_boot {
    refresh_skills();
}

impl extensions_status -> ExtensionStatus {
    st = ExtensionStatus(
        phase=plugins.phase,
        loaded=plugins.loaded,
        total=plugins.total,
        ready=plugins.ready,
        detail=plugins.detail,
        t_interactive_s=plugins.t_interactive,
        t_ext_ready_s=plugins.t_ext_ready,
        compat_tier="",
    );
    b = plugins.bridge;
    if b is not None {
        st.compat_tier = b.compat_tier;
    }
    st.label = extensions_label(st);
    return st;
}

impl _resolve_project_trust(bridge: PluginBridge, cwd: str) -> dict[str, any] {
    out: dict[str, any] = {"trusted": False, "source": "undetermined", "remember": False};
    env_decision: any = trust_env_override();
    if env_decision is not None {
        out["trusted"] = bool(env_decision);
        out["source"] = "env";
        return out;
    }
    results: list[dict[str, any]] = [];
    try {
        results = fire_project_trust(bridge, cwd);
    } except Exception {
        results = [];
    }
    for r in results {
        if not isinstance(r, dict) or not r.get("ok") {
            continue;
        }
        verdict: any = r.get("verdict");
        if not isinstance(verdict, dict) {
            continue;
        }
        decision: str = str(verdict.get("trusted", "undecided"));
        if decision == "yes" or decision == "no" {
            trusted: bool = decision == "yes";
            remember: bool = verdict.get("remember") is True;
            if remember {
                remember_trust(cwd, trusted);
            }
            out["trusted"] = trusted;
            out["source"] = "extension:" + str(r.get("extension_id", ""));
            out["remember"] = remember;
            return out;
        }
    }
    stored: any = stored_trust_decision(cwd);
    if isinstance(stored, bool) {
        out["trusted"] = stored;
        out["source"] = "trust.json";
        return out;
    }
    fallback: str = default_project_trust();
    if fallback == "always" {
        out["trusted"] = True;
        out["source"] = "default:always";
    } elif fallback == "never" {
        out["trusted"] = False;
        out["source"] = "default:never";
    }
    return out;
}

impl _load_decls(
    bridge: PluginBridge, reg: any, decls: list[ExtensionDecl], base_cwd: str
) -> int {
    loaded: int = 0;
    for d in decls {
        path = resolve_decl_path(d, base_cwd);
        load_extension_path(
            bridge, reg, d.id, path, requires=d.requires, has_ui=plugins.interactive_ui
        );
        plugins.loaded += 1;
        plugins.phase = "loading";
        loaded += 1;
    }
    return loaded;
}

impl _warm_sidecar(base_cwd: str) {
    bridge = plugins.bridge;
    reg = plugins.reg;
    if bridge is None or reg is None {
        plugins.phase = "degraded";
        plugins.detail = "missing bridge/registry";
        plugins.ready = True;
        plugins.t_ext_ready = time.time();
        return;
    }
    try {
        plugins.phase = "starting";
        decls: list[ExtensionDecl] = plugins.decls;
        trusted_decls: list[ExtensionDecl] = [];
        gated_decls: list[ExtensionDecl] = [];
        for d in decls {
            if bool(d.project) {
                gated_decls.append(d);
            } else {
                trusted_decls.append(d);
            }
        }
        plugins.total = len(decls);
        _load_decls(bridge as PluginBridge, reg, trusted_decls, base_cwd);
        trust: dict[str, any] = {"trusted": True, "source": "no-project-extensions"};
        if len(gated_decls) > 0 {
            trust = _resolve_project_trust(bridge as PluginBridge, base_cwd);
        }
        plugins.project_trusted = bool(trust.get("trusted", False));
        plugins.trust_detail = str(trust.get("source", ""));
        if plugins.project_trusted {
            _load_decls(bridge as PluginBridge, reg, gated_decls, base_cwd);
        } elif len(gated_decls) > 0 {
            plugins.resource_notes.append(trust_note(base_cwd));
        }
        plugins.phase = "ready";
        plugins.ready = True;
        plugins.detail = "";
        plugins.t_ext_ready = time.time();
        if not plugins.loaded {
            plugins.bridge = None;
            return;
        }
        plugins.commands.update((bridge as PluginBridge).commands);
        fire_hook(bridge as PluginBridge, "session_start", {"session_id": plugins.session_id});
        discovered: list[any] = fire_hook(
            bridge as PluginBridge, "resources_discover", {"cwd": base_cwd, "reason": "startup"}
        );
        res: dict[str, list[str]] = collect_extension_resources(discovered, base_cwd);
        if len(res["skillPaths"]) > 0 {
            try {
                refresh_skills();
            } except Exception {}
        }
        for note in extension_resource_notes() {
            plugins.resource_notes.append(note);
        }
    } except Exception as e {
        plugins.phase = "degraded";
        plugins.detail = str(e);
        plugins.ready = True;
        plugins.t_ext_ready = time.time();
        b = plugins.bridge;
        if b is not None {
            host_status(b);
        }
    }
}

impl session_boot(
    sid: str = "",
    cwd: str = "",
    decls: list[any] | None = None,
    wait_budget_s: float = 5.0,
    interactive_ui: bool = False,
) -> ExtensionStatus {
    plugins.session_id = sid or new_session_id();
    plugins.session_entries_sent = -1;
    plugins.cwd = cwd or os.getcwd();
    plugins.interactive_ui = interactive_ui;
    plugins.wait_budget_s = wait_budget_s;
    plugins.t_interactive = time.time();
    plugins.t_ext_ready = 0.0;
    plugins.loaded = 0;
    plugins.detail = "";
    plugins.prompt_queue.clear();
    clear_turn_inputs();
    plugins.warm_future = None;

    parsed: list[ExtensionDecl] = [];
    if decls is not None {
        for item in decls {
            if isinstance(item, ExtensionDecl) {
                parsed.append(item);
            } elif isinstance(item, dict) {
                parsed.append(decl_from_dict(item));
            }
        }
    } else {
        parsed = all_extension_decls(plugins.cwd);
    }
    plugins.reg = native_tools(session_agent_context());
    rt = get_tool(plugins.reg, "run_command");
    if rt is not None and rt.handler is not None {
        cell: dict[str, any] = {"fn": rt.handler};

        def _run_command_hooked(args: dict[str, any]) -> str {
            cmd = str(args.get("cmd", ""));
            timeout_raw: any = args.get("timeout_secs", 120);
            timeout_secs = int(timeout_raw) if timeout_raw is not None else 120;
            res = str(cell["fn"]({"cmd": cmd, "timeout_secs": timeout_secs}));
            fire_user_bash(plugins.bridge as PluginBridge | None, cmd, res);
            return res;
        }
        rt.handler = _run_command_hooked;
    }
    _load_skills_boot();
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

    plugins.decls = node_sidecar_decls(parsed);
    plugins.total = len(plugins.decls);
    if plugins.total == 0 {
        plugins.bridge = None;
        plugins.ready = True;
        plugins.phase = "idle";
        plugins.t_ext_ready = plugins.t_interactive;
        return extensions_status();
    }

    plugins.bridge = create_bridge(plugins.session_id);
    plugins.bridge.tree_action = extension_tree_action;
    plugins.ready = False;
    plugins.phase = "starting";
    warm_cwd: str = plugins.cwd;
    plugins.warm_future = start_session_thread(
        _warm_sidecar, (warm_cwd, ), "jackal-warm"
    );
    return extensions_status();
}

impl wait_extensions_ready(timeout_s: float = -1.0) -> ExtensionStatus {
    budget = timeout_s if timeout_s >= 0.0 else plugins.wait_budget_s;
    if plugins.ready and plugins.warm_future is None {
        return extensions_status();
    }
    wf = plugins.warm_future;
    if wf is not None {
        try {
            if budget <= 0.0 and plugins.active_cancel is None {
                join_thread(wf);
            } else {
                deadline = time.monotonic() + budget;
                while not plugins.ready and (budget <= 0.0 or time.monotonic() < deadline) {
                    if plugins.active_cancel is not None and plugins.active_cancel.cancelled {
                        return extensions_status();
                    }
                    pause(0.02);
                }
            }
        } except Exception as e {
            plugins.phase = "degraded";
            plugins.detail = str(e);
            plugins.ready = True;
            if plugins.t_ext_ready <= 0.0 {
                plugins.t_ext_ready = time.time();
            }
        }
    }
    if not plugins.ready {
        plugins.phase = "degraded";
        if not plugins.detail {
            plugins.detail = f"extension wait budget {budget}s expired";
        }
        plugins.ready = True;
        if plugins.t_ext_ready <= 0.0 {
            plugins.t_ext_ready = time.time();
        }
    }
    return extensions_status();
}

impl enqueue_prompt(message: str) -> int {
    plugins.prompt_queue.append(message);
    return len(plugins.prompt_queue);
}

impl drain_prompt_queue -> list[str] {
    out: list[str] = list(plugins.prompt_queue);
    plugins.prompt_queue.clear();
    return out;
}

impl session_dispose {
    clear_turn_inputs();
    shutdown_jobs();
    stop_language_servers();
    wf = plugins.warm_future;
    if wf is not None {
        try {
            join_thread(wf);
        } except Exception {}
        plugins.warm_future = None;
    }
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
    plugins.tree_updates = None;
    b = plugins.bridge;
    if b is not None {
        try {
            fire_hook(b as PluginBridge, "session_shutdown", {});
        } except Exception {}
        dispose_bridge(b as PluginBridge);
        plugins.bridge = None;
    }
    plugins.reg = None;
    plugins.ready = True;
    plugins.phase = "idle";
    plugins.loaded = 0;
    plugins.total = 0;
    plugins.commands.clear();
}
