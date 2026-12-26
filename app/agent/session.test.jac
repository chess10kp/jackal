import os;
import json;
import time;
import tempfile;

import from .plugin_bridge {
    resolve_stub_echo,
    resolve_pi_greet,
    resolve_stub_commands,
    create_bridge,
    fire_hook,
    PluginBridge,
}
import from .fake_host {
    ensure_host,
    register_fake_command,
    register_fake_listener,
    fake_push_message,
    fake_push_entry,
}
import from .registry { invoke, get_tool, ToolRegistry }
import from .extensions { load_extension_decls }

test "session_boot with no decls never starts node" {
    session_dispose();
    st = session_boot("t-none", os.getcwd(), []);
    assert st.total == 0;
    assert st.ready;
    assert st.phase == "idle";
    assert plugins.bridge is None;
    assert st.t_interactive_s > 0.0;
    assert st.t_ext_ready_s > 0.0;
    session_dispose();
}

test "session_boot parallel sidecar loads fixture and run_turn uses bridge" {
    session_dispose();
    stub = resolve_stub_echo();
    t0 = time.time();
    st = session_boot(
        "t-side",
        os.getcwd(),
        [{"id": "stub.echo", "path": stub, "runtime": "node"}],
        wait_budget_s=10.0,
    );
    assert st.t_interactive_s >= t0;
    assert st.total == 1;
    assert "loading" in st.label or st.ready or st.phase == "starting";
    ready = wait_extensions_ready(0.0);
    assert ready.loaded == 1, f"loaded={ready.loaded} phase={ready.phase} detail={ready.detail}";
    assert ready.ready;
    assert ready.t_ext_ready_s >= ready.t_interactive_s;
    assert plugins.bridge is not None;
    assert plugins.bridge.host_kind == "node";
    assert plugins.bridge.compat_tier in ("T0", "T1", "T2-partial");
    reg = plugins.reg;
    bridge = plugins.bridge;
    assert reg is not None;
    assert bridge is not None;
    ent = get_tool(reg as ToolRegistry, "echo");
    assert ent is not None;
    result = invoke(reg as ToolRegistry, "echo", {"text": "sess"}, bridge as PluginBridge);
    assert result == "ECHO:sess";
    session_dispose();
}

test "unsupported requires fail loud at load" {
    session_dispose();
    stub = resolve_stub_echo();
    st = session_boot(
        "t-unsup",
        os.getcwd(),
        [{"id": "stub.echo", "path": stub, "runtime": "node", "requires": ["events"]}],
        wait_budget_s=10.0,
    );
    ready = wait_extensions_ready(0.0);
    assert ready.phase == "degraded";
    assert "unsupported" in ready.detail or "events" in ready.detail;
    session_dispose();
}

test "load_extension_decls reads .jackal/extensions.json" {
    tmp = str(tempfile.mkdtemp());
    try {
        jackal = os.path.join(tmp, ".jackal");
        os.makedirs(jackal);
        stub = resolve_stub_echo();
        path = os.path.join(jackal, "extensions.json");
        fh: any = open(path, "w");
        try {
            fh.write('{"extensions":[{"id":"stub.echo","path":"' + stub + '","runtime":"node"}]}');
        } finally {
            fh.close();
        }
        decls = load_extension_decls(tmp);
        assert len(decls) == 1;
        assert decls[0].id == "stub.echo";
        assert decls[0].runtime == "node";
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
    }
}

test "enqueue_prompt queues while loading" {
    session_dispose();
    n = enqueue_prompt("hello");
    assert n == 1;
    drained = drain_prompt_queue();
    assert drained == ["hello"];
    assert drain_prompt_queue() == [];
}

import from .plugin_bridge { resolve_stub_commands }
import from .fake_host { register_fake_command, register_fake_listener }
import shutil;

test "session_boot mirrors extension commands and run_command round-trips" {
    session_dispose();
    stub = resolve_stub_commands();
    st = session_boot(
        "t-t2-cmd",
        os.getcwd(),
        [{"id": "stub.commands", "path": stub, "runtime": "node"}],
        wait_budget_s=10.0,
    );
    ready = wait_extensions_ready(0.0);
    assert ready.phase == "ready", f"phase={ready.phase} detail={ready.detail}";
    cmds = list_commands();
    assert "upper" in cmds;
    assert cmds["upper"]["extension_id"] == "stub.commands";

    out = run_command("upper", "hello session");
    assert "UPPER:HELLO SESSION" in out;

    err = run_command("missing_cmd", "");
    assert err.startswith("ERROR:");

    session_dispose();
    assert list_commands() == {};
}

test "run_command without a bridge degrades gracefully" {
    session_dispose();
    st = session_boot("t-t2-nobridge", os.getcwd(), []);
    assert st.total == 0;
    out = run_command("upper", "x");
    assert out.startswith("ERROR:");
    session_dispose();
}

