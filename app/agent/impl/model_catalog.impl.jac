impl _now_ms -> int {
    return int(time.time() * 1000);
}

impl _ttl_ms -> int {
    raw = os.environ.get("JACKAL_CATALOG_TTL_MS", "");
    if not raw {
        return CATALOG_TTL_MS;
    }
    try {
        val = int(raw);
    } except ValueError {
        return CATALOG_TTL_MS;
    }
    if val < 0 {
        return CATALOG_TTL_MS;
    }
    return val;
}

impl _parse_models_payload(payload: any) -> list[str] {
    out: list[str] = [];
    if not isinstance(payload, dict) {
        return out;
    }
    data: any = payload.get("data");
    if not isinstance(data, list) {
        return out;
    }
    for row in data {
        if len(out) >= MAX_CATALOG_MODELS {
            break;
        }
        if not isinstance(row, dict) {
            continue;
        }
        mid: any = row.get("id");
        if not isinstance(mid, str) or not mid {
            continue;
        }
        if mid in out {
            continue;
        }
        out.append(mid);
    }
    return out;
}

impl _entry_is_fresh(cached: dict[str, any] | None, now_ms: int, ttl_ms: int) -> bool {
    if cached is None {
        return False;
    }
    fetched: any = cached.get("fetched_ms", 0);
    if not isinstance(fetched, int) or fetched <= 0 {
        return False;
    }
    models: any = cached.get("models");
    if not isinstance(models, list) or not models {
        return False;
    }
    return now_ms - fetched < ttl_ms;
}

impl _merge_catalog_result(
    provider: str, fetched: list[str], fallback: list[str], now_ms: int
) -> list[str] {
    if fetched {
        _CATALOG_CACHE[provider] = {
            "models": list(fetched),
            "fetched_ms": now_ms,
            "account": account_revision() if provider == "openai" else "",
        };
        return list(fetched);
    }
    stale: any = _CATALOG_CACHE.get(provider);
    if isinstance(stale, dict) {
        models: any = stale.get("models");
        if isinstance(models, list) and models {
            return list(models);
        }
    }
    return list(fallback);
}

impl _static_models(route: dict[str, any] | None) -> list[str] {
    if route is None {
        return [];
    }
    raw: any = route.get("models", []);
    if not isinstance(raw, list) {
        return [];
    }
    out: list[str] = [];
    for m in raw {
        if isinstance(m, str) and m {
            out.append(m);
        }
    }
    return out;
}

impl _pi_models_for(provider: str) -> list[str] {
    try {
        return pi_provider_models(provider);
    } except Exception {
        return [];
    }
}

impl _merge_models(primary: list[str], extra: list[str]) -> list[str] {
    out: list[str] = [];
    seen: set[str] = set();
    for m in extra {
        if m and m not in seen {
            out.append(m);
            seen.add(m);
        }
    }
    for m in primary {
        if m and m not in seen {
            out.append(m);
            seen.add(m);
        }
    }
    return out;
}

impl _is_local_route(route: dict[str, any] | None) -> bool {
    if route is None {
        return True;
    }
    base = str(route.get("base_url", ""));
    return base.startswith("local://") or not base;
}

impl _fetch_route_models(route: dict[str, any]) -> list[str] {
    if _is_local_route(route) {
        return [];
    }
    if route.get("authType") == "oauth" and route.get("key_env") != "ANTHROPIC_API_KEY" {
        return fetch_account_models();
    }
    try {
        base = str(route.get("base_url", ""));
        url = base.rstrip("/") + "/models";
        headers: dict[str, str] = {};
        key_env = str(route.get("key_env", ""));
        api_key = os.environ.get(key_env, "") if key_env else "";
        if key_env == "ANTHROPIC_API_KEY" {
            headers = anthropic_headers();
        } elif api_key {
            headers["Authorization"] = "Bearer " + api_key;
        }
        req = urllib.request.Request(url, headers=headers);
        r: any = None;
        with released() {
            r = urllib.request.urlopen(req, timeout=5.0);
        }
        try {
            if int(r.status) != 200 {
                return [];
            }
            raw: bytes = b"";
            with released() {
                raw = r.read();
            }
            return _parse_models_payload(json.loads(raw.decode("utf-8")));
        } finally {
            r.close();
        }
    } except Exception {
        return [];
    }
}

