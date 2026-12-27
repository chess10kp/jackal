impl Transport._build_body(
    messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
) -> dict[str, any] {
    body: dict[str, any] = {
        "model": self.model,
        "messages": messages,
        "stream": True,
        "stream_options": {"include_usage": True},
    };
    if tool_defs {
        body["tools"] = tool_defs;
    }
    if self.thinking {
        body["reasoning"] = {"effort": self.thinking};
    }
    return body;
}

impl Transport.stream(
    messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
) -> Iterator[dict[str, any]] {
    body = self._build_body(messages, tool_defs);
    headers: dict[str, str] = {};
    if self.api_key {
        headers["Authorization"] = "Bearer " + self.api_key;
    }
    url = self.base_url.rstrip("/") + "/chat/completions";
    yield from self._open_stream(url, headers, body);
}

impl Transport._notify_response(status: int, headers: dict[str, str]) {
    if self.hook_bridge is None {
        return;
    }
    try {
        fire_hook(
            self.hook_bridge as PluginBridge,
            "after_provider_response",
            {"status": status, "headers": dict(headers)},
            timeout=self.hook_timeout,
        );
    } except Exception {}
}

impl Transport._record_usage(usage: dict[str, any], secs: float) {
    path: str = os.environ.get("JACKAL_USAGE_LOG", "");
    if not path {
        return;
    }
    details: any = usage.get("prompt_tokens_details") or {};
    row: dict[str, any] = {
        "ts": time.time(),
        "role": self.role,
        "model": self.model,
        "prompt_tokens": int(usage.get("prompt_tokens", 0) or 0),
        "completion_tokens": int(usage.get("completion_tokens", 0) or 0),
        "cached_tokens": int(details.get("cached_tokens", 0) or 0) if isinstance(details, dict) else 0,
        "secs": round(secs, 3),
    };
    try {
        lf: any = open(path, "a", encoding="utf-8");
        lf.write(json.dumps(row) + "\n");
        lf.close();
    } except Exception {}
}

impl Transport._open_stream(
    url: str, headers: dict[str, str], body: dict[str, any]
) -> Iterator[dict[str, any]] {
    started: float = time.time();
    req = urllib.request.Request(
        url,
        data=json.dumps(body).encode("utf-8"),
        headers={**headers, "Content-Type": "application/json"},
        method="POST",
    );
    r: any = None;
    def _lines(response: any) -> Iterator[str] {
        while True {
            raw: bytes = b"";
            with released() {
                raw = response.readline();
            }
            if not raw {
                return;
            }
            yield raw.decode("utf-8", "replace").rstrip("\r\n");
        }
    }
    try {
        try {
            with released() {
                r = urllib.request.urlopen(req, timeout=300.0);
            }
        } except urllib.error.HTTPError as e {
            hdrs: dict[str, str] = {};
            for (hk, hv) in e.headers.items() {
                hdrs[str(hk)] = str(hv);
            }
            self._notify_response(int(e.code), hdrs);
            detail_raw: bytes = b"";
            with released() {
                detail_raw = e.read();
            }
            detail = detail_raw.decode("utf-8", "replace")[:400];
            yield {"error": f"HTTP {e.code}: {detail}"};
            return;
        }
        rhdrs: dict[str, str] = {};
        for (hk, hv) in r.headers.items() {
            rhdrs[str(hk)] = str(hv);
        }
        self._notify_response(int(r.status), rhdrs);
        for chunk in self._parse_events(_lines(r)) {
            if "usage" in chunk {
                self._record_usage(chunk["usage"], time.time() - started);
            }
            yield chunk;
        }
    } finally {
        if r is not None {
            r.close();
        }
    }
}

