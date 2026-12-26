impl create_live_shell(term: Terminal | None = None) -> LiveShell {
    host: Terminal = ProcessTerminal();
    cols: int = 80;
    rows: int = 24;
    if term is None {
        (cols, rows) = read_terminal_size(80, 24);
        host.columns = cols;
        host.rows = rows;
    } else {
        host = term;
        (cols, rows) = term.size();
    }
    handle = create_session();
    session = handle.session;
    shell = build_main_shell(session);
    install_shell_contracts(session, shell, "live.transcript");
    proj = bind_transcript(
        shell.transcript, "live.transcript", width=max(12, cols - 2), height=max(4, rows - 4)
    );
    set_follow_tail(proj, True);
    renderer = create_renderer(cols, rows);
    app = LiveShell(
        session=session,
        shell=shell,
        proj=proj,
        renderer=renderer,
        term=host,
        normalizer=InputNormalizer(),
        columns=cols,
        rows=rows,
    );
    _install_layout(app);
    return app;
}

impl boot_tui(term: Terminal | None = None) -> LiveShell {
    booted: bool = False;
    try {
        session_boot(interactive_ui=True);
        booted = True;
    } except Exception {}
    _hydrate_auth_environment();
    pruned_pi: list[str] = [];
    try {
        pruned_pi = prune_duplicate_credentials();
    } except Exception {
        pruned_pi = [];
    }
    try {
        import_pi_accounts();
    } except Exception {}
    try {
        app = create_live_shell(term);
    } except Exception as e {
        if booted {
            session_dispose();
        }
        raise e;
    }
    app.session_booted = booted;
    app.cmd_q = queue.Queue();
    if booted {
        plugins.tree_updates = app.cmd_q;
        def approve_once(name: str, args: dict[str, any]) -> bool {
            done = threading.Event();
            request: dict[str, any] = {
                "method": "permission", "title": "Allow once?",
                "message": json.dumps(name) + " " + json.dumps(args),
                "decision": done, "allowed": False
            };
            cancel = plugins.active_cancel;
            app.permission_request = request;
            try {
                while app.running and not (cancel is not None and cancel.cancelled) {
                    if done.wait(0.1) {
                        return bool(request["allowed"]);
                    }
                }
                return False;
            } finally {
                app.permission_request = None;
            }
        }
        plugins.reg.approve = approve_once;
    }
    if pruned_pi {
        _push_turn(
            app,
            "tool",
            "using pi credentials; dropped duplicate jackal copies: " + ", ".join(pruned_pi),
        );
    }
    try {
        for diag in skills_diagnostics() {
            kind = str(diag.get("type", "warning"));
            if kind == "collision" {
                continue;
            }
            _push_turn(app, "tool", "skill: " + str(diag.get("message", ""))[:160]);
        }
    } except Exception {}
    app.term.start();
    try {
        reset_ext_ui();
    } except Exception {}
    app.term.set_title("Jackal — " + get_model());
    app.dirty = True;
    _render(app);
    try {
        warm_model_catalog();
    } except Exception {}
    return app;
}

impl _sync_ext_title(app: LiveShell) {
    title: str = "";
    try {
        title = ext_title_text();
    } except Exception {
        title = "";
    }
    want: str = "Jackal — " + get_model();
    if title {
        want = title + " — " + get_model();
    }
    if want != app.ext_title_applied {
        app.ext_title_applied = want;
        app.term.set_title(want);
    }
}

impl tui_step(app: LiveShell, poll_timeout_s: float = 0.04) -> bool {
    (cols, rows) = app.term.size();
    if cols != app.columns or rows != app.rows {
        _apply_resize(app, cols, rows);
    }
    raw = app.term.poll_input(poll_timeout_s);
    if app.term.eof {
        app.running = False;
        return False;
    }
    if raw {
        events = app.normalizer.feed(raw);
        _handle_host_events(app, events);
    } elif app.normalizer.buffer == "\x1b" {
        events = app.normalizer.flush_buffer();
        _handle_host_events(app, events);
    }
    _tick_app(app);
    _sync_ext_title(app);
    for notice in drain_mcp_notices() {
        _push_turn(app, "tool", notice);
        app.dirty = True;
    }
    _render(app);
    return app.running;
}

impl shutdown_tui(app: LiveShell) {
    app.running = False;
    try {
        app.term.hide_cursor();
        app.term.stop();
    } except Exception {}
    dispose_session(app.session);
    if app.session_booted {
        app.session_booted = False;
        session_dispose();
    }
}

impl run_tui {
    try {
        app = boot_tui();
    } except ValueError as e {
        print("jackal: " + str(e));
        raise SystemExit(2);
    }
    try {
        while tui_step(app, 0.04) {}
    } except KeyboardInterrupt {
        app.running = False;
    } finally {
        shutdown_tui(app);
    }
}