impl catalog_models(provider: str) -> list[str] {
    if not route_available(provider) {
        return [];
    }
    route: dict[str, any] | None = None;
    raw_route: any = PROVIDER_ROUTES.get(provider);
    if isinstance(raw_route, dict) {
        route = raw_route;
    }
    if (_is_local_route(route)) {
        return _static_models(route);
    }
    cached: any = _CATALOG_CACHE.get(provider);
    if provider == "openai"
        and isinstance(cached, dict)
        and cached.get("account") != account_revision()
    {
        cached = None;
    }
    from_pi: list[str] = _pi_models_for(provider);
    models: any = cached.get("models") if isinstance(cached, dict) else None;
    if (isinstance(models, list) and models) {
        if not _entry_is_fresh(cached, _now_ms(), _ttl_ms()) {
            _schedule_catalog_refresh(provider);
        }
        return _merge_models(list(models), from_pi);
    }
    _schedule_catalog_refresh(provider);
    return _merge_models(_static_models(route), from_pi);
}

impl warm_model_catalog {
    for prov in PROVIDER_ROUTES {
        if not route_available(str(prov)) {
            continue;
        }
        _schedule_catalog_refresh(str(prov));
    }
}

impl refresh_model_catalog -> dict[str, int] {
    counts: dict[str, int] = {};
    for prov in PROVIDER_ROUTES {
        provider = str(prov);
        if not route_available(provider) {
            continue;
        }
        raw_route: any = PROVIDER_ROUTES[prov];
        route: dict[str, any] = raw_route if isinstance(raw_route, dict) else {};
        if _is_local_route(route) {
            continue;
        }
        fetched = _fetch_route_models(route);
        shown = _merge_catalog_result(provider, fetched, _static_models(route), _now_ms());
        counts[provider] = len(shown);
    }
    return counts;
}

impl _refresh_one(provider: str) {
    try {
        if not route_available(provider) {
            _CATALOG_REFRESHING.pop(provider, None);
            return;
        }
        revision = account_revision() if provider == "openai" else "";
        raw_route: any = PROVIDER_ROUTES.get(provider);
        route: dict[str, any] = raw_route if isinstance(raw_route, dict) else {};
        if not _is_local_route(route) {
            fetched: list[str] = _fetch_route_models(route);
            if provider != "openai" or revision == account_revision() {
                _merge_catalog_result(provider, fetched, _static_models(route), _now_ms());
            }
        }
    } except Exception {} finally {
        _CATALOG_REFRESHING.pop(provider, None);
    }
}

impl _schedule_catalog_refresh(provider: str) {
    if _CATALOG_REFRESHING.get(provider, False) {
        return;
    }
    _CATALOG_REFRESHING[provider] = True;
    start_session_thread(_refresh_one, (provider, ), "jackal-catalog");
}

impl invalidate_openai_catalog {
    _CATALOG_CACHE.pop("openai", None);
}

impl fetch_account_models -> list[str] {
    out: list[str] = [];
    try {
        if not configured_account() {
            return out;
        }
        payload = request_json(
            CODEX_BASE + "/models?client_version=" + CODEX_VERSION, bearer=access_token()
        );
        rows: any = payload.get("models", []);
        if not isinstance(rows, list) {
            return out;
        }
        for row in rows {
            if isinstance(row, dict) and row.get("visibility", "list") == "list" {
                slug: any = row.get("slug") or row.get("id");
                if isinstance(slug, str) and slug and slug not in out {
                    _OPENAI_LABELS["openai/" + slug] = str(row.get("display_name", slug));
                    out.append(slug);
                }
            }
        }
    } except Exception {}
    return out;
}

impl account_model_label(model: str) -> str {
    return _OPENAI_LABELS.get(model, "Continue with ChatGPT");
}
