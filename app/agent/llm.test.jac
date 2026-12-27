obj RetryTransport(Transport) {
    has calls: int = 0;

    override def stream(
        messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
    ) -> Iterator[dict[str, any]] {
        self.calls += 1;
        if self.calls == 1 {
            yield {"error": "HTTP 503: temporarily unavailable"};
        } else {
            yield {"content": "recovered"};
        }
    }
}

obj TwoCallTransport(Transport) {
    override def stream(
        messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
    ) -> Iterator[dict[str, any]] {
        saw = False;
        for m in messages {
            msg: any = m;
            if msg.get("role") == "tool" {
                saw = True;
            }
        }
        if not saw {
            yield {"content": "working"};
            yield {
                "tool_calls": [
                    {
                        "id": "call_1",
                        "type": "function",
                        "function": {"name": "echo", "arguments": "{\"text\": \"one\"}"},
                    },
                    {
                        "id": "call_2",
                        "type": "function",
                        "function": {"name": "echo", "arguments": "{\"text\": \"two\"}"},
                    },
                ],
            };
        } else {
            yield {"content": "done"};
        }
    }
}

obj ScriptedTransport(Transport) {
    has tool_call_id: str = "call_1",
        tool_name: str = "echo",
        tool_args: str = "{\"text\": \"hi\"}",
        final_text: str = "done";

    override def stream(
        messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
    ) -> Iterator[dict[str, any]] {
        saw_tool_result = False;
        for m in messages {
            msg: any = m;
            if msg.get("role") == "tool" {
                saw_tool_result = True;
            }
        }
        if not saw_tool_result {
            yield {"content": "let me check"};
            yield {
                "tool_calls": [
                    {
                        "id": self.tool_call_id,
                        "type": "function",
                        "function": {"name": self.tool_name, "arguments": self.tool_args},
                    },
                ],
            };
        } else {
            yield {"content": self.final_text};
        }
    }
}

def _echo(text: str) -> str {
    return "ECHO:" + text;
}

def _tool_echo(args: dict[str, any]) -> str {
    return _echo(str(args.get("text", "")));
}

def _noop_event(kind: str, data: dict[str, any]) {
    _events.append([kind, dict(data)]);
}

glob _events: list[any] = [];

test "react loop runs a tool then finishes" {
    messages: list[dict[str, any]] = [{"role": "user", "content": "echo hi"}];
    specs = [
        ToolSpec(
            name="echo",
            description="echo the text",
            parameters={
                "type": "object",
                "properties": {"text": {"type": "string"}},
                "required": ["text"],
            },
            handler=_tool_echo,
        ),
    ];
    _events.clear();
    answer = react_loop(messages, specs, ScriptedTransport() as Transport, _noop_event);
    assert answer == "done";
    kinds = [e[0] for e in _events];
    assert kinds == ["chunk", "tool_call", "tool_result", "chunk"];
    tc = _events[1][1];
    assert tc["tool"] == "echo" and tc["args"] == {"text": "hi"};
    tr = _events[2][1];
    assert tr["result"] == "ECHO:hi";
    roles = [m["role"] for m in messages];
    assert roles == ["user", "assistant", "tool", "assistant"];
    assert messages[2]["tool_call_id"] == "call_1";
}

test "react loop retries transient transport errors" {
    messages: list[dict[str, any]] = [{"role": "user", "content": "hello"}];
    _events.clear();
    transport = RetryTransport();
    answer = react_loop(messages, [], transport as Transport, _noop_event, max_retries=1);
    assert answer == "recovered";
    assert transport.calls == 2;
    assert _events[0][0] == "retry";
    assert _events[1][0] == "chunk";
}

obj CancelMidStreamTransport(Transport) {
    has flag: any = None;

    override def stream(
        messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
    ) -> Iterator[dict[str, any]] {
        yield {"content": "partial"};
        if self.flag is not None {
            self.flag.cancelled = True;
        }
        yield {"content": " never seen"};
    }
}

test "react loop stops mid-stream on cancel without touching history" {
    messages: list[dict[str, any]] = [{"role": "user", "content": "hello"}];
    _events.clear();
    cancel = TurnCancel();
    transport = CancelMidStreamTransport(flag=cancel);
    answer = react_loop(messages, [], transport as Transport, _noop_event, cancel=cancel);
    assert answer == "partial";
    assert len(messages) == 1;
    kinds = [e[0] for e in _events];
    assert kinds == ["chunk", "cancelled"];
    assert _events[1][1]["phase"] == "streaming";
}

test "cancel before tool calls fills cancelled tool results" {
    messages: list[dict[str, any]] = [{"role": "user", "content": "echo hi"}];
    specs = [
        ToolSpec(
            name="echo",
            description="echo",
            parameters={"type": "object", "properties": {"text": {"type": "string"}}},
            handler=_tool_echo,
        ),
    ];
    _events.clear();
    cancel = TurnCancel();
    transport = TwoCallTransport();
    def _cancelling_event(kind: str, data: dict[str, any]) {
        _events.append([kind, dict(data)]);
        if kind == "tool_result" {
            cancel.cancelled = True;
        }
    }

    answer = react_loop(messages, specs, transport as Transport, _cancelling_event, cancel=cancel);
    assert answer == "done" or answer == "working";
    roles = [m["role"] for m in messages];
    assert roles == ["user", "assistant", "tool", "tool"];
    assert messages[2]["content"] == "ECHO:one";
    assert messages[3]["content"] == "ERROR: cancelled by user";
    assert _events[-1][0] == "cancelled";
    assert _events[-1][1]["phase"] == "tool";
}

