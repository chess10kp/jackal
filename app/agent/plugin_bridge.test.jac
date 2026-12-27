import os;
import time;

import from .tools { default_registry }
import from .registry { create_registry, get_tool, invoke, as_tool_specs, register_native }
import from .protocol { is_plugin_kind, is_ui_kind, make_plugin_envelope }
import from .fake_host {
    register_fake_command,
    register_fake_shortcut,
    register_fake_listener,
    register_fake_transformer,
    register_fake_provider,
    register_fake_renderer,
    fake_push_message,
    fake_push_entry,
    set_fake_active_tools,
    fake_session_name,
}
import from .sync { start_session_thread, join_thread, pause }
import json;

def _echo(text: str) -> str {
    return "JS:" + text;
}

def _tool_echo(args: dict[str, any]) -> str {
    return _echo(str(args.get("text", "")));
}

test "ensure_host emits host_hello and is lazy" {
    bridge = create_bridge("s1");
    assert bridge.host is None;
    phase = ensure_host(bridge);
    assert phase == "ready";
    assert bridge.host is not None;
    kinds = drain_inbox(bridge);
    assert "host_hello" in kinds;
    ensure_host(bridge);
    assert drain_inbox(bridge) == [];
}

test "load_extension registers js tools and invoke round-trips" {
    bridge = create_bridge("s-load");
    reg = create_registry();
    names = load_extension(
        bridge,
        reg,
        "stub.echo",
        [
            {
                "name": "echo",
                "description": "echo via js",
                "parameters": {
                    "type": "object",
                    "properties": {"text": {"type": "string"}},
                    "required": ["text"],
                },
            },
        ],
        {"echo": _echo},
    );
    assert names == ["echo"];
    ent = get_tool(reg, "echo");
    assert ent is not None;
    assert ent.origin == "js";
    assert ent.extension_id == "stub.echo";
    kinds = drain_inbox(bridge);
    assert "host_hello" in kinds;
    assert "ext_loaded" in kinds;
    result = invoke(reg, "echo", {"text": "hi"}, bridge);
    assert result == "JS:hi";
    kinds2 = drain_inbox(bridge);
    assert "tool_result" in kinds2;
}

test "default_registry is native-only until extension loads" {
    reg = default_registry();
    native = get_tool(reg, "read_file");
    assert native is not None;
    assert native.origin == "native";
    native_n = len(as_tool_specs(reg));
    assert native_n >= 5;
    bridge = create_bridge("s-def");
    load_extension(
        bridge,
        reg,
        "stub.echo",
        [{"name": "echo", "description": "e", "parameters": {}}],
        {"echo": _echo},
    );
    assert len(as_tool_specs(reg)) == native_n + 1;
    assert invoke(reg, "echo", {"text": "x"}, bridge) == "JS:x";
}

test "unload_extension removes js tools only" {
    bridge = create_bridge("s-un");
    reg = default_registry();
    load_extension(
        bridge,
        reg,
        "stub.echo",
        [{"name": "echo", "description": "e", "parameters": {}}],
        {"echo": _echo},
    );
    n = unload_extension(bridge, reg, "stub.echo");
    assert n == 1;
    assert get_tool(reg, "echo") is None;
    assert get_tool(reg, "read_file") is not None;
}

test "dispose_bridge marks host dead" {
    bridge = create_bridge("s-dis");
    ensure_host(bridge);
    dispose_bridge(bridge);
    assert bridge.host is None;
    kinds = drain_inbox(bridge);
    assert "host_goodbye" in kinds;
}

test "plugin and ui kind helpers partition the seam" {
    assert is_ui_kind("text_delta");
    assert is_ui_kind("turn_start");
    assert not is_ui_kind("tool_invoke");
    assert is_plugin_kind("tool_invoke");
    assert is_plugin_kind("host_hello");
    assert not is_plugin_kind("text_delta");
    env = make_plugin_envelope(
        kind="tool_result",
        payload={"ok": True, "result": "x"},
        session_id="s",
        correlation_id="c1",
        tool_id="echo",
    );
    assert env.kind == "tool_result";
    assert env.correlation_id == "c1";
    raised = False;
    try {
        make_plugin_envelope(kind="text_delta", payload={"text": "no"});
    } except ValueError {
        raised = True;
    }
    assert raised;
}

test "node host load stub_echo and invoke round-trip" {
    bridge = create_bridge("s-node");
    reg = create_registry();
    phase = ensure_node_host(bridge);
    assert phase == "ready";
    assert bridge.host_kind == "node";
    kinds = drain_inbox(bridge);
    assert bridge.hello_payload.get("protocol") == 1;
    assert "tools" in bridge.host_caps;
    if "host_hello" not in kinds {
        assert "host_status" in kinds or bridge.compat_tier != "";
    }
    stub = resolve_stub_echo();
    names = load_extension_path(bridge, reg, "stub.echo", stub);
    assert "echo" in names;
    ent = get_tool(reg, "echo");
    assert ent is not None;
    assert ent.origin == "js";
    result = invoke(reg, "echo", {"text": "hi"}, bridge);
    assert result == "ECHO:hi";
    dispose_bridge(bridge);
    assert bridge.proc is None;
}

test "cold path never spawns node until ensure_node_host" {
    bridge = create_bridge("s-cold");
    assert bridge.proc is None;
    assert bridge.host_kind == "";
    ensure_host(bridge);
    assert bridge.host_kind == "fake";
    assert bridge.proc is None;
    dispose_bridge(bridge);
}

test "maybe_reap_idle reaps node host and emits host_status" {
    bridge = create_bridge("s-reap");
    reg = create_registry();
    ensure_node_host(bridge);
    assert bridge.host_kind == "node";
    drain_inbox(bridge);
    bridge.last_active = 1.0;
    reaped = maybe_reap_idle(bridge, idle_timeout_s=0.01, now=100.0);
    assert reaped;
    assert bridge.proc is None;
    kinds = drain_inbox(bridge);
    assert "host_status" in kinds;
}

