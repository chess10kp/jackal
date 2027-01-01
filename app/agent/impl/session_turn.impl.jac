impl render_event(kind: str, data: dict[str, any]) {
    out: any = sys.stdout;
    if kind == "chunk" {
        out.write(str(data.get("content", "")));
        out.flush();
    } elif kind == "tool_call" {
        out.write("\n");
        args: any = data.get("args", {});
        parts: list[str] = [];
        for pair in args.items() {
            parts.append(str(pair[0]) + "=" + str(pair[1])[:40]);
        }
        out.write(f"  * {data.get('tool')}({(', '.join(parts))[:120]})\n");
        out.flush();
        bump_tool_count();
    } elif kind == "tool_result" {
        preview = str(data.get("result", ""))[:80].replace("\n", " ");
        out.write(f"    -> {preview}\n");
        out.flush();
    } elif kind == "error" {
        out.write(f"\n[error] {data.get('message')}\n");
        out.flush();
    }
}

impl compaction_cut(msgs: list[dict[str, any]], keep_tail: int, floor: int = 0) -> int {
    cut: int = max(floor, len(msgs) - keep_tail);
    while cut > floor and str(msgs[cut].get("role", "")) == "tool" {
        cut -= 1;
    }
    return cut;
}

impl compact_history(force: bool = False) -> dict[str, any] {
    cwd = plugins.cwd or os.getcwd();
    raw_cfg = load_project_config(cwd);
    cfg = resolve_auto_compact_config(raw_cfg, str(raw_cfg.get("compactStrategy", "")));
    if not force {
        ctx_override: any = None;
        env_max: str = os.environ.get("JACKAL_CONTEXT_MAX", "");
        if env_max.isdigit() {
            ctx_override = int(env_max);
        }
        usage = compute_context_usage(history, ctx_override);
        if not should_auto_compact(usage, cfg) {
            return {"ok": False, "reason": "below threshold"};
        }
    }
    kt: int = int(cfg.get("keepTail", 12));
    if force {
        kt = min(kt, 4);
    }
    floor: int = 1 if history and str(history[0].get("role", "")) == "system" else 0;
    cut: int = compaction_cut(history, kt, floor);
    if cut <= floor {
        return {"ok": False, "reason": "nothing to compact"};
    }
    tokens_before: int = estimate_messages_tokens(history);
    dropped: list[dict[str, any]] = history[floor:cut];
    count_before = len(history);
    summary_text = build_mechanical_summary(dropped);
    strategy = "mechanical";
    if str(cfg.get("strategy", "mechanical")) == "llm" {
        llm_text = summarize_for_compaction(dropped, get_model_state(), get_thinking_level_state());
        if llm_text is not None {
            summary_text = llm_text;
            strategy = "llm";
        }
    }
    compacted: list[dict[str, any]] = [];
    if floor == 1 {
        compacted.append(history[0]);
    }
    compacted.append({"role": "user", "content": summary_text});
    for m in history[cut:] {
        compacted.append(m);
    }
    history.clear();
    for m in compacted {
        history.append(m);
    }
    try {
        note_compaction(summary_text, tokens_before);
    } except Exception {}
    return {"ok": True, "before": count_before, "after": len(history), "strategy": strategy};
}

impl _maybe_auto_compact {
    try {
        compact_history();
    } except Exception {}
}

impl compact_now -> str {
    try {
        res = compact_history(True);
    } except Exception as e {
        return "ERROR: compaction failed: " + str(e);
    }
    if not res.get("ok") {
        return "nothing compacted (" + str(res.get("reason", "")) + ")";
    }
    return (
        "compacted "
        + str(res["before"])
        + " -> "
        + str(res["after"])
        + " messages ("
        + str(res["strategy"])
        + ")"
    );
}

