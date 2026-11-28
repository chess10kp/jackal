impl pi_settings_path -> str {
    return os.path.join(pi_agent_dir(), "settings.json");
}

impl pi_settings -> dict[str, any] {
    path = pi_settings_path();
    if not os.path.isfile(path) {
        return {};
    }
    fh: any = None;
    try {
        fh = open(path, "r", encoding="utf-8");
        raw: any = json.load(fh);
    } except (OSError, ValueError) {
        return {};
    } finally {
        if fh is not None {
            fh.close();
        }
    }
    return raw if isinstance(raw, dict) else {};
}

impl pi_models_json_path -> str {
    return os.path.join(pi_agent_dir(), "models.json");
}

impl pi_models_openai_base -> str {
    path = pi_models_json_path();
    if not os.path.isfile(path) {
        return "";
    }
    fh: any = None;
    try {
        fh = open(path, "r", encoding="utf-8");
        raw: any = json.load(fh);
    } except (OSError, ValueError) {
        return "";
    } finally {
        if fh is not None {
            fh.close();
        }
    }
    if not isinstance(raw, dict) {
        return "";
    }
    providers: any = raw.get("providers", {});
    if not isinstance(providers, dict) {
        return "";
    }
    openai: any = providers.get("openai", {});
    if not isinstance(openai, dict) {
        return "";
    }
    base: any = openai.get("baseUrl", openai.get("base_url", ""));
    if isinstance(base, str) and base.strip() {
        return base.strip().rstrip("/");
    }
    return "";
}

impl pi_default_model -> str {
    saved = pi_settings();
    if not saved {
        return "";
    }
    provider = str(saved.get("defaultProvider", "") or "").strip();
    model_id = str(saved.get("defaultModel", "") or "").strip();
    if not model_id {
        return "";
    }
    if provider {
        if provider in PROVIDER_ROUTES and route_available(provider) {
            return provider + "/" + model_id;
        }
        if provider not in PROVIDER_ROUTES {
            return "";
        }
    }
    for prov in PROVIDER_ROUTES {
        pid = str(prov);
        if pid == "mock" or not route_available(pid) {
            continue;
        }
        raw: any = PROVIDER_ROUTES[prov];
        route: dict[str, any] = raw if isinstance(raw, dict) else {};
        models: any = route.get("models", []);
        if isinstance(models, list) and model_id in models {
            return pid + "/" + model_id;
        }
    }
    return "";
}

impl pi_suggested_model -> str {
    from_pi = pi_default_model();
    if from_pi {
        return from_pi;
    }
    for prov in PROVIDER_ROUTES {
        pid = str(prov);
        if pid == "mock" or pid == "openai" or pid == "openrouter" {
            continue;
        }
        if not route_available(pid) {
            continue;
        }
        raw: any = PROVIDER_ROUTES[prov];
        route: dict[str, any] = raw if isinstance(raw, dict) else {};
        models: any = route.get("models", []);
        if not isinstance(models, list) or not models {
            continue;
        }
        if not provider_configured(pid) {
            continue;
        }
        return pid + "/" + str(models[0]);
    }
    if route_available("openrouter") {
        return "openrouter/anthropic/claude-sonnet-5";
    }
    if provider_configured("openai") {
        return "openai/gpt-5";
    }
    return "openai/gpt-5";
}

impl pi_models_store_path -> str {
    return os.path.join(pi_agent_dir(), "models-store.json");
}

impl pi_models_store -> any {
    path = pi_models_store_path();
    if not os.path.isfile(path) {
        return {};
    }
    fh: any = None;
    try {
        fh = open(path, "r");
        raw: any = json.load(fh);
    } except (OSError, ValueError) {
        return {};
    } finally {
        if fh is not None {
            fh.close();
        }
    }
    if isinstance(raw, dict) {
        return raw;
    }
    return {};
}

impl pi_provider_models(provider: str) -> list[str] {
    store: dict[str, any] = pi_models_store();
    row: any = store.get(provider, None);
    if not isinstance(row, dict) {
        return [];
    }
    raw: any = row.get("models", []);
    out: list[str] = [];
    if isinstance(raw, list) {
        for m in raw {
            ident: str = "";
            if isinstance(m, str) {
                ident = m;
            } elif isinstance(m, dict) {
                ident = str(m.get("id", ""));
            }
            if ident {
                out.append(ident);
            }
        }
    }
    return out;
}