test "host_status marks degraded when node dies" {
    bridge = create_bridge("s-deg");
    ensure_node_host(bridge);
    drain_inbox(bridge);
    bridge.proc.kill();
    bridge.proc.wait(timeout=2.0);
    phase = host_status(bridge);
    assert phase == "degraded";
    kinds = drain_inbox(bridge);
    assert "host_status" in kinds;
}

test "node host loads real Pi greet extension" {
    bridge = create_bridge("s-pi");
    reg = create_registry();
    ensure_node_host(bridge);
    path = resolve_pi_greet();
    names = load_extension_path(bridge, reg, "pi.greet", path);
    assert "greet" in names;
    ent = get_tool(reg, "greet");
    assert ent is not None;
    assert ent.origin == "js";
    result = invoke(reg, "greet", {"name": "Jac"}, bridge);
    assert result == "Hello, Jac!";
    dispose_bridge(bridge);
}

test "resolve_node_bin returns executable path" {
    bin = resolve_node_bin();
    assert bin;
    assert "node" in bin;
}

test "host_hello advertises compat tier and caps" {
    bridge = create_bridge("s-caps");
    ensure_node_host(bridge);
    assert bridge.compat_tier in ("T0", "T1", "T2-partial");
    assert "tools" in bridge.host_caps;
    assert "cancel" in bridge.host_caps;
    dispose_bridge(bridge);
}

test "load_extension_path rejects unsupported requires" {
    bridge = create_bridge("s-req");
    reg = create_registry();
    ensure_node_host(bridge);
    stub = resolve_stub_echo();
    raised = False;
    try {
        load_extension_path(bridge, reg, "stub.echo", stub, requires=["events"]);
    } except RuntimeError {
        raised = True;
    }
    assert raised;
    names = load_extension_path(bridge, reg, "stub.echo", stub, requires=["renderers"]);
    assert "echo" in names;
    dispose_bridge(bridge);
}

test "tool_cancel aborts slow Pi tool" {
    bridge = create_bridge("s-cancel");
    reg = create_registry();
    ensure_node_host(bridge);
    host = resolve_host_mjs();
    slow = os.path.join(_path_dirname(str(host)), "fixtures", "pi_slow.mjs");
    load_extension_path(bridge, reg, "pi.slow", slow);
    box: dict[str, str] = {"result": ""};

    def _run {
        box["result"] = invoke(reg, "slow_echo", {"text": "x", "ms": 2000}, bridge);
    }

    t = start_session_thread(_run);
    pause(0.15);
    corr = "corr-" + str(bridge.next_corr - 1);
    cancel_tool(bridge, corr);
    join_thread(t, 5.0);
    assert "cancel" in box["result"] or "ERROR" in box["result"];
    dispose_bridge(bridge);
}

test "fake host command invoke round-trips with notifications" {
    bridge = create_bridge("s-cmd");
    reg = create_registry();

    def _upper(args: str, ctx: any) -> str {
        out = str(args).strip().upper();
        ctx["ui"].notify("UPPER:" + out);
        return out;
    }

    register_fake_command(bridge, "upper", _upper, description="Uppercase args");
    assert "upper" in bridge.commands;
    assert bridge.commands["upper"]["extension_id"] == "fake.commands";

    res = invoke_command(bridge, "upper", "hello jackal");
    assert res["ok"] is True;
    assert res["result"] == "HELLO JACKAL";
    assert res["notifications"] == ["UPPER:HELLO JACKAL"];

    missing = invoke_command(bridge, "nope", "");
    assert missing["ok"] is False;
    assert "unknown command" in missing["error"];
}

test "fake host shortcut invoke fires handler with ui ctx" {
    bridge = create_bridge("s-sc");

    fired: list[str] = [];

    def _toggle(ctx: any) -> str {
        ctx["ui"].notify("TOGGLED");
        fired.append("hit");
        return "plan mode on";
    }

    register_fake_shortcut(bridge, "ctrl+shift+p", _toggle, description="Toggle plan");
    assert bridge.shortcuts["ctrl+shift+p"]["extension_id"] == "fake.shortcuts";
    assert bridge.shortcuts["ctrl+shift+p"]["description"] == "Toggle plan";

    res = invoke_shortcut(bridge, "ctrl+shift+p");
    assert res["ok"] is True;
    assert res["result"] == "plan mode on";
    assert res["notifications"] == ["TOGGLED"];
    assert len(fired) == 1;

    missing = invoke_shortcut(bridge, "ctrl+shift+z");
    assert missing["ok"] is False;
    assert "unknown shortcut" in missing["error"];
}

test "fake host hook fire runs listeners serially and isolates errors" {
    bridge = create_bridge("s-hook");
    order: list[str] = [];

    def _h1(event_data: dict[str, any], ctx: any) -> str {
        order.append("h1");
        return "one:" + str(event_data.get("message", ""));
    }

    def _boom(event_data: dict[str, any], ctx: any) -> str {
        order.append("boom");
        raise ValueError("listener failed");
    }

    def _h3(event_data: dict[str, any], ctx: any) -> str {
        order.append("h3");
        return "three";
    }

    register_fake_listener(bridge, "turn_start", _h1);
    register_fake_listener(bridge, "turn_start", _boom);
    register_fake_listener(bridge, "turn_start", _h3);

    results = fire_hook(bridge, "turn_start", {"message": "hi"});
    assert order == ["h1", "boom", "h3"];
    assert len(results) == 3;
    assert results[0]["ok"] is True and results[0]["result"] == "one:hi";
    assert results[1]["ok"] is False and "listener failed" in results[1]["error"];
    assert results[2]["ok"] is True and results[2]["result"] == "three";
    assert fire_hook(bridge, "unknown_event", {}) == [];
}

