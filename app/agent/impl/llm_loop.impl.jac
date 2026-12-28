impl _tool_defs(specs: list[ToolSpec]) -> list[dict[str, any]] {
    defs: list[dict[str, any]] = [];
    for s in specs {
        defs.append({
            "type": "function",
            "function": {"name": s.name, "description": s.description, "parameters": s.parameters},
        });
    }
    return defs;
}

impl _find_spec(specs: list[ToolSpec], name: str) -> ToolSpec | None {
    for s in specs {
        if s.name == name {
            return s;
        }
    }
    return None;
}

impl _is_transient_error(message: str) -> bool {
    lowered = message.lower();
    for marker in [
        "429",
        "500",
        "502",
        "503",
        "504",
        "timeout",
        "timed out",
        "connection",
        "temporarily unavailable",
    ] {
        if marker in lowered {
            return True;
        }
    }
    return False;
}

impl _cap_tool_result(result: any) -> str {
    text = str(result);
    if len(text) > MAX_TOOL_RESULT {
        return text[:MAX_TOOL_RESULT] + "\n... [tool result truncated]";
    }
    return text;
}

impl _fixes_enabled -> bool {
    return os.environ.get("JACKAL_WEAK_FIXES", "") in ["1", "true", "on"];
}

impl _mask_old_tool_results(messages: list[dict[str, any]], keep: int = 4) -> list[dict[str, any]] {
    idxs: list[int] = [];
    for k in range(len(messages)) {
        if messages[k].get("role") == "tool" {
            idxs.append(k);
        }
    }
    if len(idxs) <= keep {
        return messages;
    }
    old = set(idxs[:len(idxs) - keep]);
    out: list[dict[str, any]] = [];
    for k in range(len(messages)) {
        m = messages[k];
        if k in old and len(str(m.get("content", ""))) > 200 {
            out.append({
                "role": "tool",
                "tool_call_id": m.get("tool_call_id", ""),
                "content": "[old tool output omitted: " + str(len(str(m.get("content", "")))) + " chars]",
            });
        } else {
            out.append(m);
        }
    }
    return out;
}

impl _notify_message_end(bridge: any, message: dict[str, any]) {
    if bridge is None {
        return;
    }
    try {
        fire_hook(bridge as PluginBridge, "message_end", {"message": message});
    } except Exception {}
}

impl _notify_message_start(bridge: any, message: dict[str, any]) {
    if bridge is None {
        return;
    }
    try {
        fire_hook(bridge as PluginBridge, "message_start", {"message": message});
    } except Exception {}
}

impl _append_message(messages: list[dict[str, any]], message: dict[str, any], bridge: any) {
    _notify_message_start(bridge, message);
    messages.append(message);
}