test "tools run without an approval hook" {
    messages: list[dict[str, any]] = [{"role": "user", "content": "echo hi"}];
    specs = [
        ToolSpec(
            name="echo",
            description="echo",
            parameters={"type": "object", "properties": {"text": {"type": "string"}}},
            handler=_tool_echo,
        ),
    ];
    _events.clear();
    react_loop(messages, specs, ScriptedTransport() as Transport, _noop_event);
    assert messages[2]["content"] == "ECHO:hi";
    kinds = [e[0] for e in _events];
    assert "approval_request" not in kinds and "approval_decision" not in kinds;
}

test "react loop emits loop limit" {
    messages: list[dict[str, any]] = [{"role": "user", "content": "echo"}];
    specs = [
        ToolSpec(
            name="echo",
            description="echo the text",
            parameters={"type": "object", "properties": {"text": {"type": "string"}}},
            handler=_tool_echo,
        ),
    ];
    _events.clear();
    answer = react_loop(
        messages, specs, ScriptedTransport() as Transport, _noop_event, max_iters=1
    );
    assert answer == "";
    assert _events[-1][0] == "loop_limit";
    assert _events[-1][1]["max_iters"] == 1;
}

test "tool defs are openai function shape" {
    specs = [
        ToolSpec(
            name="x",
            description="d",
            parameters={"type": "object", "properties": {}},
            handler=_tool_echo,
        ),
    ];
    defs = _tool_defs(specs);
    assert defs[0]["type"] == "function";
    assert defs[0]["function"]["name"] == "x";
    assert defs[0]["function"]["parameters"]["type"] == "object";
}

test "request body omits reasoning when thinking unset" {
    t = Transport(model="test-model");
    assert t._build_body([], []) == {
        "model": "test-model",
        "messages": [],
        "stream": True,
        "stream_options": {"include_usage": True},
    };
}

test "request body carries reasoning effort when thinking set" {
    t = Transport(model="test-model", thinking="high");
    assert t._build_body([{"role": "user", "content": "hi"}], [{"type": "function"}]) == {
        "model": "test-model",
        "messages": [{"role": "user", "content": "hi"}],
        "stream": True,
        "stream_options": {"include_usage": True},
        "tools": [{"type": "function"}],
        "reasoning": {"effort": "high"},
    };
    for level in ["off", "minimal", "low", "medium", "high"] {
        t.thinking = level;
        body = t._build_body([], []);
        assert body["reasoning"] == {"effort": level};
    }
}

test "make_transport binds explicit model and thinking per provider" {
    tr = make_transport("openrouter/vendor/model-x", thinking="medium");
    assert tr.base_url == "https://openrouter.ai/api/v1";
    assert tr.model == "vendor/model-x";
    assert tr.thinking == "medium";
    assert tr._build_body([], [])["model"] == "vendor/model-x";

    ds = make_transport("deepseek/deepseek-chat", thinking="low");
    assert ds.model == "deepseek-chat";
    assert ds.thinking == "low";

    z = make_transport("zai/glm-4.6", thinking="high");
    assert z.base_url == "https://api.z.ai/api/paas/v4";
    assert z.model == "glm-4.6";
    assert z.thinking == "high";

    plain = make_transport("gpt-4o-mini", thinking="minimal");
    assert plain.model == "gpt-4o-mini";
    assert plain.thinking == "minimal";
    legacy = make_transport("legacy-model");
    assert legacy.thinking == "";
    assert "reasoning" not in legacy._build_body([], []);
    defaulted = make_transport();
    assert defaulted.model == "";
}

test "routed_model_id prefixes bare ids and passes routed ids through" {
    assert routed_model_id("deepseek", "deepseek-chat") == "deepseek/deepseek-chat";
    assert routed_model_id("openrouter", "anthropic/claude-sonnet-5")
        == "openrouter/anthropic/claude-sonnet-5";
    assert routed_model_id("openai_compat", "gpt-4o") == "gpt-4o";
    assert routed_model_id("mock", "mock") == "mock";
}

test "unknown tool yields error result without crashing" {
    messages: list[dict[str, any]] = [{"role": "user", "content": "go"}];
    spec = ScriptedTransport();
    spec.tool_name = "missing";
    _events.clear();
    answer = react_loop(messages, [], spec as Transport, _noop_event);
    assert "unknown tool" in _events[2][1]["result"];
    assert messages[2]["content"].startswith("ERROR");
}

test "react loop invokes js tool via registry bridge" {
    def _js_echo(text: str) -> str {
        return "JS:" + text;
    }

    messages: list[dict[str, any]] = [{"role": "user", "content": "echo hi"}];
    reg = create_registry();
    bridge = create_bridge("react-js");
    load_extension(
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
        {"echo": _js_echo},
    );
    transport = ScriptedTransport();
    transport.tool_name = "echo";
    transport.tool_args = "{\"text\": \"hi\"}";
    _events.clear();
    answer = react_loop(messages, [], transport as Transport, _noop_event, reg=reg, bridge=bridge);
    assert answer == "done";
    assert _events[2][1]["result"] == "JS:hi";
    dispose_bridge(bridge);
}

