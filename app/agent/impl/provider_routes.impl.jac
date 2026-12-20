impl route_available(provider: str) -> bool {
    gate: str = str(OPT_IN_ROUTES.get(provider, "") or "");
    if not gate {
        return True;
    }
    flag = os.environ.get(gate, "").strip().lower();
    if flag == "1" or flag == "true" or flag == "yes" or flag == "on" {
        return True;
    }
    off = os.environ.get(gate, "").strip().lower();
    if off == "0" or off == "false" or off == "no" or off == "off" {
        return False;
    }
    raw: any = PROVIDER_ROUTES.get(provider);
    route: dict[str, any] = raw if isinstance(raw, dict) else {};
    key_env = str(route.get("key_env", "") or "");
    if key_env and os.environ.get(key_env, "") {
        return True;
    }
    try {
        stored = load_auth_merged(resolve_auth_path());
        if has_credential(stored, provider) {
            return True;
        }
    } except Exception {}
    return False;
}

impl provider_configured(provider: str) -> bool {
    if provider == "mock" {
        return True;
    }
    if provider == "openai" {
        try {
            return configured_account();
        } except Exception {
            return False;
        }
    }
    raw: any = PROVIDER_ROUTES.get(provider);
    if not isinstance(raw, dict) {
        return False;
    }
    key_env = str(raw.get("key_env", "") or "");
    if key_env and os.environ.get(key_env, "") {
        return True;
    }
    try {
        stored = load_auth_merged(resolve_auth_path());
        return has_credential(stored, provider);
    } except Exception {
        return False;
    }
}