impl react_loop(
    messages: list[dict[str, any]],
    specs: list[ToolSpec],
    transport: Transport,
    on_event: any,
    max_iters: int = 30,
    reg: ToolRegistry | None = None,
    bridge: any = None,
    max_retries: int = 2,
    cancel: TurnCancel | None = None,
) -> str {
    def _is_cancelled -> bool {
        return cancel is not None and cancel.cancelled;
    }
    active_specs = as_tool_specs(reg) if reg is not None else specs;
    spec_policy = load_permissions() if reg is None else None;
    defs = _tool_defs(active_specs);
    fixes = _fixes_enabled();
    packet = "";
    seen_calls: dict[str, int] = {};
    for turn in range(max_iters) {
        text = "";
        tool_calls: list[dict[str, any]] = [];
        retries = 0;
        while True {
            stream_error = "";
            text = "";
            tool_calls = [];
            call_messages: list[dict[str, any]] = messages;
            if bridge is not None {
                try {
                    call_messages = context_gate(bridge as PluginBridge, messages);
                } except Exception {
                    call_messages = messages;
                }
            }
            if turn == 0 and retries == 0 and _find_spec(active_specs, "run_command") is not None {
                packet = preflight_context(get_tool_workspace() or os.getcwd(), call_messages);
            }
            if fixes {
                call_messages = _mask_old_tool_results(call_messages);
            }
            gen: any = transport.stream(with_preflight(call_messages, packet), defs);
            aborted = False;
            try {
                for chunk_obj in gen {
                    if _is_cancelled() {
                        aborted = True;
                        break;
                    }
                    c: any = chunk_obj;
                    if "error" in c {
                        stream_error = str(c["error"]);
                        break;
                    }
                    piece: any = c.get("content");
                    if piece {
                        text = text + str(piece);
                        on_event("chunk", {"content": str(piece)});
                    }
                    if "usage" in c {
                        on_event("usage", {"usage": c["usage"]});
                    }
                    if "tool_calls" in c {
                        tool_calls = c["tool_calls"];
                    }
                }
            } except Exception as e {
                stream_error = str(e);
            } finally {
                try {
                    gen.close();
                } except AttributeError {}
            }
            if aborted {
                on_event("cancelled", {"phase": "streaming", "text": text});
                return text;
            }
            if not stream_error {
                break;
            }
            if retries < max_retries and _is_transient_error(stream_error) {
                retries += 1;
                on_event(
                    "retry",
                    {"attempt": retries, "max_retries": max_retries, "message": stream_error},
                );
                pause(0.1 * retries);
                continue;
            }
            on_event("error", {"message": stream_error});
            return text;
        }
        if not tool_calls {
            final_msg: dict[str, any] = {"role": "assistant", "content": text};
            _append_message(messages, final_msg, bridge);
            _notify_message_end(bridge, final_msg);
            return text;
        }
        tc_msg: dict[str, any] = {"role": "assistant", "content": text, "tool_calls": tool_calls};
        _append_message(messages, tc_msg, bridge);
        _notify_message_end(bridge, tc_msg);
        def _cancelled_msg(call_id: str) {
            messages.append({"role": "tool", "tool_call_id": call_id, "content": "ERROR: cancelled by user"});
        }
        def _prepare(cl: any) -> dict[str, any] {
            call_id = str(cl.get("id", ""));
            if _is_cancelled() {
                return {"id": call_id, "cancelled": True};
            }
            fn: any = cl.get("function", {});
            name = str(fn.get("name", ""));
            raw: any = fn.get("arguments") or "{}";
            try {
                decoded: any = json.loads(raw);
                args: dict[str, any] = decoded if isinstance(decoded, dict) else {};
            } except ValueError {
                args: dict[str, any] = {};
            }
            on_event("tool_call", {"tool": name, "args": args, "tool_call_id": call_id});
            gate: dict[str, any] = {"blocked": False, "reason": "", "terminate": False};
            if bridge is not None {
                try {
                    g = tool_call_gate(bridge as PluginBridge, name, args);
                    gated_args: any = g.get("args");
                    if isinstance(gated_args, dict) {
                        args = gated_args;
                    }
                    gate = {
                        "blocked": bool(g.get("blocked", False)),
                        "reason": str(g.get("reason", "")),
                        "terminate": bool(g.get("terminate", False)),
                    };
                } except Exception {
                    gate = {"blocked": False, "reason": "", "terminate": False};
                }
            }
            if _is_cancelled() {
                return {"id": call_id, "cancelled": True};
            }
            call_key = name + ":" + json.dumps(args, sort_keys=True);
            seen_calls[call_key] = seen_calls.get(call_key, 0) + 1;
            if fixes and not gate["blocked"] and seen_calls[call_key] > 2 {
                gate["blocked"] = True;
                gate["reason"] = "you already made this exact call " + str(seen_calls[call_key] - 1) + " times with the same arguments. Do not repeat it; change your approach or finish.";
            }
            return {"id": call_id, "cancelled": False, "name": name, "args": args, "gate": gate};
        }
        def _execute(p: dict[str, any]) -> any {
            gate: any = p["gate"];
            name: str = p["name"];
            args: any = p["args"];
            if gate["blocked"] {
                reason = gate["reason"];
                return f"ERROR: blocked by extension: {reason}" if reason else "ERROR: blocked by extension";
            }
            if _is_cancelled() {
                p["skipped"] = True;
                return None;
            }
            previous_cancel: any = getattr(_TOOL_SCOPE, "cancel", None);
            _TOOL_SCOPE.cancel = cancel;
            try {
                if reg is not None {
                    return invoke(reg, name, args, bridge);
                }
                spec = _find_spec(specs, name);
                if spec is None or spec.handler is None {
                    return f"ERROR: unknown tool {name}";
                }
                if spec_policy is not None {
                    denied = permission_error(spec_policy, name, args);
                    if denied {
                        return denied;
                    }
                }
                return spec.handler(args);
            } except Exception as e {
                return f"ERROR: {e}";
            } finally {
                _TOOL_SCOPE.cancel = previous_cancel;
            }
        }
        terminated = False;
        for group in _parallel_groups(tool_calls) {
            preps: list[dict[str, any]] = [];
            for call in group {
                if terminated {
                    preps.append({"id": str(call.get("id", "")), "cancelled": True});
                    continue;
                }
                prepared = _prepare(call);
                preps.append(prepared);
                if not prepared["cancelled"] {
                    decision: any = prepared["gate"];
                    terminated = bool(decision["blocked"] and decision["terminate"]);
                }
            }
            runnable = [p for p in preps if not p["cancelled"]];
            if len(runnable) > 1 {
                workspace = get_tool_workspace();
                def _worker(p: dict[str, any]) -> any {
                    previous = set_tool_workspace(workspace);
                    try {
                        return _execute(p);
                    } finally {
                        set_tool_workspace(previous);
                    }
                }
                waiting: list[dict[str, any]] = list(runnable);
                failures: list[Exception] = [];
                def _drain {
                    while waiting {
                        p = waiting.pop(0);
                        try {
                            p["result"] = _worker(p);
                        } except Exception as e {
                            failures.append(e);
                        }
                    }
                }
                helpers = [
                    start_session_thread(_drain, (), "jackal-tool")
                    for _ in range(min(MAX_PARALLEL_TOOLS, len(runnable)))
                ];
                for helper in helpers {
                    join_thread(helper);
                }
                if failures {
                    raise failures[0];
                }
            } else {
                for p in runnable {
                    p["result"] = _execute(p);
                }
            }
            for p in preps {
                if p["cancelled"] or p.get("skipped", False) {
                    _cancelled_msg(p["id"]);
                    continue;
                }
                name = p["name"];
                gate = p["gate"];
                safe_result = _cap_tool_result(p["result"]);
                if bridge is not None and not gate["blocked"] {
                    try {
                        rg = tool_result_gate(bridge as PluginBridge, name, p["args"], safe_result);
                        safe_result = str(rg.get("result", safe_result));
                    } except Exception {}
                }
                on_event("tool_result", {"tool": name, "result": safe_result, "tool_call_id": p["id"]});
                messages.append({"role": "tool", "tool_call_id": p["id"], "content": safe_result});
                if gate["blocked"] and gate["terminate"] {
                    on_event("error", {"message": f"terminated by extension: {gate['reason']}"});
                }
            }
        }
        if terminated {
            return "";
        }
        if _is_cancelled() {
            on_event("cancelled", {"phase": "tool", "text": text});
            return text;
        }
        steer_fn: any = cancel.steer if cancel is not None else None;
        if steer_fn is not None and turn + 1 < max_iters {
            steer_text = str(steer_fn());
            if steer_text {
                messages.append({"role": "user", "content": steer_text});
                on_event("steering", {"text": steer_text});
            }
        }
    }
    on_event("loop_limit", {"max_iters": max_iters, "iterations": max_iters});
    return "";
}

impl _is_parallel_safe(name: str) -> bool {
    return name in PARALLEL_SAFE_TOOLS;
}

impl _call_name(call: any) -> str {
    fn: any = call.get("function", {}) if isinstance(call, dict) else {};
    return str(fn.get("name", "")) if isinstance(fn, dict) else "";
}

impl _parallel_groups(tool_calls: list[dict[str, any]]) -> list[list[dict[str, any]]] {
    groups: list[list[dict[str, any]]] = [];
    run: list[dict[str, any]] = [];
    for call in tool_calls {
        if _is_parallel_safe(_call_name(call)) {
            run.append(call);
            continue;
        }
        if run {
            groups.append(run);
            run = [];
        }
        groups.append([call]);
    }
    if run {
        groups.append(run);
    }
    return groups;
}