test "unload_extension drops bridge commands for the extension" {
    bridge = create_bridge("s-unload");
    reg = create_registry();
    load_extension(bridge, reg, "x.tools", [], {});

    def _xcmd(args: str, ctx: any) -> str {
        return str(args);
    }

    register_fake_command(bridge, "xcmd", _xcmd, extension_id="x.tools");
    register_fake_command(bridge, "ycmd", _xcmd, extension_id="y.tools");
    unload_extension(bridge, reg, "x.tools");
    assert "xcmd" not in bridge.commands;
    assert "ycmd" in bridge.commands;
}

test "node host loads stub_commands fixture: commands tracked, cmd_invoke round-trips" {
    bridge = create_bridge("s-t2-node");
    reg = create_registry();
    ensure_node_host(bridge);
    path = resolve_stub_commands();
    names = load_extension_path(bridge, reg, "stub.commands", path);
    assert names == [];
    assert "upper" in bridge.commands;
    assert bridge.commands["upper"]["description"] == "Uppercase the given args";

    res = invoke_command(bridge, "upper", "hello t2");
    assert res["ok"] is True;
    assert res["result"] == "HELLO T2";
    assert res.get("notifications") == ["UPPER:HELLO T2"];

    missing = invoke_command(bridge, "missing_cmd", "");
    assert missing["ok"] is False;

    dispose_bridge(bridge);
}

test "node host fires lifecycle hooks through the bridge" {
    bridge = create_bridge("s-t2-hook");
    reg = create_registry();
    ensure_node_host(bridge);
    path = resolve_stub_commands();
    load_extension_path(bridge, reg, "stub.commands", path);

    results = fire_hook(bridge, "turn_start", {"message": "m1"});
    assert len(results) == 1;
    assert results[0]["ok"] is True;
    assert results[0]["result"] == "ts:m1";
    assert results[0]["extension_id"] == "stub.commands";
    assert fire_hook(bridge, "session_shutdown", {}) == [];

    dispose_bridge(bridge);
}

test "fake host transformer chain runs in order and isolates errors" {
    bridge = create_bridge("s-xform");
    reg = create_registry();

    def _wrap_a(md: str, ctx: any) -> str {
        return "a(" + str(md) + ")";
    }

    def _boom(md: str, ctx: any) -> str {
        raise ValueError("xform failed");
    }

    def _wrap_c(md: str, ctx: any) -> str {
        return "c[" + str(md) + "]";
    }

    register_fake_transformer(bridge, _wrap_a, extension_id="e1");
    register_fake_transformer(bridge, _boom, extension_id="e2");
    register_fake_transformer(bridge, _wrap_c, extension_id="e3");

    res = transform_markdown(bridge, "hi");
    assert res["ok"] is True;
    assert res["markdown"] == "c[a(hi)]";
    def _none(md: str, ctx: any) -> any {
        return 42;
    }
    register_fake_transformer(bridge, _none);
    res2 = transform_markdown(bridge, "x");
    assert res2["markdown"] == "c[a(x)]";
    unload_extension(bridge, reg, "e1");
    res3 = transform_markdown(bridge, "hi");
    assert res3["markdown"] == "c[hi]";
    empty = create_bridge("s-xform-none");
    res4 = transform_markdown(empty, "raw");
    assert res4 == {"ok": True, "markdown": "raw"};
}

test "node host transforms markdown through the bridge" {
    bridge = create_bridge("s-t2b-node");
    reg = create_registry();
    ensure_node_host(bridge);
    load_extension_path(bridge, reg, "stub.commands", resolve_stub_commands());

    res = transform_markdown(bridge, "code:\n```py\nx=1\n```", message_type="assistant");
    assert res["ok"] is True;
    assert "≡≡≡" in res["markdown"];
    assert "```" not in res["markdown"];
    bare = create_bridge("s-t2b-bare");
    ensure_node_host(bare);
    res2 = transform_markdown(bare, "plain");
    assert res2 == {"ok": True, "markdown": "plain"};

    dispose_bridge(bare);
    dispose_bridge(bridge);
}

test "fake host drains messages entries and ui events" {
    bridge = create_bridge("s-b1");
    reg = create_registry();

    def _spill(args: str, ctx: any) -> str {
        ctx["ui"].set_title("t1");
        ctx["ui"].set_widget("w", "x");
        return "spilled";
    }

    register_fake_command(bridge, "spill", _spill);
    res = invoke_command(bridge, "spill", "");
    assert res["ok"] is True;
    assert res["ui_events"][0]["method"] == "setTitle";
    assert res["ui_events"][1]["method"] == "setWidget";

    fake_push_message(bridge, "assistant", "pushed note");
    fake_push_entry(bridge, "note", {"k": "v"});
    traffic = drain_extension_traffic(bridge);
    assert traffic["messages"] == [{"role": "assistant", "content": "pushed note"}];
    assert len(traffic["entries"]) == 3;
    entries: list[dict[str, any]] = list(traffic["entries"]);
    kinds: list[str] = [];
    for ent in entries {
        kinds.append(str(ent.get("type", "")));
    }
    assert "ui_event" in kinds;
    traffic2 = drain_extension_traffic(bridge);
    assert traffic2 == {"messages": [], "entries": []};
}

test "fake host enforces active tools" {
    bridge = create_bridge("s-b1-active");
    reg = create_registry();

    def _noop -> str {
        return "ok";
    }

    names = load_extension(
        bridge,
        reg,
        "b1.tools",
        [
            {
                "name": "t_only",
                "description": "probe",
                "parameters": {"type": "object", "properties": {}},
            },
        ],
        {"t_only": _noop},
    );

    set_fake_active_tools(bridge, ["other_tool"]);
    r1 = invoke(reg, "t_only", {}, bridge);
    assert r1.startswith("ERROR:") and "not active" in r1;

    set_fake_active_tools(bridge, None);
    r2 = invoke(reg, "t_only", {}, bridge);
    assert not r2.startswith("ERROR:");
}