impl _ensure_system_prompt {
    desired: str = append_skills_to_prompt(SYSTEM_PROMPT, cached_skills());
    if not history {
        history.append({"role": "system", "content": desired});
        return;
    }
    seeded: bool = False;
    for i in range(len(history)) {
        if str(history[i].get("role", "")) != "system" {
            continue;
        }
        current: str = str(history[i].get("content", ""));
        if current == SYSTEM_PROMPT or current.startswith(SYSTEM_PROMPT) {
            history[i]["content"] = desired;
        }
        seeded = True;
        break;
    }
    if not seeded {
        history.insert(0, {"role": "system", "content": desired});
    }
}

impl _turn_store -> ConversationStore | None {
    if not is_valid_session_id(plugins.session_id) {
        return None;
    }
    return ConversationStore(cwd=plugins.cwd or os.getcwd(), sid=plugins.session_id);
}

impl recover_interrupted {
    store = _turn_store();
    if store is None {
        return;
    }
    text = store.recover();
    if not text {
        return;
    }
    saved = store.load();
    if saved and history and stable_message(saved[-1]) == stable_message(history[-1]) {
        history.append({"role": "assistant", "content": text, "stopReason": "interrupted"});
        save_session(store.cwd, history, session_id=store.sid);
        store.clear_checkpoint();
    }
}

impl admit_turn(max_iters: int = 0) -> CodingSession {
    if plugins.turn is not None {
        raise ValueError("a turn is already active");
    }
    if max_iters <= 0 {
        max_iters = get_max_turns_state();
    }
    session = CodingSession(
        messages=history, registry=plugins.reg, max_iters=max_iters, store=_turn_store()
    );
    session.begin(steer_with_jobs(take_steering));
    plugins.turn = session;
    return session;
}

impl run_turn(
    message: str, on_event: any = render_event, max_iters: int = 0, session: CodingSession | None = None
) -> str {
    if session is None {
        session = admit_turn(max_iters);
    }
    s = session as CodingSession;
    token = s.active;
    answer = "";
    started = False;
    try {
        if plugins.reg is None {
            session_boot(plugins.session_id, plugins.cwd or os.getcwd());
        }
        if not token.cancelled {
            wait_mcp_ready();
        }
        if token.cancelled {
            if on_event is not None {
                on_event("cancelled", {"phase": "startup", "text": ""});
            }
            return "";
        }
        _ensure_system_prompt();
        pending_reports = take_parent_messages();
        if pending_reports {
            history.append({"role": "user", "content": pending_reports});
        }
        history.append({"role": "user", "content": message});
        _maybe_auto_compact();
        if s.store is not None {
            save_session(plugins.cwd or os.getcwd(), history, session_id=plugins.session_id);
        }
        transport = make_transport(get_model_state(), get_thinking_level_state());
        reset_turn_stats(time.time());
        started = True;
        if plugins.reg is None {
            s.registry = default_registry();
        } else {
            s.registry = plugins.reg;
        }
        answer = s.generate(transport, on_event);
    } finally {
        try {
            if started {
                if on_event is render_event {
                    sys.stdout.write("\n");
                    if show_stats {
                        sys.stdout.write(f"  [{time.time() - _t0:.1f}s - {_n_tools} tools]\n");
                    }
                    sys.stdout.flush();
                } elif on_event is not None {
                    on_event("turn_end", {"secs": time.time() - _t0, "tools": _n_tools});
                }
                try {
                    if not is_valid_session_id(plugins.session_id) {
                        plugins.session_id = new_session_id();
                    }
                    save_session(plugins.cwd or os.getcwd(), history, session_id=plugins.session_id);
                    if s.store is not None {
                        (s.store as ConversationStore).clear_checkpoint();
                    }
                } except Exception as exc {
                    if on_event is not None {
                        on_event("error", {"message": "Session save failed: " + str(exc)});
                    } else {
                        raise exc;
                    }
                }
            }
        } finally {
            s.active = None;
            if plugins.turn is s {
                plugins.turn = None;
            }
        }
    }
    if answer and not s.failure and on_event is not None {
        on_event("message", {"role": "assistant", "content": answer});
    }
    return answer;
}