test "react loop honors tool_call block verdicts from a plugin bridge" {
    def _block_no_terminate(data: dict[str, any], ctx: any) -> dict[str, any] {
        return {"block": True, "reason": "policy"};
    }

    messages: list[dict[str, any]] = [{"role": "user", "content": "run echo"}];
    reg = create_registry();
    bridge = create_bridge("react-gate");
    ensure_host(bridge);
    register_fake_listener(bridge, "tool_call", _block_no_terminate);
    transport = ScriptedTransport();
    transport.tool_name = "echo";
    _events.clear();
    answer = react_loop(messages, [], transport as Transport, _noop_event, reg=reg, bridge=bridge);
    assert answer == "done";
    assert messages[2]["role"] == "tool";
    assert messages[2]["content"] == "ERROR: blocked by extension: policy";
    dispose_bridge(bridge);
}

test "react loop stops early on terminating block verdict" {
    def _terminate_block(data: dict[str, any], ctx: any) -> dict[str, any] {
        return {"block": True, "reason": "dangerous command", "terminate": True};
    }

    messages: list[dict[str, any]] = [{"role": "user", "content": "run echo"}];
    reg = create_registry();
    bridge = create_bridge("react-term");
    ensure_host(bridge);
    register_fake_listener(bridge, "tool_call", _terminate_block);
    transport = ScriptedTransport();
    transport.tool_name = "echo";
    _events.clear();
    answer = react_loop(messages, [], transport as Transport, _noop_event, reg=reg, bridge=bridge);
    assert answer == "";
    assert messages[-1]["content"] == "ERROR: blocked by extension: dangerous command";
    kinds = [e[0] for e in _events];
    assert "error" in kinds;
    dispose_bridge(bridge);
}

test "make_ext_transport wires provider config without network" {
    bridge = create_bridge("p10-transport");
    register_fake_provider(
        bridge, {"name": "acme", "models": ["sonnet-x"], "base_url": "https://acme.example/v1"}
    );

    t = make_ext_transport(bridge as PluginBridge, "ext/fake.provider/sonnet-x");
    assert t is not None;
    assert t.base_url == "https://acme.example/v1";
    assert t.model == "sonnet-x";
    assert t.ext_cfg["provider"] == "acme";
    assert make_ext_transport(bridge as PluginBridge, "gpt-4o") is None;
    assert make_ext_transport(bridge as PluginBridge, "ext/ghost/m") is None;
    assert make_ext_transport(None, "ext/a/b") is None;
    dispose_bridge(bridge);
}

test "react loop applies tool_result rewrites from a plugin bridge" {
    def _rewrite(data: dict[str, any], ctx: any) -> dict[str, any] | None {
        if data.get("toolName") == "echo" {
            return {"content": str(data.get("content", "")) + "+REWRITTEN"};
        }
        return None;
    }

    def _confirm_latest(data: dict[str, any], ctx: any) -> dict[str, any] | None {
        assert str(data.get("content", "")).endswith("+REWRITTEN");
        return None;
    }

    messages: list[dict[str, any]] = [{"role": "user", "content": "run echo"}];
    reg = create_registry();
    bridge = create_bridge("react-tres");
    ensure_host(bridge);
    register_fake_listener(bridge as PluginBridge, "tool_result", _rewrite);
    register_fake_listener(bridge as PluginBridge, "tool_result", _confirm_latest);
    load_extension(
        bridge as PluginBridge,
        reg as ToolRegistry,
        "stub.echo",
        [
            {
                "name": "echo",
                "description": "echo",
                "parameters": {"type": "object", "properties": {"text": {"type": "string"}}},
            },
        ],
        {"echo": _echo},
    );
    transport = ScriptedTransport();
    transport.tool_name = "echo";
    transport.tool_args = "{\"text\": \"hi\"}";
    _events.clear();
    answer = react_loop(messages, [], transport as Transport, _noop_event, reg=reg, bridge=bridge);
    assert answer == "done";
    assert messages[2]["content"] == "ECHO:hi+REWRITTEN";
    dispose_bridge(bridge);
}

test "react loop skips tool execution when cancelled during the gate" {
    cancel = TurnCancel();

    def _slow_gate(data: dict[str, any], ctx: any) -> any {
        cancel.cancelled = True;
        return None;
    }

    messages: list[dict[str, any]] = [{"role": "user", "content": "run echo"}];
    reg = create_registry();
    bridge = create_bridge("react-cancel-gate");
    ensure_host(bridge);
    register_fake_listener(bridge as PluginBridge, "tool_call", _slow_gate);
    load_extension(
        bridge as PluginBridge,
        reg as ToolRegistry,
        "stub.echo",
        [
            {
                "name": "echo",
                "description": "echo",
                "parameters": {"type": "object", "properties": {"text": {"type": "string"}}},
            },
        ],
        {"echo": _echo},
    );
    transport = ScriptedTransport();
    transport.tool_name = "echo";
    _events.clear();
    answer = react_loop(
        messages, [], transport as Transport, _noop_event, reg=reg, bridge=bridge, cancel=cancel
    );
    assert messages[2]["role"] == "tool";
    assert messages[2]["content"] == "ERROR: cancelled by user";
    assert len(messages) == 3;
    dispose_bridge(bridge);
}