impl Transport._parse_events(lines: Iterator[str]) -> Iterator[dict[str, any]] {
    calls: dict[int, dict[str, any]] = {};
    usage_seen: dict[str, any] = {};
    for line in lines {
        if not line.startswith("data: ") {
            continue;
        }
        payload: str = line[len("data: "):];
        if payload == "[DONE]" {
            break;
        }
        chunk: any = json.loads(payload);
        if chunk.get("usage") {
            usage_seen = dict(chunk["usage"]);
        }
        choices: any = chunk.get("choices") or [];
        if not choices {
            continue;
        }
        delta: any = choices[0].get("delta", {});
        piece: any = delta.get("content");
        if piece {
            yield {"content": str(piece)};
        }
        for raw_tc in delta.get("tool_calls", []) {
            tc: any = raw_tc;
            idx = int(tc.get("index", 0));
            acc = calls.get(idx);
            if acc is None {
                acc = {
                    "id": tc.get("id", ""),
                    "type": "function",
                    "function": {"name": "", "arguments": ""},
                };
                calls[idx] = acc;
            }
            fn: any = tc.get("function", {});
            if fn.get("id") {
                acc["id"] = fn["id"];
            }
            if fn.get("name") {
                acc["function"]["name"] = str(acc["function"]["name"]) + str(fn["name"]);
            }
            if fn.get("arguments") {
                acc["function"]["arguments"] = str(acc["function"]["arguments"])
                    + str(fn["arguments"]);
            }
        }
    }
    if usage_seen {
        yield {"usage": usage_seen};
    }
    if calls {
        ordered: list[dict[str, any]] = [];
        for i in sorted([k for k in calls]) {
            ordered.append(calls[i]);
        }
        yield {"tool_calls": ordered};
    }
}

impl _mock_last_user(messages: list[dict[str, any]]) -> str {
    for i in range(len(messages) - 1, -1, -1) {
        m: dict[str, any] = messages[i];
        if str(m.get("role", "")) == "user" {
            return str(m.get("content", ""));
        }
    }
    return "";
}

impl _mock_next_response(script_path: str) -> dict[str, any] | None {
    if not script_path or not os.path.exists(script_path) {
        return None;
    }
    try {
        fh: any = open(script_path, "r", encoding="utf-8");
        steps: any = json.loads(fh.read());
        fh.close();
    } except Exception as e {
        return {"error": "mock script unreadable: " + str(e)};
    }
    if not isinstance(steps, list) {
        return {"error": "mock script must be a JSON list"};
    }
    idx: int = _mock_cursor.get(script_path, 0);
    _mock_cursor[script_path] = idx + 1;
    if idx >= len(steps) or not isinstance(steps[idx], dict) {
        return None;
    }
    return steps[idx];
}

impl MockTransport.stream(
    messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
) -> Iterator[dict[str, any]] {
    script_path: str = os.environ.get("JACKAL_MOCK_SCRIPT", "");
    step: dict[str, any] | None = _mock_next_response(script_path);
    log_path: str = os.environ.get("JACKAL_MOCK_LOG", "");
    if log_path {
        tool_names: list[str] = [];
        for d in tool_defs {
            fn: any = d.get("function", {}) if isinstance(d, dict) else {};
            tool_names.append(str(fn.get("name", "")) if isinstance(fn, dict) else "");
        }
        last: dict[str, any] = messages[-1] if messages else {};
        log_entry: dict[str, any] = {
            "call": _mock_cursor.get(script_path, 0),
            "messages": len(messages),
            "last": {"role": str(last.get("role", "")), "content": str(last.get("content", ""))},
            "tools": tool_names,
        };
        try {
            lf: any = open(log_path, "a", encoding="utf-8");
            lf.write(json.dumps(log_entry) + "\n");
            lf.close();
        } except Exception {}
    }
    if step is None {
        step = {"text": "mock: " + _mock_last_user(messages)};
    }
    if "error" in step {
        yield {"error": str(step["error"])};
        return;
    }
    text: str = str(step.get("text", "") or "");
    if len(text) <= 160 {
        if text {
            yield {"content": text};
        }
    } else {
        i: int = 0;
        while i < len(text) {
            yield {"content": text[i:i + 80]};
            i += 80;
        }
    }
    raw_calls: any = step.get("tool_calls", []);
    if isinstance(raw_calls, list) and raw_calls {
        calls: list[dict[str, any]] = [];
        n: int = 0;
        for rc in raw_calls {
            if not isinstance(rc, dict) {
                continue;
            }
            n += 1;
            calls.append({
                "id": "mock_call_" + str(n),
                "type": "function",
                "function": {
                    "name": str(rc.get("name", "")),
                    "arguments": json.dumps(rc.get("args", {})),
                },
            });
        }
        yield {"tool_calls": calls};
    }
}