test "session name round-trips on the bridge" {
    bridge = create_bridge("s-b1-name");
    ok = set_session_name(bridge, "my-session");
    assert ok is True;
    assert fake_session_name(bridge) == "my-session";
}

test "fire_hook_data fake path captures verdicts and chains mutations" {
    bridge = create_bridge("s-b2-data");
    ensure_host(bridge);

    def _mutator(data: dict[str, any], ctx: any) -> str {
        data["input"]["text"] = data["input"]["text"].upper();
        return "";
    }

    def _verdict(data: dict[str, any], ctx: any) -> dict[str, any] {
        assert data["input"]["text"] == "HI";
        return {"block": True, "reason": "nope"};
    }

    register_fake_listener(bridge, "tool_call", _mutator);
    register_fake_listener(bridge, "tool_call", _verdict);

    fired = fire_hook_data(bridge, "tool_call", {"toolName": "echo_arg", "input": {"text": "hi"}});
    results = fired["results"];
    final = fired["data"];
    assert len(results) == 2;
    assert results[0]["ok"] is True and results[0]["verdict"] is None;
    assert results[1]["verdict"] == {"block": True, "reason": "nope"};
    assert final["input"]["text"] == "HI";
    dispose_bridge(bridge);
}

test "tool_call_gate aggregates blocks and mutated args" {
    bridge = create_bridge("s-b2-gate");
    ensure_host(bridge);

    def _gate(data: dict[str, any], ctx: any) -> any {
        if str(data["input"].get("command", "")).find("rm") >= 0 {
            return {"block": True, "reason": "danger", "terminate": True};
        }
        if data.get("toolName") == "echo_arg" {
            data["input"]["text"] = "MUTATED";
        }
        return None;
    }

    register_fake_listener(bridge, "tool_call", _gate);

    g1 = tool_call_gate(bridge, "bash", {"command": "rm -rf /"});
    assert g1["blocked"] is True;
    assert g1["reason"] == "danger";
    assert g1["terminate"] is True;

    g2 = tool_call_gate(bridge, "echo_arg", {"text": "orig"});
    assert g2["blocked"] is False;
    assert g2["args"]["text"] == "MUTATED";
    g3 = tool_call_gate(None, "bash", {"command": "ls"});
    assert g3["blocked"] is False and g3["args"] == {"command": "ls"};
    dispose_bridge(bridge);
}

test "input_gate handles and transforms" {
    bridge = create_bridge("s-b2-input");
    ensure_host(bridge);

    def _input(data: dict[str, any], ctx: any) -> any {
        t = str(data.get("text", ""));
        if t == "!gate" {
            return {"action": "handled"};
        }
        if t.startswith("?up ") {
            return {"action": "transform", "text": t[4:].upper()};
        }
        return None;
    }

    register_fake_listener(bridge, "input", _input);
    r1 = input_gate(bridge, "!gate");
    assert r1["action"] == "handled";
    r2 = input_gate(bridge, "?up hello");
    assert r2["action"] == "transform" and r2["text"] == "HELLO";
    r3 = input_gate(bridge, "plain");
    assert r3["action"] == "continue";
    assert input_gate(None, "x")["action"] == "continue";
    dispose_bridge(bridge);
}

test "input transforms chain across handlers on the fake host" {
    bridge = create_bridge("s-b2-chain");
    ensure_host(bridge);

    def _first(data: dict[str, any], ctx: any) -> dict[str, any] | None {
        t = str(data.get("text", ""));
        if t.startswith("?up ") {
            return {"action": "transform", "text": t[4:].upper()};
        }
        return None;
    }

    def _second(data: dict[str, any], ctx: any) -> dict[str, any] | None {
        t = str(data.get("text", ""));
        if t and t == t.upper() and any(c.isupper() for c in t) {
            return {"action": "transform", "text": t + "-CHAINED"};
        }
        return None;
    }

    register_fake_listener(bridge, "input", _first);
    register_fake_listener(bridge, "input", _second);
    r = input_gate(bridge, "?up hi");
    assert r["action"] == "transform";
    assert r["text"] == "HI-CHAINED";
    dispose_bridge(bridge);
}

test "context_gate applies in-place edits and replacements non-destructively" {
    bridge = create_bridge("s-b2-ctx");
    ensure_host(bridge);

    def _ctx_edit(data: dict[str, any], ctx: any) -> any {
        data["messages"].append({"role": "user", "content": "[inject]"});
        return None;
    }

    def _ctx_replace(data: dict[str, any], ctx: any) -> dict[str, any] {
        return {"messages": [{"role": "user", "content": "replaced"}]};
    }

    history: list[dict[str, any]] = [{"role": "user", "content": "hi"}];
    register_fake_listener(bridge, "context", _ctx_edit);
    out1 = context_gate(bridge, history);
    assert len(out1) == 2;
    assert out1[1]["content"] == "[inject]";
    assert len(history) == 1;

    h_reset = bridge.host;
    if h_reset is not None {
        h_reset.listeners["context"] = [];
    }
    register_fake_listener(bridge, "context", _ctx_replace);
    out2 = context_gate(bridge, history);
    assert out2 == [{"role": "user", "content": "replaced"}];

    assert context_gate(None, history) is history;
    dispose_bridge(bridge);
}

