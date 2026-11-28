impl pi_config_paths -> dict[str, str] {
    base = pi_agent_dir();
    return {
        "auth": os.path.join(base, "auth.json"),
        "settings": pi_settings_path(),
        "models": pi_models_json_path(),
        "mcp": os.path.join(base, "mcp.json"),
    };
}

impl pi_config_present -> list[str] {
    found: list[str] = [];
    paths = pi_config_paths();
    for key in ["auth", "settings", "models", "mcp"] {
        path = str(paths.get(key, ""));
        if path and os.path.isfile(path) {
            found.append(key);
        }
    }
    return found;
}

impl prune_duplicate_credentials -> list[str] {
    pi_data = load_auth_file(pi_agent_auth_path());
    if not pi_data {
        return [];
    }
    path = resolve_auth_path();
    mine = load_auth_file(path);
    if not mine {
        return [];
    }
    pruned: list[str] = [];
    kept = mine;
    for key in mine {
        provider = str(key);
        if provider in pi_data {
            kept = credential_remove(kept, provider);
            pruned.append(provider);
        }
    }
    if pruned {
        save_auth_file(path, kept);
    }
    return pruned;
}

impl pi_connected(provider: str) -> bool {
    if not provider {
        return False;
    }
    try {
        return has_credential(load_auth_file(pi_agent_auth_path()), provider);
    } except Exception {
        return False;
    }
}

impl connect_from_pi(provider: str = "") -> dict[str, any] {
    pi_data = load_auth_file(pi_agent_auth_path());
    adopted: list[str] = [];
    unsupported: list[str] = [];
    for key in pi_data {
        name = str(key);
        if provider and name != provider {
            continue;
        }
        if name in PROVIDER_ROUTES {
            adopted.append(name);
        } else {
            unsupported.append(name);
        }
    }
    pruned = prune_duplicate_credentials();
    try {
        import_pi_accounts("provider");
    } except Exception {}
    accounts: list[str] = [];
    for key in pi_data {
        name: str = str(key);
        if name != "openai" {
            continue;
        }
        cred: any = pi_data[key];
        if not isinstance(cred, dict) {
            continue;
        }
        if str(cred.get("type", "")) != "oauth" {
            continue;
        }
        accounts.append(name);
    }
    status: any = {"checked": False};
    if accounts {
        try {
            status = pi_account_status();
        } except Exception {
            status = {"checked": False};
        }
    }
    hydrated: list[str] = [];
    try {
        hydrated = hydrate_auth_environment();
    } except Exception {
        hydrated = [];
    }
    base = pi_models_openai_base();
    suggested = pi_default_model();
    path_map = pi_config_paths();
    present = pi_config_present();
    out: dict[str, any] = {
        "paths": path_map,
        "present": present,
        "adopted": adopted,
        "unsupported": unsupported,
        "pruned": pruned,
        "accounts": accounts,
        "account_status": status,
        "hydrated": hydrated,
        "openai_compat_base": base,
        "default_model": suggested,
        "wanted": provider,
    };
    return out;
}

impl format_connect_report(result: dict[str, any]) -> str {
    paths: any = result.get("paths", {});
    present: list[str] = list(result.get("present", []));
    adopted: list[str] = list(result.get("adopted", []));
    unsupported: list[str] = list(result.get("unsupported", []));
    pruned: list[str] = list(result.get("pruned", []));
    accounts: list[str] = list(result.get("accounts", []));
    status: any = result.get("account_status", {});
    wanted = str(result.get("wanted", ""));
    lines: list[str] = [];
    if not present {
        lines.append("no pi configuration found (looked in " + str(paths.get("auth", "")) + ")");
        lines.append("pi stores credentials in <agent-dir>/auth.json — set PI_CODING_AGENT_DIR to point at it");
        return "\n".join(lines);
    }
    if adopted {
        prefix = "reusing pi credential: " if wanted else "reusing pi credentials: ";
        lines.append(prefix + ", ".join(adopted));
    } elif not unsupported {
        if wanted {
            lines.append("pi has no credential for " + wanted);
        } else {
            lines.append("pi has no stored credentials to reuse");
        }
    }
    if unsupported {
        lines.append("pi-only providers (no jackal route): " + ", ".join(unsupported));
    }
    if pruned {
        lines.append("removed duplicate entries from jackal's own auth.json: " + ", ".join(pruned));
    }
    if accounts {
        usable: bool = False;
        detail: str = "not verified";
        if isinstance(status, dict) {
            usable = bool(status.get("ok", False));
            if bool(status.get("checked", False)) {
                detail = "verified";
            }
        }
        if usable {
            lines.append(
                "imported pi's ChatGPT login ("
                    + ", ".join(accounts)
                    + "): "
                    + detail
                    + " — openai/* models work without /login openai"
            );
        } else {
            err = "";
            if isinstance(status, dict) {
                err = str(status.get("error", ""))[:160];
            }
            if not err {
                err = "no refreshable token";
            }
            lines.append(
                "imported pi's ChatGPT login ("
                    + ", ".join(accounts)
                    + ") but it is not usable: "
                    + err
                    + " — sign in again with `pi` and rerun /connect, or use /login openai"
            );
        }
    }
    base = str(result.get("openai_compat_base", "") or "");
    if base {
        lines.append("pi models.json endpoint: " + base);
    }
    suggested = str(result.get("default_model", "") or "");
    if suggested {
        lines.append("pi default model: " + suggested);
    }
    seen: list[str] = [];
    for key in ["auth", "settings", "models", "mcp"] {
        if key in present {
            seen.append(key + "=" + str(paths.get(key, "")));
        }
    }
    if seen {
        lines.append("sources: " + ", ".join(seen));
    }
    return "\n".join(lines);
}