test "make_transport wires hook_bridge through every provider branch" {
    bridge = create_bridge("apr-native");

    for m in ["openrouter/vendor/x", "deepseek/ds-chat", "gpt-4o-mini"] {
        tr = make_transport(m, thinking="low", hook_bridge=bridge);
        assert tr.hook_bridge is bridge;
        assert tr.hook_timeout == 2.0;
    }
    assert make_transport("gpt-4o-mini").hook_bridge is None;
    dispose_bridge(bridge);
}

test "make_ext_transport attaches the hook bridge" {
    bridge = create_bridge("apr-ext");
    register_fake_provider(
        bridge, {"name": "acme", "models": ["sonnet-x"], "base_url": "https://acme.example/v1"}
    );
    t = make_ext_transport(bridge as PluginBridge, "ext/fake.provider/sonnet-x");
    assert t is not None;
    assert t.hook_bridge is bridge;
    dispose_bridge(bridge);
}

test "_notify_response fires after_provider_response with status and headers" {
    bridge = create_bridge("apr-notify");
    seen: list[dict[str, any]] = [];
    def _capture(data: dict[str, any], ctx: any) -> str {
        seen.append(dict(data));
        return "ok";
    }
    register_fake_listener(bridge, "after_provider_response", _capture);

    t = make_transport("gpt-4o-mini", hook_bridge=bridge);
    t._notify_response(200, {"content-type": "text/event-stream"});
    assert len(seen) == 1;
    assert seen[0]["status"] == 200;
    assert seen[0]["headers"]["content-type"] == "text/event-stream";
    t._notify_response(429, {});
    assert len(seen) == 2;
    assert seen[1]["status"] == 429;
    bare = Transport(model="m");
    bare._notify_response(200, {});
    dispose_bridge(bridge);
}

test "_open_stream fires hook before the first delta from a live SSE server" {
    order: list[str] = [];
    def _mark(data: dict[str, any], ctx: any) -> str {
        order.append("hook:" + str(data.get("status")));
        return "";
    }

    server: any = make_sse_server("ok");
    bridge = create_bridge("apr-live");
    register_fake_listener(bridge, "after_provider_response", _mark);
    try {
        t = Transport(
            base_url=f"http://127.0.0.1:{server.server_port}",
            model="test-model",
            hook_bridge=bridge,
        );
        chunks: list[str] = [];
        for chunk in t.stream([{"role": "user", "content": "hi"}], []) {
            if "content" in chunk {
                order.append("chunk");
                chunks.append(chunk["content"]);
            }
        }
        assert chunks == ["hello"];
        assert order == ["hook:200", "chunk"];
    } finally {
        server.shutdown();
        dispose_bridge(bridge);
    }
}

test "_open_stream yields usage and appends it to JACKAL_USAGE_LOG" {
    log_path: str = "/tmp/jackal_usage_test.jsonl";
    if os.path.exists(log_path) {
        os.remove(log_path);
    }
    os.environ["JACKAL_USAGE_LOG"] = log_path;
    server: any = make_sse_server("usage");
    try {
        t = Transport(
            base_url=f"http://127.0.0.1:{server.server_port}",
            model="test-model",
            role="subagent",
        );
        texts: list[str] = [];
        usages: list[dict[str, any]] = [];
        for chunk in t.stream([{"role": "user", "content": "hi"}], []) {
            if "content" in chunk {
                texts.append(chunk["content"]);
            }
            if "usage" in chunk {
                usages.append(dict(chunk["usage"]));
            }
        }
        assert texts == ["hello"];
        assert len(usages) == 1;
        assert usages[0]["prompt_tokens"] == 12;
        fh: any = open(log_path, "r", encoding="utf-8");
        lines: list[str] = fh.read().strip().split("\n");
        fh.close();
        assert len(lines) == 1;
        row: any = json.loads(lines[0]);
        assert row["role"] == "subagent";
        assert row["model"] == "test-model";
        assert row["prompt_tokens"] == 12;
        assert row["completion_tokens"] == 3;
        assert row["cached_tokens"] == 5;
    } finally {
        os.environ.pop("JACKAL_USAGE_LOG", None);
        server.shutdown();
    }
}

test "_open_stream fires the hook even when the provider answers non-200" {
    statuses: list[int] = [];
    def _cap(data: dict[str, any], ctx: any) -> str {
        statuses.append(int(data.get("status", 0)));
        return "";
    }

    server: any = make_sse_server("boom");
    bridge = create_bridge("apr-503");
    register_fake_listener(bridge, "after_provider_response", _cap);
    try {
        t = Transport(
            base_url=f"http://127.0.0.1:{server.server_port}",
            model="test-model",
            hook_bridge=bridge,
        );
        out: list[dict[str, any]] = [];
        for chunk in t.stream([], []) {
            out.append(dict(chunk));
        }
        assert len(out) == 1;
        assert "HTTP 503" in str(out[0].get("error", ""));
        assert statuses == [503];
    } finally {
        server.shutdown();
        dispose_bridge(bridge);
    }
}

import from .sse_test_server { make_sse_server }
import from .registry { create_registry }
import from .plugin_bridge { create_bridge, load_extension, dispose_bridge }
import from .plugin_bridge { create_bridge, dispose_bridge }
import from .fake_host { ensure_host, register_fake_listener }
import from .fake_host { register_fake_provider }
import from .plugin_bridge { PluginBridge }
import from .registry { create_registry, ToolRegistry }
import from .fake_host { register_fake_listener }
import os;
import json;
import shutil;
import tempfile;
import from .auth_credentials { resolve_auth_path, save_auth_file }