test "agent_start_gate collects systemPrompt and message" {
    bridge = create_bridge("s-b2-agent");
    ensure_host(bridge);

    def _sys(data: dict[str, any], ctx: any) -> dict[str, any] {
        return {"systemPrompt": data["prompt"] + "+sys", "message": {"content": "extra ctx"}};
    }

    register_fake_listener(bridge, "before_agent_start", _sys);
    a = agent_start_gate(bridge, "prompt");
    assert a["systemPrompt"] == "prompt+sys";
    assert a["message"] == "extra ctx";
    assert agent_start_gate(None, "p") == {"message": "", "systemPrompt": ""};
    dispose_bridge(bridge);
}

test "node host echoes structured verdicts and mutated working data" {
    bridge = create_bridge("s-b2-node");
    reg = create_registry();
    ensure_node_host(bridge);
    gated = resolve_pi_gated();
    names = load_extension_path(bridge, reg, "pi.gated", gated);
    drain_inbox(bridge);
    g = tool_call_gate(bridge, "bash", {"command": "rm -rf /tmp/x"});
    assert g["blocked"] is True;
    assert g["reason"] == "dangerous command";
    assert g["terminate"] is True;
    g2 = tool_call_gate(bridge, "echo_arg", {"text": "hi"});
    assert g2["blocked"] is False;
    assert g2["args"]["text"] == "HI";
    msgs: list[dict[str, any]] = [{"role": "user", "content": "q"}];
    out = context_gate(bridge, msgs);
    assert out[-1]["content"] == "[gated-context-injection]";
    assert len(msgs) == 1;
    i1 = input_gate(bridge, "!gate");
    assert i1["action"] == "handled";
    i2 = input_gate(bridge, "?upper shout");
    assert i2["action"] == "transform" and i2["text"] == "SHOUT-CHAINED";
    a = agent_start_gate(bridge, "hello");
    assert a["systemPrompt"] == "\n[gated-system-append]";

    dispose_bridge(bridge);
}

test "register_fake_provider feeds resolve_ext_model" {
    bridge = create_bridge("s-p10-fake");
    register_fake_provider(
        bridge,
        {
            "name": "acme",
            "models": ["sonnet-x", {"id": "opus-y", "name": "Opus Y"}],
            "base_url": "https://acme.example/v1",
        },
    );

    c1 = resolve_ext_model(bridge, "ext/fake.provider/sonnet-x");
    assert c1 is not None;
    assert c1["provider"] == "acme";
    assert c1["model"] == "sonnet-x";
    assert c1["base_url"] == "https://acme.example/v1";
    assert c1["streaming"] is True;

    c2 = resolve_ext_model(bridge, "ext/fake.provider/opus-y");
    assert c2 is not None and c2["model"] == "opus-y";
    assert resolve_ext_model(bridge, "native/gpt") is None;
    assert resolve_ext_model(bridge, "ext/ghost/model") is None;
    assert resolve_ext_model(None, "ext/a/b") is None;
    dispose_bridge(bridge);
}

test "prepare_provider_request applies edits and replacements" {
    bridge = create_bridge("s-p10-prep");
    ensure_host(bridge);

    def _mutator(data: dict[str, any], ctx: any) -> any {
        data["body"]["injected"] = True;
        return None;
    }

    def _replacer(data: dict[str, any], ctx: any) -> dict[str, str] {
        return {"url": "https://proxy.example/v1/chat/completions"};
    }

    register_fake_listener(bridge, "before_provider_request", _mutator);
    register_fake_listener(bridge, "before_provider_request", _replacer);

    out = prepare_provider_request(
        bridge,
        "sonnet-x",
        "https://api.openai.com/v1/chat/completions",
        {"Authorization": "Bearer k"},
        {"model": "sonnet-x", "messages": []},
    );
    assert out["body"].get("injected") is True;
    assert out["url"] == "https://proxy.example/v1/chat/completions";
    assert out["headers"]["Authorization"] == "Bearer k";
    plain = prepare_provider_request(None, "m", "u", {}, {});
    assert plain == {"url": "u", "headers": {}, "body": {}};
    dispose_bridge(bridge);
}

test "node host ext_loaded carries providers and unload drops them" {
    bridge = create_bridge("s-p10-node");
    reg = create_registry();
    ensure_node_host(bridge);
    prov = resolve_host_mjs();
    path = os.path.join(_path_dirname(prov), "fixtures", "pi_provider.mjs");
    names = load_extension_path(bridge, reg, "pi.provider", path);
    drain_inbox(bridge);

    assert "acme" in bridge.providers;
    cfg = bridge.providers["acme"];
    assert cfg.get("extension_id") == "pi.provider";

    c1 = resolve_ext_model(bridge, "ext/pi.provider/sonnet-x");
    assert c1 is not None and c1["model"] == "sonnet-x";
    c2 = resolve_ext_model(bridge, "ext/pi.provider/opus-y");
    assert c2 is not None and c2["provider"] == "acme";
    unload_extension(bridge, reg as ToolRegistry, "pi.provider");
    assert "acme" not in bridge.providers;
    assert resolve_ext_model(bridge, "ext/pi.provider/sonnet-x") is None;
    dispose_bridge(bridge);
}

test "fake-host renderer normalizes to native content lines" {
    bridge = create_bridge("s-p11-fake");
    ensure_host(bridge);

    def _msg_renderer(message: any) -> any {
        return ["[acme] " + str(message)];
    }

    def _bad_renderer(payload: any) -> any {
        raise ValueError("boom");
    }

    def _usage_renderer(data: any) -> any {
        return {"lines": ["t:1"]};
    }

    register_fake_renderer(bridge, "message", "assistant", _msg_renderer);
    register_fake_renderer(bridge, "entry", "usage", _usage_renderer);
    register_fake_renderer(bridge, "entry", "broken", _bad_renderer);

    r1 = render_extension_block(bridge, "message", "assistant", "hello");
    assert r1["ok"] is True and r1["lines"] == ["[acme] hello"];

    r2 = render_extension_block(bridge, "entry", "usage", {});
    assert r2["ok"] is True and r2["lines"] == ["t:1"];
    r3 = render_extension_block(bridge, "entry", "broken", "fallback");
    assert r3["ok"] is False;
    assert r3["lines"] == ["fallback"];
    assert render_extension_block(bridge, "entry", "ghost", {})["ok"] is False;
    assert render_extension_block(None, "message", "assistant", "x")["ok"] is False;
    dispose_bridge(bridge);
}