impl route_opt_in_hint(provider: str) -> str {
    gate: str = str(OPT_IN_ROUTES.get(provider, "") or "");
    if not gate {
        return "";
    }
    return (
        provider
        + " is off by default — set "
        + gate
        + "=1"
        + " (or store a credential) to enable it"
    );
}

impl provider_for(model: str) -> str {
    if model.startswith("openai/") {
        return "openai";
    }
    if model.startswith("anthropic/") {
        return "anthropic";
    }
    if model.startswith("openrouter/") {
        return "openrouter";
    }
    if model.startswith("deepseek/") {
        return "deepseek";
    }
    if model.startswith("zai/") {
        return "zai";
    }
    if model == "mock" or model == "mockllm" or model.startswith("mock/") {
        return "mock";
    }
    if model.startswith("ext/") {
        return "ext";
    }
    return "openai_compat";
}

impl routed_model_id(provider: str, name: str) -> str {
    if provider_for(name) == provider {
        return name;
    }
    return provider + "/" + name;
}

impl credential_error(model: str) -> str {
    try {
        provider = provider_for(model);
        if provider == "openai" {
            return "" if configured_account() else "Use /login openai to continue with ChatGPT";
        }
        if provider == "anthropic" {
            return ""
                if provider_configured("anthropic")
                else "Use /login anthropic (or set ANTHROPIC_API_KEY) to continue with Claude";
        }
        if provider == "ext" {
            return "";
        }
        route: any = PROVIDER_ROUTES.get(provider);
        if route is None {
            return "";
        }
        key_env = str(route.get("key_env", ""));
        if not key_env {
            return "";
        }
        if os.environ.get(key_env, "") {
            return "";
        }
        fix = f'set {key_env}';
        if provider == "openai_compat" {
            fix += " (or point OPENAI_COMPAT_BASE at your endpoint)";
        }
        return (
            f'model "{model}" routes via {provider} — {fix}'
            + " or pick another provider (/model for options)."
        );
    } except Exception {
        return "";
    }
}

impl make_transport(model: str = "", thinking: str = "", hook_bridge: any = None) -> Transport {
    provider = provider_for(model);
    if provider == "ext" {
        provider = "openai_compat";
    }
    prefix = provider + "/";
    stripped = model;
    if model.startswith(prefix) {
        stripped = model[len(prefix):];
    }
    route: dict[str, any] = PROVIDER_ROUTES[provider];
    key_env = str(route.get("key_env", ""));
    api_key = os.environ.get(key_env, "") if key_env else "";
    base_url_env = str(route.get("base_url_env", ""));
    base_url = os.environ.get(base_url_env, str(route["base_url"]))
        if base_url_env
        else str(route["base_url"]);
    if provider == "anthropic" {
        return AnthropicTransport(
            base_url=base_url, model=stripped, thinking=thinking, hook_bridge=hook_bridge
        );
    }
    if provider == "openai" {
        return ChatGPTTransport(
            model=stripped,
            thinking=thinking,
            hook_bridge=hook_bridge,
            account_key=account_revision(),
        );
    }
    if provider == "mock" {
        return MockTransport(base_url=base_url, model=stripped, thinking=thinking);
    }
    return Transport(
        base_url=base_url,
        api_key=api_key,
        model=stripped,
        thinking=thinking,
        hook_bridge=hook_bridge,
    );
}

impl ProviderTransport.stream(
    messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
) -> Iterator[dict[str, any]] {
    body = self._build_body(messages, tool_defs);
    headers: dict[str, str] = {};
    if self.api_key {
        headers["Authorization"] = "Bearer " + self.api_key;
    }
    url: str = self.base_url.rstrip("/") + "/chat/completions";
    if self.ext_bridge is not None {
        try {
            prepped = prepare_provider_request(
                self.ext_bridge as PluginBridge, self.model, url, headers, body
            );
            url = str(prepped.get("url", url));
            h2: any = prepped.get("headers");
            if isinstance(h2, dict) {
                headers = h2;
            }
            b2: any = prepped.get("body");
            if isinstance(b2, dict) {
                body = b2;
            }
        } except Exception {}
    }
    yield from self._open_stream(url, headers, body);
}