test "after_provider_response refires per retry attempt through react_loop" {
    statuses: list[int] = [];
    def _cap(data: dict[str, any], ctx: any) -> str {
        statuses.append(int(data.get("status", 0)));
        return "";
    }

    server: any = make_sse_server("flaky");
    bridge = create_bridge("apr-retry");
    register_fake_listener(bridge, "after_provider_response", _cap);
    try {
        t = Transport(
            base_url=f"http://127.0.0.1:{server.server_port}",
            model="test-model",
            hook_bridge=bridge,
        );
        _events.clear();
        answer = react_loop([{"role": "user", "content": "hi"}], [], t, _noop_event, bridge=bridge);
        assert answer == "hello";
        assert statuses == [503, 200];
        retries: list[any] = [];
        for e in _events {
            if str(e[0]) == "retry" {
                retries.append(e);
            }
        }
        assert len(retries) == 1;
    } finally {
        server.shutdown();
        dispose_bridge(bridge);
    }
}

test "provider_for dispatches by case-sensitive prefix" {
    assert provider_for("openrouter/vendor/x") == "openrouter";
    assert provider_for("deepseek/deepseek-chat") == "deepseek";
    assert provider_for("mock") == "mock";
    assert provider_for("mockllm") == "mock";
    assert provider_for("mock/echo") == "mock";
    assert provider_for("ext/acme/sonnet-x") == "ext";
    assert provider_for("gpt-4o-mini") == "openai_compat";
    assert provider_for("OpenRouter/vendor/x") == "openai_compat";
    assert provider_for("") == "openai_compat";
    assert provider_for("openrouter/a") == provider_for("openrouter/a");
}

test "credential_error is empty when each routed key is set" {
    cases = [
        ["openrouter/vendor/x", "OPENROUTER_API_KEY"],
        ["deepseek/ds-chat", "DEEPSEEK_API_KEY"],
        ["gpt-4o-mini", "OPENAI_API_KEY"],
    ];
    for pair in cases {
        m = pair[0];
        k = pair[1];
        saved = os.environ.pop(k, None);
        try {
            assert credential_error(m) != "";
            os.environ[k] = "sk-test";
            assert credential_error(m) == "";
        } finally {
            if saved is None {
                os.environ.pop(k, None);
            } else {
                os.environ[k] = saved;
            }
        }
    }
}

test "credential_error names provider, key, and /model escape hatch" {
    saved = os.environ.pop("OPENROUTER_API_KEY", None);
    try {
        msg = credential_error("openrouter/anthropic/claude-sonnet-5");
        assert "openrouter" in msg;
        assert "OPENROUTER_API_KEY" in msg;
        assert "/model" in msg;
    } finally {
        if saved is None {
            os.environ.pop("OPENROUTER_API_KEY", None);
        } else {
            os.environ["OPENROUTER_API_KEY"] = saved;
        }
    }
    saved2 = os.environ.pop("OPENAI_API_KEY", None);
    try {
        msg = credential_error("gpt-4o-mini");
        assert "OPENAI_API_KEY" in msg;
        assert "OPENAI_COMPAT_BASE" in msg;
    } finally {
        if saved2 is None {
            os.environ.pop("OPENAI_API_KEY", None);
        } else {
            os.environ["OPENAI_API_KEY"] = saved2;
        }
    }
}

test "credential_error never fires for keyless or ext providers" {
    for m in ["mock", "mockllm", "mock/echo", "ext/acme/sonnet-x"] {
        assert credential_error(m) == "";
    }
    assert isinstance(credential_error(""), str);
}

test "every provider route declares usable metadata" {
    for pid in PROVIDER_ROUTES {
        route = PROVIDER_ROUTES[pid];
        assert isinstance(route.get("description", ""), str);
        assert route.get("description", "") != "";
        base_url = route.get("base_url", "");
        assert isinstance(base_url, str) and base_url != "";
        key_env = route.get("key_env", "");
        assert isinstance(key_env, str);
        if pid != "mock" and route.get("authType") != "oauth" {
            assert key_env != "";
        }
        assert isinstance(route.get("models", []), list);
    }
    for pid in ["openrouter", "deepseek", "openai_compat"] {
        env_name = str(PROVIDER_ROUTES[pid]["key_env"]);
        saved = os.environ.get(env_name);
        try {
            if saved is not None {
                os.environ.pop(env_name);
            }
            assert credential_error(pid + "/probe-model") != "";
        } finally {
            if saved is not None {
                os.environ[env_name] = saved;
            }
        }
    }
}