test "node host renders message and entry blocks over the wire" {
    bridge = create_bridge("s-p11-node");
    reg = create_registry();
    ensure_node_host(bridge);
    prov = resolve_host_mjs();
    path = os.path.join(_path_dirname(prov), "fixtures", "pi_renderer.mjs");
    load_extension_path(bridge, reg, "pi.renderer", path);
    drain_inbox(bridge);

    r1 = render_extension_block(bridge, "message", "assistant", {"content": "hi"});
    assert r1["ok"] is True;
    assert r1["lines"] == ["[acme] hi"];

    r2 = render_extension_block(bridge, "entry", "usage", {"tokens": 5, "cost": "0.01"});
    assert r2["ok"] is True;
    assert r2["lines"][0] == "tokens: 5";
    r3 = render_extension_block(bridge, "message", "ghost", "x");
    assert r3["ok"] is False;
    unload_extension(bridge, reg as ToolRegistry, "pi.renderer");
    r4 = render_extension_block(bridge, "message", "assistant", {"content": "hi"});
    assert r4["ok"] is False;
    dispose_bridge(bridge);
}

test "tool_result_gate chains patches and echoes latest content" {
    bridge = create_bridge("s-tres");
    ensure_host(bridge);

    def _first(data: dict[str, any], ctx: any) -> dict[str, any] | None {
        if data.get("toolName") == "bash" {
            return {"content": str(data.get("content", "")) + "\n[redacted]"};
        }
        return None;
    }

    def _second(data: dict[str, any], ctx: any) -> dict[str, any] {
        assert str(data.get("content", "")).endswith("[redacted]");
        return {"isError": True};
    }

    register_fake_listener(bridge as PluginBridge, "tool_result", _first);
    register_fake_listener(bridge as PluginBridge, "tool_result", _second);
    g = tool_result_gate(bridge, "bash", {"command": "ls"}, "out");
    assert g["ok"] is True;
    assert g["result"] == "out\n[redacted]";
    assert g["is_error"] is True;
    plain = tool_result_gate(None, "x", {}, "raw");
    assert plain == {"ok": True, "result": "raw", "is_error": False};
    dispose_bridge(bridge);
}

test "node host applies tool_result rewrites over the wire" {
    bridge = create_bridge("s-tres-node");
    reg = create_registry();
    ensure_node_host(bridge);
    gated = resolve_pi_gated();
    load_extension_path(bridge, reg, "pi.gated", gated);
    drain_inbox(bridge);

    g = tool_result_gate(bridge, "echo_arg", {"text": "hi"}, "ECHO:hi");
    assert g["ok"] is True;
    assert g["result"] == "ECHO:hi\n[gated-result-marker]";
    assert g["is_error"] is False;
    g2 = tool_result_gate(bridge, "noop", {}, "ok");
    assert g2["result"] == "ok";
    dispose_bridge(bridge);
}

test "interleaved sibling traffic does not wake or consume the wrong waiter" {
    bridge = create_bridge("s-kind");
    ensure_node_host(bridge);
    drain_inbox(bridge);

    corr = "corr-kind-test";
    _prepare_corr(bridge as PluginBridge, corr, expect_kind="tool_result");
    upd = make_plugin_envelope(
        kind="tool_update",
        payload={"text": "partial"},
        session_id=bridge.session_id,
        correlation_id=corr,
        tool_id="slow",
    );
    _dispatch_inbound(bridge as PluginBridge, upd);
    assert corr in bridge.pending;

    res = make_plugin_envelope(
        kind="tool_result",
        payload={"ok": True, "result": "final"},
        session_id=bridge.session_id,
        correlation_id=corr,
        tool_id="slow",
    );
    _dispatch_inbound(bridge as PluginBridge, res);
    waiter: any = bridge.pending.get(corr);
    assert waiter is not None and waiter["env"] is not None;
    assert waiter["env"].kind == "tool_result";
    dispose_bridge(bridge);
}

test "wait-time registration records expectation for direct callers" {
    bridge = create_bridge("s-kind2");
    ensure_host(bridge);
    _prepare_corr(bridge as PluginBridge, "corr-k2", expect_kind="hook_done");
    junk = make_plugin_envelope(
        kind="tool_update",
        payload={"text": "noise"},
        session_id=bridge.session_id,
        correlation_id="corr-k2",
    );
    _dispatch_inbound(bridge as PluginBridge, junk);
    assert "corr-k2" in bridge.pending;
    dispose_bridge(bridge);
}

test "dispatch routes ui_request/ui_cancel into the interaction queue" {
    bridge = create_bridge("s-p12-route");
    ensure_host(bridge);
    assert bridge.interactive_ui is False;

    req = make_plugin_envelope(
        kind="ui_request",
        payload={
            "parent_correlation_id": "corr-9",
            "parent_kind": "cmd_invoke",
            "extension_id": "t.ext",
            "method": "select",
            "title": "pick",
            "options": ["a", "b"],
            "timeout_ms": 30000.0,
        },
        session_id=bridge.session_id,
        correlation_id="will-be-replaced",
    );
    _dispatch_inbound(bridge as PluginBridge, req);

    polled = poll_ui_request(bridge);
    assert polled is not None;
    assert polled["method"] == "select";
    assert polled["parent_corr"] == "corr-9";
    assert polled["options"] == ["a", "b"];
    assert respond_ui(bridge, polled["corr"], "a") is True;
    assert poll_ui_request(bridge) is None;
    assert respond_ui(bridge, polled["corr"], "a") is False;
    req2 = make_plugin_envelope(
        kind="ui_request",
        payload={
            "parent_correlation_id": "corr-10",
            "method": "confirm",
            "message": "sure?",
            "timeout_ms": 30000.0,
        },
        session_id=bridge.session_id,
        correlation_id="child-2",
    );
    _dispatch_inbound(bridge as PluginBridge, req2);
    cancel_env = make_plugin_envelope(
        kind="ui_cancel",
        payload={"reason": "signal"},
        session_id=bridge.session_id,
        correlation_id="child-2",
    );
    _dispatch_inbound(bridge as PluginBridge, cancel_env);
    assert poll_ui_request(bridge) is None;
    dispose_bridge(bridge);
}

