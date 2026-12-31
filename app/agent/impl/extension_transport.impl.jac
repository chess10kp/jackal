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