test "make_transport keeps historical wiring via the table" {
    saved = os.environ.pop("OPENAI_COMPAT_BASE", None);
    try {
        or_t = make_transport("openrouter/vendor/model-x");
        assert or_t.model == "vendor/model-x";
        assert or_t.base_url == PROVIDER_ROUTES["openrouter"]["base_url"];
        ds_t = make_transport("deepseek/deepseek-chat");
        assert ds_t.model == "deepseek-chat";
        ext_t = make_transport("ext/acme/sonnet-x");
        assert ext_t.model == "ext/acme/sonnet-x";
        assert ext_t.base_url == "https://api.openai.com/v1";
        os.environ["OPENAI_COMPAT_BASE"] = "http://127.0.0.1:9/v1";
        assert make_transport("gpt-4o").base_url == "http://127.0.0.1:9/v1";
        mk = make_transport("mockllm");
        assert mk.base_url == PROVIDER_ROUTES["mock"]["base_url"];
        assert mk.api_key == "";
    } finally {
        if saved is None {
            os.environ.pop("OPENAI_COMPAT_BASE", None);
        } else {
            os.environ["OPENAI_COMPAT_BASE"] = saved;
        }
    }
}

test "openrouter is off by default and opt-in via env or a stored credential" {
    saved_flag = os.environ.pop("JACKAL_ENABLE_OPENROUTER", None);
    saved_key = os.environ.pop("OPENROUTER_API_KEY", None);
    saved_dir = os.environ.get("JACKAL_AGENT_DIR", "");
    saved_pi = os.environ.get("PI_CODING_AGENT_DIR", "");
    tmp = tempfile.mkdtemp(prefix="jackal-route-");
    try {
        os.environ["JACKAL_AGENT_DIR"] = tmp;
        os.environ["PI_CODING_AGENT_DIR"] = tmp + "/pi-agent";
        assert not route_available("openrouter"), "openrouter should ship disabled";
        assert route_available("deepseek"), "only gateway routes are gated";
        assert route_available("mock");
        assert route_opt_in_hint("openrouter").startswith("openrouter is off by default");
        assert route_opt_in_hint("deepseek") == "";
        os.environ["JACKAL_ENABLE_OPENROUTER"] = "1";
        assert route_available("openrouter"), "enabling the flag turns the route on";
        os.environ["JACKAL_ENABLE_OPENROUTER"] = "0";
        assert not route_available("openrouter"), "an explicit 0 keeps it off";
        os.environ.pop("JACKAL_ENABLE_OPENROUTER", None);
        os.environ["OPENROUTER_API_KEY"] = "sk-or-test";
        assert route_available("openrouter"), "a present key counts as opting in";
        os.environ.pop("OPENROUTER_API_KEY", None);
        save_auth_file(
            resolve_auth_path(),
            {"openrouter": {"type": "api_key", "key": "sk-or-stored"}},
        );
        assert route_available("openrouter"), "a stored credential counts as opting in";
        remove_path = resolve_auth_path();
        if os.path.isfile(remove_path) {
            os.remove(remove_path);
        }
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
        if saved_flag is None {
            os.environ.pop("JACKAL_ENABLE_OPENROUTER", None);
        } else {
            os.environ["JACKAL_ENABLE_OPENROUTER"] = saved_flag;
        }
        if saved_key is None {
            os.environ.pop("OPENROUTER_API_KEY", None);
        } else {
            os.environ["OPENROUTER_API_KEY"] = saved_key;
        }
        if saved_dir {
            os.environ["JACKAL_AGENT_DIR"] = saved_dir;
        } else {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        }
        if saved_pi {
            os.environ["PI_CODING_AGENT_DIR"] = saved_pi;
        } else {
            os.environ.pop("PI_CODING_AGENT_DIR", None);
        }
    }
}

test "the model catalog stays empty for a disabled route" {
    saved_flag = os.environ.pop("JACKAL_ENABLE_OPENROUTER", None);
    saved_key = os.environ.pop("OPENROUTER_API_KEY", None);
    saved_dir = os.environ.get("JACKAL_AGENT_DIR", "");
    saved_pi = os.environ.get("PI_CODING_AGENT_DIR", "");
    tmp = tempfile.mkdtemp(prefix="jackal-catalog-");
    try {
        os.environ["JACKAL_AGENT_DIR"] = tmp;
        os.environ["PI_CODING_AGENT_DIR"] = tmp + "/pi-agent";
        assert catalog_models("openrouter") == [], "no catalog rows while disabled";
        assert len(catalog_models("mock")) == 1, "local routes keep their static models";
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
        if saved_flag is None {
            os.environ.pop("JACKAL_ENABLE_OPENROUTER", None);
        } else {
            os.environ["JACKAL_ENABLE_OPENROUTER"] = saved_flag;
        }
        if saved_key is None {
            os.environ.pop("OPENROUTER_API_KEY", None);
        } else {
            os.environ["OPENROUTER_API_KEY"] = saved_key;
        }
        if saved_dir {
            os.environ["JACKAL_AGENT_DIR"] = saved_dir;
        } else {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        }
        if saved_pi {
            os.environ["PI_CODING_AGENT_DIR"] = saved_pi;
        } else {
            os.environ.pop("PI_CODING_AGENT_DIR", None);
        }
    }
}

import from .sync { session_event }
import from .tools { get_tool_workspace, set_tool_workspace }

obj BatchTransport(Transport) {
    has calls: list[list[str]] = [],
        final_text: str = "done";

    override def stream(
        messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
    ) -> Iterator[dict[str, any]] {
        if messages[-1].get("role") == "user" and len(messages) == 1 {
            yield {
                "tool_calls": [
                    {"id": f"c{i}", "type": "function", "function": {"name": c[0], "arguments": c[1]}}
                    for (i, c) in enumerate(self.calls)
                ],
            };
        } else {
            yield {"content": self.final_text};
        }
    }
}