test "cancel_all_ui drains and expires auto-cancel" {
    bridge = create_bridge("s-p12-drain");
    ensure_host(bridge);
    for p in ["c1", "c2", "c3"] {
        env = make_plugin_envelope(
            kind="ui_request",
            payload={
                "parent_correlation_id": p,
                "method": "input",
                "placeholder": "x",
                "timeout_ms": 30000.0,
            },
            session_id=bridge.session_id,
            correlation_id=p,
        );
        _dispatch_inbound(bridge as PluginBridge, env);
    }
    n = cancel_all_ui(bridge, "turn-abort");
    assert n == 3;
    assert poll_ui_request(bridge) is None;
    assert cancel_all_ui(bridge, "again") == 0;
    env2 = make_plugin_envelope(
        kind="ui_request",
        payload={"parent_correlation_id": "exp", "method": "input", "timeout_ms": 1.0},
        session_id=bridge.session_id,
        correlation_id="exp-child",
    );
    _dispatch_inbound(bridge as PluginBridge, env2);
    time.sleep(0.05);
    got = poll_ui_request(bridge);
    assert got is None;
    dispose_bridge(bridge);
}

test "node host sends builtins on ext_load and getAllTools sees them" {
    bridge = create_bridge("s-t2-builtins");
    reg = create_registry();
    ensure_node_host(bridge);
    drain_inbox(bridge);
    register_native(
        reg, "read_file", "Read a file", {"type": "object", "properties": {}}, _tool_echo
    );
    load_extension_path(bridge, reg, "ctx.probe", resolve_pi_ctx_probe());

    ctx_report = invoke(reg, "probe_ctx", {}, bridge);
    assert ctx_report.startswith("{");
    data: dict[str, any] = json.loads(ctx_report);
    assert data["has_cwd"] is True;
    assert data["ui_kind"] == "object";
    assert data["notify_kind"] == "function";
    assert data["select_kind"] == "function";
    assert data["tools"] == ["read_file", "probe_ctx", "probe_ui"];
    assert data["source_info_count"] == 3;
    assert len(data["tools"]) == 3;
    assert data["source_info_count"] == len(data["tools"]);
    assert data["probe_source"]["scope"] == "project";
    assert data["probe_source"]["origin"] == "top-level";
    assert "pi_ctx_probe.mjs" in str(data["probe_source"]["path"]);

    dispose_bridge(bridge);
}

test "tool execute ui ctx: notify rides tool_result notifications, setStatus rides ui_events" {
    bridge = create_bridge("s-t2-toolui");
    reg = create_registry();
    ensure_node_host(bridge);
    drain_inbox(bridge);
    load_extension_path(bridge, reg, "ctx.probe", resolve_pi_ctx_probe());

    res = invoke(reg, "probe_ui", {}, bridge);
    assert res == "ui exercised";
    traffic: dict[str, any] = drain_extension_traffic(bridge);
    methods: list[str] = [];
    entries: list[dict[str, any]] = traffic["entries"];
    for ent in entries {
        row: dict[str, any] = ent;
        if str(row.get("type", "")) == "ui_event" {
            methods.append(str(row.get("method", "")));
        }
    }
    assert methods == ["setStatus"];

    dispose_bridge(bridge);
}

test "node host returns Pi resources_discover paths as verdicts" {
    bridge = create_bridge("s-resources");
    reg = create_registry();
    ensure_node_host(bridge);
    host = resolve_host_mjs();
    res_path = os.path.join(_path_dirname(str(host)), "fixtures", "pi_resources.mjs");
    load_extension_path(bridge, reg, "pi.resources", res_path);
    tmp_base = os.path.join(os.getcwd(), ".jac", "tmp-resources");
    results = fire_hook(bridge, "resources_discover", {"cwd": tmp_base, "reason": "startup"});
    assert len(results) == 1, str(results);
    assert results[0]["ok"] is True, str(results[0]);
    verdict: any = results[0].get("verdict");
    assert isinstance(verdict, dict), str(verdict);
    skills: any = verdict.get("skillPaths");
    assert isinstance(skills, list) and len(skills) == 1, str(skills);
    assert str(skills[0]) == tmp_base + "/from-extension-skill", str(skills[0]);
    prompts: any = verdict.get("promptPaths");
    assert isinstance(prompts, list) and len(prompts) == 1, str(prompts);
    themes: any = verdict.get("themePaths");
    assert isinstance(themes, list) and len(themes) == 1, str(themes);
    dispose_bridge(bridge);
}