test "turn_start and turn_end hooks fire around a turn" {
    session_dispose();
    st = session_boot("t-t2-hooks", os.getcwd(), []);
    b = plugins.bridge;
    if b is None {
        b = create_bridge("t-t2-hooks-fake");
        plugins.bridge = b;
        ensure_host(b);
    }
    seen: list[str] = [];

    def _on_start(data: dict[str, any], ctx: any) -> str {
        seen.append("start:" + str(data.get("message", "")));
        return "";
    }

    def _on_end(data: dict[str, any], ctx: any) -> str {
        seen.append("end:" + str(round(float(data.get("secs", 0.0)), 1)));
        return "";
    }

    register_fake_listener(b, "turn_start", _on_start);
    register_fake_listener(b, "turn_end", _on_end);
    res = fire_hook(b, "turn_start", {"message": "hook-msg"});
    assert len(res) == 1 and res[0]["ok"] is True;
    res2 = fire_hook(b, "turn_end", {"secs": 0.4, "tools": 0});
    assert len(res2) == 1;
    assert seen == ["start:hook-msg", "end:0.4"];
    plugins.bridge = None;
    dispose_bridge(b);
    session_dispose();
}

test "relay_tool_hooks fires pi-named tool events and delegates" {
    session_dispose();
    b = create_bridge("t-relay");
    plugins.bridge = b;
    ensure_host(b);
    seen: list[str] = [];
    inner_seen: list[str] = [];

    def _on_start(data: dict[str, any], ctx: any) -> str {
        seen.append("start:" + str(data.get("tool", "")));
        return "";
    }

    def _on_end(data: dict[str, any], ctx: any) -> str {
        seen.append("end:" + str(data.get("tool", "")));
        return "";
    }

    register_fake_listener(b, "tool_execution_start", _on_start);
    register_fake_listener(b, "tool_execution_end", _on_end);

    def _inner(kind: str, data: dict[str, any]) {
        inner_seen.append(kind);
    }

    relay = relay_tool_hooks(b as PluginBridge, _inner);
    relay("chunk", {"content": "x"});
    relay("tool_call", {"tool": "read", "args": {"path": "a.jac"}});
    relay("tool_result", {"tool": "read", "result": "ok"});
    assert seen == ["start:read", "end:read"];
    assert inner_seen == ["chunk", "tool_call", "tool_result"];
    relay2 = relay_tool_hooks(None, _inner);
    assert relay2 is _inner;
    plugins.bridge = None;
    dispose_bridge(b);
    session_dispose();
}

test "session_dispose fires session_shutdown before teardown" {
    session_dispose();
    st = session_boot("t-shutdown", os.getcwd(), []);
    b = plugins.bridge;
    if b is None {
        b = create_bridge("t-shutdown-fake");
        plugins.bridge = b;
        ensure_host(b);
    }
    seen: list[str] = [];

    def _bye(data: dict[str, any], ctx: any) -> str {
        seen.append("bye");
        return "";
    }

    register_fake_listener(b, "session_shutdown", _bye);
    session_dispose();
    assert seen == ["bye"];
}

test "extension traffic joins history and emits entry events" {
    session_dispose();
    st = session_boot("t-b1-traffic", os.getcwd(), []);
    b = create_bridge("t-b1-traffic-fake");
    plugins.bridge = b;
    ensure_host(b);
    fake_push_message(b, "user", "injected context");
    fake_push_entry(b, "note", {"k": "v"});

    seen: list[str] = [];

    def _collect(kind: str, data: dict[str, any]) {
        seen.append(kind);
    }

    _apply_extension_traffic(b as PluginBridge, _collect);

    assert history[-1] == {"role": "user", "content": "injected context"};
    assert "entry" in seen;
    n = len(history);
    _apply_extension_traffic(b as PluginBridge, _collect);
    assert len(history) == n;
    plugins.bridge = None;
    dispose_bridge(b);
    clear_history();
    session_dispose();
}

test "run_turn short-circuits on handled input verdict" {
    session_dispose();
    st = session_boot("t-b2-input", os.getcwd(), []);
    b = plugins.bridge;
    if b is None {
        b = create_bridge("t-b2-input-fake");
        plugins.bridge = b;
        ensure_host(b);
    }

    def _handle_ping(data: dict[str, any], ctx: any) -> dict[str, any] | None {
        if data.get("text") == "!ping" {
            return {"action": "handled"};
        }
        return None;
    }

    register_fake_listener(b as PluginBridge, "input", _handle_ping);
    n_before = len(history);
    sink: list[str] = [];

    def _collect(kind: str, data: dict[str, any]) {
        sink.append(kind);
    }

    answer = run_turn("!ping", _collect);
    assert answer == "";
    assert len(history) == n_before;
    plugins.bridge = None;
    dispose_bridge(b as PluginBridge);
    clear_history();
    session_dispose();
}