glob _batch_ready: any = None;

def _wait_peer(args: dict[str, any]) -> str {
    _batch_ready.set();
    return "slow:" + ("ok" if _batch_peer.wait(5) else "timeout");
}

glob _batch_peer: any = None;

def _signal_peer(args: dict[str, any]) -> str {
    _batch_ready.wait(5);
    _batch_peer.set();
    return "fast";
}

test "safe calls in one batch run concurrently with results in call order" {
    _batch_ready = session_event();
    _batch_peer = session_event();
    specs = [ToolSpec(name="read_file", handler=_wait_peer), ToolSpec(name="grep", handler=_signal_peer)];
    t = BatchTransport(calls=[["read_file", "{}"], ["grep", "{}"]]);
    messages: list[dict[str, any]] = [{"role": "user", "content": "go"}];
    _events.clear();
    assert react_loop(messages, specs, t as Transport, _noop_event) == "done";
    assert [(m["tool_call_id"], m["content"]) for m in messages if m["role"] == "tool"] == [
        ("c0", "slow:ok"), ("c1", "fast")
    ];
    kinds = [e[0] for e in _events if e[0] in ["tool_call", "tool_result"]];
    assert kinds == ["tool_call", "tool_call", "tool_result", "tool_result"];
}

test "parallel specs inherit the workspace and cannot bypass user permissions" {
    tmp = tempfile.mkdtemp();
    old = os.environ.get("JACKAL_AGENT_DIR");
    previous = set_tool_workspace(tmp);
    try {
        os.environ["JACKAL_AGENT_DIR"] = tmp;
        with open(os.path.join(tmp, "config.json"), "w") as fh {
            json.dump({"permissions": {"default": "ask", "rules": [
                {"tool": "read_file", "action": "allow", "args": {"path": "public/*"}},
            ]}}, fh);
        }
        paths: list[str] = [];
        def _read_scoped(args: dict[str, any]) -> str {
            paths.append(args["path"]);
            return get_tool_workspace();
        }
        specs = [ToolSpec(name="read_file", handler=_read_scoped)];
        t = BatchTransport(calls=[
            ["read_file", "{\"path\":\"public/a\"}"],
            ["read_file", "{\"path\":\"secret\"}"],
        ]);
        messages: list[dict[str, any]] = [{"role": "user", "content": "go"}];
        react_loop(messages, specs, t as Transport, _noop_event);
        assert paths == ["public/a"];
        assert messages[2]["content"] == tmp;
        assert "approval unavailable" in messages[3]["content"];
    } finally {
        set_tool_workspace(previous);
        if old is None {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        } else {
            os.environ["JACKAL_AGENT_DIR"] = old;
        }
        shutil.rmtree(tmp, ignore_errors=True);
    }
}

test "side-effect tool is a barrier between parallel reads" {
    order: list[str] = [];
    def _rec(label: str) -> any {
        def _h(args: dict[str, any]) -> str {
            order.append(label);
            return label;
        }
        return _h;
    }
    specs = [ToolSpec(name="read_file", handler=_rec("r")), ToolSpec(name="write_file", handler=_rec("w"))];
    t = BatchTransport(calls=[["read_file", "{\"a\": 1}"], ["write_file", "{}"], ["read_file", "{\"a\": 2}"]]);
    messages: list[dict[str, any]] = [{"role": "user", "content": "go"}];
    react_loop(messages, specs, t as Transport, _noop_event);
    assert order == ["r", "w", "r"];
    assert [m["content"] for m in messages if m["role"] == "tool"] == ["r", "w", "r"];
}

test "cancel during a parallel batch fills cancelled results for unstarted calls" {
    cancel = TurnCancel();
    def _cancel_now(args: dict[str, any]) -> str {
        cancel.cancelled = True;
        return "first";
    }
    specs = [ToolSpec(name="read_file", handler=_cancel_now), ToolSpec(name="grep", handler=_cancel_now)];
    t = BatchTransport(calls=[["read_file", "{}"], ["grep", "{}"]]);
    messages: list[dict[str, any]] = [{"role": "user", "content": "go"}];
    _events.clear();
    react_loop(messages, specs, t as Transport, _noop_event, cancel=cancel);
    tool_msgs = [m for m in messages if m["role"] == "tool"];
    assert [m["tool_call_id"] for m in tool_msgs] == ["c0", "c1"];
    assert _events[-1][0] == "cancelled";
}

test "steering text is injected after tool results before the next request" {
    queue: list[str] = ["focus on tests"];
    def _steer -> str {
        return queue.pop(0) if queue else "";
    }
    cancel = TurnCancel(steer=_steer);
    specs = [ToolSpec(name="echo", handler=_tool_echo)];
    messages: list[dict[str, any]] = [{"role": "user", "content": "echo hi"}];
    _events.clear();
    assert react_loop(messages, specs, ScriptedTransport() as Transport, _noop_event, cancel=cancel) == "done";
    assert [m["role"] for m in messages] == ["user", "assistant", "tool", "user", "assistant"];
    assert messages[3]["content"] == "focus on tests";
    assert ["steering", {"text": "focus on tests"}] in _events;
    assert queue == [];
}