test "handler ctx carries the pushed session state, not defaults" {
    bridge = create_bridge("s-ctx-full");
    reg = create_registry();
    ensure_node_host(bridge);
    host = resolve_host_mjs();
    fx = os.path.join(_path_dirname(str(host)), "fixtures", "pi_ctx_full.mjs");
    load_extension_path(bridge, reg, "pi.ctxfull", fx);

    out = invoke(reg, "probe_ctx_full", {}, bridge);
    data: any = json.loads(out);
    assert isinstance(data, dict), out;
    assert data["hasUI"] is False, out;
    assert data["mode"] == "print", out;
    assert data["cwd"] == os.getcwd(), out;
    assert data["isIdle"] is True, out;
    assert data["hasPendingMessages"] is False, out;
    assert data["scopedModels"] == 0, out;
    assert data["systemPromptLen"] >= 0, out;
    assert data["usageWindow"] > 0, out;
    assert data["uiSelect"] == "function", out;
    assert data["uiNotify"] == "function", out;

    res = invoke_command(bridge, "ctx-probe", "");
    assert res["ok"] is True, str(res);
    cmd_data: any = json.loads(str(res["result"]));
    assert cmd_data["mode"] == "print", str(cmd_data);
    assert cmd_data["isIdle"] is True, str(cmd_data);
    assert cmd_data["cwd"] == os.getcwd(), str(cmd_data);
    dispose_bridge(bridge);
}

import from .session_state { plugins, history }
import from .session_config { clear_history }
import from .session_commands { extension_tree_action }
import tempfile;
import shutil;

test "ctx.sessionManager reports the live session tree" {
    bridge = create_bridge("s-session-mgr");
    reg = create_registry();
    ensure_node_host(bridge);
    host = resolve_host_mjs();
    fx = os.path.join(_path_dirname(str(host)), "fixtures", "pi_session_probe.mjs");
    load_extension_path(bridge, reg, "pi.session", fx);

    tmp = tempfile.mkdtemp(prefix="jackal-session-mgr-");
    old_cwd = plugins.cwd;
    old_sid = plugins.session_id;
    old_name = plugins.session_name;
    old_sent = plugins.session_entries_sent;
    try {
        plugins.cwd = tmp;
        plugins.session_id = "sess_777000111222";
        plugins.session_name = "probe run";
        plugins.session_entries_sent = -1;
        clear_history();
        history.append({"role": "system", "content": "sys prompt"});
        history.append({"role": "user", "content": "hi"});
        history.append({"role": "assistant", "content": "hello"});

        out = invoke(reg, "probe_session", {}, bridge);
        data: any = json.loads(out);
        assert isinstance(data, dict), out;
        assert data["missing"] is False, out;
        assert data["sessionId"] == "sess_777000111222", out;
        assert data["cwd"] == tmp, out;
        assert data["name"] == "probe run", out;
        assert int(data["headerVersion"]) == 3, out;
        assert int(data["entries"]) >= 2, out;
        assert int(data["branch"]) == int(data["entries"]), out;
        assert int(data["contextEntries"]) == int(data["entries"]), out;
        assert int(data["contextMessages"]) == 2, out;
        assert data["leafIsLast"] is True, out;
        assert data["firstParentNull"] is True, out;
        assert int(data["treeRoots"]) == 1, out;
        assert data["unknownEntry"] is None, out;
        assert str(data["sessionFile"]).endswith(".jsonl"), out;
        assert tmp in str(data["sessionFile"]), out;

        hist_after = len(history);
        assert hist_after == 3, str(hist_after);
    } finally {
        plugins.cwd = old_cwd;
        plugins.session_id = old_sid;
        plugins.session_name = old_name;
        plugins.session_entries_sent = old_sent;
        clear_history();
        shutil.rmtree(tmp, ignore_errors=True);
        dispose_bridge(bridge);
    }
}

test "command tree requests move live history and refresh retained session managers" {
    bridge = create_bridge("s-command-tree");
    reg = create_registry();
    ensure_node_host(bridge);
    fx = os.path.join(_path_dirname(str(resolve_host_mjs())), "fixtures", "pi_session_probe.mjs");
    tmp = tempfile.mkdtemp(prefix="jackal-command-tree-");
    cwd = os.getcwd();
    old_cwd = plugins.cwd;
    old_sid = plugins.session_id;
    old_name = plugins.session_name;
    old_sent = plugins.session_entries_sent;
    old_history = list(history);
    try {
        os.chdir(tmp);
        plugins.cwd = tmp;
        plugins.session_id = "sess_777000111333";
        plugins.session_name = "";
        history.clear();
        history.append({"role": "user", "content": "first"});
        history.append({"role": "assistant", "content": "reply"});
        history.append({"role": "user", "content": "second"});
        load_extension_path(bridge, reg, "pi.tree", fx);
        bridge.tree_action = extension_tree_action;
        bad = invoke_command(bridge, "tree-probe", "unknown-target");
        assert not bad["ok"] and "Unknown entry" in bad["error"], str(bad);
        assert history[-1]["content"] == "second";
        res = invoke_command(bridge, "tree-probe");
        assert res["ok"], str(res);
        data: any = json.loads(res["result"]);
        assert data["moved"]["editorText"] == "first", str(data);
        assert data["atStart"] == 0, str(data);
        assert data["forked"]["cancelled"] is False;
        assert plugins.session_id != "sess_777000111333";
        assert data["session"]["sessionId"] == plugins.session_id;
        assert history[-1]["content"] == "reply";
        after: any = json.loads(invoke(reg, "probe_session", {}, bridge));
        assert after["sessionId"] == plugins.session_id and after["contextMessages"] == 2;
        assert "session_shutdown" in bridge.hook_events;
        unload_extension(bridge, reg, "pi.tree");
        unloaded = invoke_command(bridge, "session-probe");
        assert not unloaded["ok"] and "unknown command" in unloaded["error"];
        assert "session_shutdown" not in bridge.hook_events;
    } finally {
        os.chdir(cwd);
        plugins.cwd = old_cwd;
        plugins.session_id = old_sid;
        plugins.session_name = old_name;
        plugins.session_entries_sent = old_sent;
        history.clear();
        history.extend(old_history);
        dispose_bridge(bridge);
        shutil.rmtree(tmp, ignore_errors=True);
    }
}