impl make_ext_transport(
    bridge: PluginBridge | None, model_id: str, thinking: str = ""
) -> ProviderTransport | None {
    cfg = resolve_ext_model(bridge, model_id);
    if cfg is None {
        return None;
    }
    t = ProviderTransport(
        base_url=str(cfg.get("base_url") or "https://api.openai.com/v1"),
        model=str(cfg.get("model", "")),
        thinking=thinking,
    );
    t.ext_bridge = bridge;
    t.ext_cfg = cfg;
    t.hook_bridge = bridge;
    return t;
}

impl ChatGPTTransport.stream(
    messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
) -> Iterator[dict[str, any]] {
    yield from responses_stream(
        self.model, self.thinking, messages, tool_defs, self, self.account_key
    );
}

impl anthropic_messages(messages: list[dict[str, any]]) -> dict[str, any] {
    system_parts: list[str] = [];
    out: list[dict[str, any]] = [];
    def _push(role: str, blocks: list[dict[str, any]]) {
        if not blocks {
            return;
        }
        if out and out[-1]["role"] == role {
            out[-1]["content"].extend(blocks);
        } else {
            out.append({"role": role, "content": blocks});
        }
    }
    def _blocks(content: any) -> list[dict[str, any]] {
        if isinstance(content, str) {
            return [{"type": "text", "text": content}] if content else [];
        }
        blocks: list[dict[str, any]] = [];
        for part in (content if isinstance(content, list) else []) {
            if not isinstance(part, dict) {
                continue;
            }
            kind = str(part.get("type", ""));
            if kind == "text" and part.get("text") {
                blocks.append({"type": "text", "text": str(part["text"])});
            } elif kind == "image_url" {
                iu: any = part.get("image_url");
                url = str(iu.get("url", "") if isinstance(iu, dict) else iu or "");
                if url.startswith("data:") and ";base64," in url {
                    pieces = url[5:].split(";base64,", 1);
                    head = pieces[0];
                    data = pieces[1];
                    blocks.append({
                        "type": "image",
                        "source": {"type": "base64", "media_type": head, "data": data},
                    });
                } elif url {
                    blocks.append({"type": "image", "source": {"type": "url", "url": url}});
                }
            }
        }
        return blocks;
    }
    for m in messages {
        role = str(m.get("role", ""));
        if role == "system" or role == "developer" {
            text = " ".join([b["text"] for b in _blocks(m.get("content"))]);
            if text {
                system_parts.append(text);
            }
        } elif role == "tool" {
            result: any = m.get("content");
            _push("user", [{
                "type": "tool_result",
                "tool_use_id": str(m.get("tool_call_id", "")),
                "content": _blocks(result) if isinstance(result, list) else str(result or ""),
            }]);
        } elif role == "assistant" {
            blocks = _blocks(m.get("content"));
            for tc in (m.get("tool_calls") or []) {
                fn: any = tc.get("function", {}) if isinstance(tc, dict) else {};
                args: any = {};
                try {
                    args = json.loads(str(fn.get("arguments") or "{}"));
                } except Exception {
                    args = {};
                }
                blocks.append({
                    "type": "tool_use",
                    "id": str(tc.get("id", "")),
                    "name": str(fn.get("name", "")),
                    "input": args if isinstance(args, dict) else {},
                });
            }
            _push("assistant", blocks);
        } else {
            _push("user", _blocks(m.get("content")));
        }
    }
    return {"system": "\n\n".join(system_parts), "messages": out};
}

impl anthropic_tools(tool_defs: list[dict[str, any]]) -> list[dict[str, any]] {
    tools: list[dict[str, any]] = [];
    for d in tool_defs {
        fn: any = d.get("function", d) if isinstance(d, dict) else {};
        if not isinstance(fn, dict) or not fn.get("name") {
            continue;
        }
        tools.append({
            "name": str(fn["name"]),
            "description": str(fn.get("description", "") or ""),
            "input_schema": fn.get("parameters") or {"type": "object", "properties": {}},
        });
    }
    return tools;
}

impl anthropic_usage(usage: dict[str, any]) -> dict[str, any] {
    fresh = int(usage.get("input_tokens", 0) or 0);
    read = int(usage.get("cache_read_input_tokens", 0) or 0);
    wrote = int(usage.get("cache_creation_input_tokens", 0) or 0);
    return {
        "prompt_tokens": fresh + read + wrote,
        "completion_tokens": int(usage.get("output_tokens", 0) or 0),
        "prompt_tokens_details": {"cached_tokens": read},
    };
}