impl _jwt_claim(token: str, claim: str) -> str {
    parts: list[str] = str(token).split(".");
    if len(parts) < 2 {
        return "";
    }
    payload: str = parts[1];
    pad: int = (4 - len(payload) % 4) % 4;
    payload = payload + ("=" * pad);
    raw: any = None;
    try {
        raw = json.loads(base64.urlsafe_b64decode(payload.encode("ascii")).decode("utf-8"));
    } except Exception {
        raw = None;
    }
    if not isinstance(raw, dict) {
        return "";
    }
    got: any = raw.get(claim, "");
    if isinstance(got, str) {
        return got;
    }
    return "";
}

impl pi_account_status(provider: str = "") -> any {
    out: dict[str, any] = {};
    out["ok"] = False;
    out["error"] = "";
    out["checked"] = False;
    try {
        if not configured_account() {
            return out;
        }
    } except Exception {
        return out;
    }
    out["checked"] = True;
    token: str = "";
    try {
        token = access_token();
    } except Exception as e {
        raw_err: str = str(e);
        if "400" in raw_err or "invalid_grant" in raw_err {
            raw_err = "OpenAI rejected the stored refresh token (expired or revoked)";
        }
        out["error"] = raw_err;
        return out;
    }
    if token {
        out["ok"] = True;
    }
    return out;
}

impl _pi_scope_list(raw: any) -> list[str] {
    if isinstance(raw, list) {
        return [str(x) for x in raw if str(x)];
    }
    if isinstance(raw, str) {
        return raw.split();
    }
    return [];
}

impl import_pi_accounts(format: str = "provider") -> list[str] {
    if format != "provider" {
        return [];
    }
    pi_data = load_auth_file(pi_agent_auth_path());
    if not pi_data {
        return [];
    }
    store: dict[str, any] = read_accounts();
    active: str = str(store.get("active", ""));
    current: any = None;
    if active {
        current = store["accounts"].get(active, None);
    }
    already: bool = isinstance(current, dict) and bool(current.get("refresh", ""));
    if already {
        return [];
    }
    imported: list[str] = [];
    for key in pi_data {
        provider: str = str(key);
        if provider != "openai" {
            continue;
        }
        cred: any = pi_data[key];
        if not isinstance(cred, dict) {
            continue;
        }
        if str(cred.get("type", "")) != "oauth" {
            continue;
        }
        access: str = str(cred.get("access", ""));
        refresh: str = str(cred.get("refresh", ""));
        if not access or not refresh {
            continue;
        }
        scopes: list[str] = _pi_scope_list(cred.get("scopes", []));
        if "chatgpt.tokens.use.direct" not in scopes {
            scopes.append("chatgpt.tokens.use.direct");
        }
        expires_ms: int = 0;
        expires: any = cred.get("expires", 0);
        if isinstance(expires, (int, float)) {
            expires_ms = int(expires);
        }
        client: str = str(cred.get("clientId", ""));
        if not client {
            client = "dynamic_agent_client";
        }
        subject: str = _jwt_claim(access, "sub");
        if not subject {
            subject = "pi-" + provider;
        }
        record: dict[str, any] = {};
        record["type"] = "oauth";
        record["client_id"] = client;
        record["host_id"] = host_identity();
        record["subject"] = subject;
        record["email"] = _jwt_claim(access, "email");
        record["id_token"] = "";
        record["access"] = access;
        record["refresh"] = refresh;
        record["expires"] = expires_ms;
        record["scopes"] = scopes;
        save_account(record);
        imported.append(provider);
        break;
    }
    return imported;
}