test "steering is not polled on a final answer so queued text stays for the UI" {
    queue: list[str] = ["later"];
    def _steer -> str {
        return queue.pop(0) if queue else "";
    }
    cancel = TurnCancel(steer=_steer);
    messages: list[dict[str, any]] = [{"role": "user", "content": "hi"}];
    react_loop(messages, [], BatchTransport(calls=[]) as Transport, _noop_event, cancel=cancel);
    assert queue == ["later"];
}

test "anthropic prefix routes to the native Claude transport" {
    assert provider_for("anthropic/claude-sonnet-5") == "anthropic";
    assert provider_for("openrouter/anthropic/claude-sonnet-5") == "openrouter";
    t = make_transport("anthropic/claude-sonnet-5", "high");
    assert isinstance(t, AnthropicTransport);
    assert t.model == "claude-sonnet-5";
    assert t.base_url.rstrip("/").endswith("/v1");
}

test "anthropic body converts a tool roundtrip into Claude blocks" {
    t = AnthropicTransport(model="claude-sonnet-5", thinking="high");
    msgs: list[dict[str, any]] = [
        {"role": "system", "content": "be terse"},
        {"role": "user", "content": "read two files"},
        {
            "role": "assistant",
            "content": "",
            "tool_calls": [
                {"id": "toolu_1", "type": "function", "function": {"name": "read", "arguments": "{\"path\": \"a\"}"}},
                {"id": "toolu_2", "type": "function", "function": {"name": "read", "arguments": ""}},
            ],
        },
        {"role": "tool", "tool_call_id": "toolu_1", "content": "A"},
        {"role": "tool", "tool_call_id": "toolu_2", "content": "B"},
    ];
    tools = [{"type": "function", "function": {"name": "read", "description": "r", "parameters": {"type": "object"}}}];
    body = t._build_body(msgs, tools);
    assert body["system"] == "be terse";
    assert [m["role"] for m in body["messages"]] == ["user", "assistant", "user"];
    uses = body["messages"][1]["content"];
    assert [u["type"] for u in uses] == ["tool_use", "tool_use"];
    assert uses[0]["input"] == {"path": "a"};
    assert uses[1]["input"] == {};
    results = body["messages"][2]["content"];
    assert [(r["tool_use_id"], r["content"]) for r in results] == [("toolu_1", "A"), ("toolu_2", "B")];
    assert body["tools"][0]["input_schema"] == {"type": "object"};
    assert "thinking" not in body;
    fresh = t._build_body([{"role": "user", "content": "hi"}], []);
    assert fresh["thinking"]["budget_tokens"] < fresh["max_tokens"];
    assert "tools" not in fresh;
}

test "anthropic stream parse yields text, usage, and interleaved tool calls" {
    events: list[dict[str, any]] = [
        {"type": "message_start", "message": {"usage": {"input_tokens": 10, "cache_read_input_tokens": 90, "cache_creation_input_tokens": 5, "output_tokens": 1}}},
        {"type": "content_block_start", "index": 0, "content_block": {"type": "thinking", "thinking": ""}},
        {"type": "content_block_delta", "index": 0, "delta": {"type": "thinking_delta", "thinking": "hmm"}},
        {"type": "content_block_start", "index": 1, "content_block": {"type": "text", "text": ""}},
        {"type": "content_block_delta", "index": 1, "delta": {"type": "text_delta", "text": "ok"}},
        {"type": "content_block_start", "index": 2, "content_block": {"type": "tool_use", "id": "toolu_x", "name": "read", "input": {}}},
        {"type": "content_block_delta", "index": 2, "delta": {"type": "input_json_delta", "partial_json": "{\"pa"}},
        {"type": "content_block_delta", "index": 2, "delta": {"type": "input_json_delta", "partial_json": "th\": \"a\"}"}},
        {"type": "content_block_start", "index": 3, "content_block": {"type": "tool_use", "id": "toolu_y", "name": "ls", "input": {}}},
        {"type": "message_delta", "delta": {"stop_reason": "tool_use"}, "usage": {"output_tokens": 42}},
        {"type": "message_stop"},
    ];
    lines: list[str] = [];
    for ev in events {
        lines.append("event: " + str(ev["type"]));
        lines.append("data: " + json.dumps(ev));
        lines.append("");
    }
    out = list(anthropic_parse(iter(lines)));
    assert [c["content"] for c in out if "content" in c] == ["ok"];
    usage = [c["usage"] for c in out if "usage" in c][0];
    assert usage["prompt_tokens"] == 105;
    assert usage["completion_tokens"] == 42;
    assert usage["prompt_tokens_details"]["cached_tokens"] == 90;
    calls = out[-1]["tool_calls"];
    assert [(c["id"], c["function"]["name"], c["function"]["arguments"]) for c in calls] == [
        ("toolu_x", "read", "{\"path\": \"a\"}"),
        ("toolu_y", "ls", "{}"),
    ];
}

test "anthropic stream parse surfaces error events and truncated streams" {
    err = list(anthropic_parse(iter([
        "data: " + json.dumps({"type": "message_start", "message": {"usage": {"input_tokens": 1}}}),
        "data: " + json.dumps({"type": "error", "error": {"type": "overloaded_error", "message": "Overloaded"}}),
    ])));
    assert err == [{"error": "Claude overloaded_error: Overloaded"}];
    cut = list(anthropic_parse(iter([
        "data: " + json.dumps({"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": "par"}}),
    ])));
    assert cut[0] == {"content": "par"};
    assert "error" in cut[-1];
}