impl anthropic_parse(lines: Iterator[str]) -> Iterator[dict[str, any]] {
    calls: dict[int, dict[str, any]] = {};
    usage: dict[str, any] = {};
    stopped: bool = False;
    for line in lines {
        if not line.startswith("data:") {
            continue;
        }
        payload = line[5:].strip();
        if not payload {
            continue;
        }
        ev: any = json.loads(payload);
        kind = str(ev.get("type", ""));
        if kind == "error" {
            err: any = ev.get("error") or {};
            yield {
                "error": "Claude "
                    + str(err.get("type", "error"))
                    + ": "
                    + str(err.get("message", ""))
            };
            return;
        } elif kind == "message_start" {
            u: any = (ev.get("message") or {}).get("usage");
            if isinstance(u, dict) {
                usage.update(u as dict[str, any]);
            }
        } elif kind == "content_block_start" {
            block: any = ev.get("content_block") or {};
            if block.get("type") == "tool_use" {
                calls[int(ev.get("index", 0))] = {
                    "id": str(block.get("id", "")),
                    "type": "function",
                    "function": {"name": str(block.get("name", "")), "arguments": ""},
                };
            } elif block.get("type") == "text" and block.get("text") {
                yield {"content": str(block["text"])};
            }
        } elif kind == "content_block_delta" {
            delta: any = ev.get("delta") or {};
            dkind = str(delta.get("type", ""));
            if dkind == "text_delta" and delta.get("text") {
                yield {"content": str(delta["text"])};
            } elif dkind == "input_json_delta" {
                acc = calls.get(int(ev.get("index", 0)));
                if acc is not None {
                    acc["function"]["arguments"] = str(acc["function"]["arguments"])
                        + str(delta.get("partial_json", "") or "");
                }
            }
        } elif kind == "message_delta" {
            u2: any = ev.get("usage");
            if isinstance(u2, dict) {
                for (k, v) in u2.items() {
                    if v is not None {
                        usage[k] = v;
                    }
                }
            }
        } elif kind == "message_stop" {
            stopped = True;
            break;
        }
    }
    if not stopped {
        yield {"error": "Claude stream ended before message_stop"};
        return;
    }
    if usage {
        yield {"usage": anthropic_usage(usage)};
    }
    if calls {
        ordered: list[dict[str, any]] = [];
        for i in sorted([k for k in calls]) {
            acc2 = calls[i];
            if not acc2["function"]["arguments"] {
                acc2["function"]["arguments"] = "{}";
            }
            ordered.append(acc2);
        }
        yield {"tool_calls": ordered};
    }
}

impl AnthropicTransport._build_body(
    messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
) -> dict[str, any] {
    conv = anthropic_messages(messages);
    body: dict[str, any] = {
        "model": self.model,
        "max_tokens": ANTHROPIC_MAX_TOKENS,
        "messages": conv["messages"],
        "stream": True,
    };
    if conv["system"] {
        body["system"] = conv["system"];
    }
    tools = anthropic_tools(tool_defs);
    if tools {
        body["tools"] = tools;
    }
    budget: int = ANTHROPIC_THINKING_BUDGETS.get(self.thinking.lower(), 0) if self.thinking else 0;
    last: list[dict[str, any]] = conv["messages"];
    fresh_turn = (
        bool(last)
        and last[-1]["role"] == "user"
        and not any([b.get("type") == "tool_result" for b in last[-1]["content"]])
    );
    if budget and fresh_turn {
        body["thinking"] = {"type": "enabled", "budget_tokens": budget};
    }
    return body;
}

impl AnthropicTransport.stream(
    messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
) -> Iterator[dict[str, any]] {
    headers: dict[str, str] = {};
    try {
        headers = anthropic_headers();
    } except ValueError as e {
        yield {"error": str(e) or "Use /login anthropic to continue with Claude"};
        return;
    }
    url = self.base_url.rstrip("/") + "/messages";
    yield from self._open_stream(url, headers, self._build_body(messages, tool_defs));
}

impl AnthropicTransport._parse_events(lines: Iterator[str]) -> Iterator[dict[str, any]] {
    yield from anthropic_parse(lines);
}