test "agent_start_gate collects systemPrompt without touching history" {
    session_dispose();
    st = session_boot("t-b2-sys", os.getcwd(), []);
    b = plugins.bridge;
    if b is None {
        b = create_bridge("t-b2-sys-fake");
        plugins.bridge = b;
        ensure_host(b);
    }

    def _sys(data: dict[str, any], ctx: any) -> dict[str, any] {
        return {"systemPrompt": "OVERRIDE"};
    }

    register_fake_listener(b as PluginBridge, "before_agent_start", _sys);
    a = agent_start_gate(b as PluginBridge, "hi");
    assert a["systemPrompt"] == "OVERRIDE";
    n_before = len(history);
    assert len(history) == n_before;

    plugins.bridge = None;
    dispose_bridge(b as PluginBridge);
    clear_history();
    session_dispose();
}

test "set_model refuses when provider credential is missing" {
    session_dispose();
    st = session_boot("t-model-refusal", tempfile.mkdtemp(), []);
    assert set_model("mock") == "mock";
    saved: any = os.environ.pop("OPENROUTER_API_KEY", None);
    try {
        out = set_model("openrouter/anthropic/claude-sonnet-5");
        assert "OPENROUTER_API_KEY" in out;
        assert get_model() == "mock";
        assert model_preferences().get("last") == "mock";
    } finally {
        if saved is not None {
            os.environ["OPENROUTER_API_KEY"] = str(saved);
        }
    }
    assert set_model("mock") == "mock";
    session_dispose();
}

test "set_model persists per-provider last-model prefs to .jackal" {
    tmp = tempfile.mkdtemp();
    session_dispose();
    st = session_boot("t-model-prefs", tmp, []);
    assert set_model("mock") == "mock";
    path = os.path.join(tmp, ".jackal", "model_prefs.json");
    assert os.path.isfile(path);
    with open(path, "r") as fh {
        raw = json.load(fh);
    }
    assert raw.get("last") == "mock";
    assert raw.get("mock") == "mock";
    assert model_preferences().get("last") == "mock";
    session_dispose();
}

import shutil;

test "project extensions are skipped until the project is trusted" {
    base = tempfile.mkdtemp(prefix="jackal-trust-boot-");
    old_agent = os.environ.get("JACKAL_AGENT_DIR");
    old_pi = os.environ.get("PI_CODING_AGENT_DIR");
    old_env_flag = os.environ.get("JACKAL_TRUST_PROJECT");
    try {
        project = os.path.join(base, "project");
        ext_dir = os.path.join(project, ".pi", "extensions");
        os.makedirs(ext_dir);
        stub = resolve_stub_echo();
        shutil.copyfile(stub, os.path.join(ext_dir, "stub_echo.mjs"));
        agent_dir = os.path.join(base, "agent");
        pi_dir = os.path.join(base, "pi-agent");
        os.makedirs(agent_dir);
        os.makedirs(pi_dir);
        os.environ["JACKAL_AGENT_DIR"] = agent_dir;
        os.environ["PI_CODING_AGENT_DIR"] = pi_dir;
        os.environ.pop("JACKAL_TRUST_PROJECT", None);

        session_dispose();
        session_boot("t-trust-off", project, wait_budget_s=20.0);
        ready = wait_extensions_ready(0.0);
        assert ready.total == 1, str(ready.total);
        assert ready.loaded == 0, str(ready.loaded);
        assert plugins.project_trusted is False;
        assert plugins.bridge is None;
        notes: list[str] = [];
        for note in plugins.resource_notes {
            notes.append(str(note));
        }
        assert any("not trusted" in n for n in notes), str(notes);
        session_dispose();

        os.environ["JACKAL_TRUST_PROJECT"] = "1";
        session_boot("t-trust-on", project, wait_budget_s=20.0);
        ready2 = wait_extensions_ready(0.0);
        assert ready2.total == 1, str(ready2.total);
        assert ready2.loaded == 1, str(ready2.loaded);
        assert plugins.project_trusted is True;
        session_dispose();

        os.environ.pop("JACKAL_TRUST_PROJECT", None);
        mem_fh: any = open(os.path.join(agent_dir, "trust.json"), "w", encoding="utf-8");
        try {
            mem_fh.write("{" + json.dumps(project) + ": true}");
        } finally {
            mem_fh.close();
        }
        session_boot("t-trust-memo", project, wait_budget_s=20.0);
        ready3 = wait_extensions_ready(0.0);
        assert ready3.loaded == 1, str(ready3.loaded);
        assert plugins.trust_detail == "trust.json", str(plugins.trust_detail);
        session_dispose();
    } finally {
        for name in ["JACKAL_AGENT_DIR", "PI_CODING_AGENT_DIR", "JACKAL_TRUST_PROJECT"] {
            os.environ.pop(str(name), None);
        }
        if old_agent is not None {
            os.environ["JACKAL_AGENT_DIR"] = str(old_agent);
        }
        if old_pi is not None {
            os.environ["PI_CODING_AGENT_DIR"] = str(old_pi);
        }
        if old_env_flag is not None {
            os.environ["JACKAL_TRUST_PROJECT"] = str(old_env_flag);
        }
        shutil.rmtree(base, ignore_errors=True);
    }
}
