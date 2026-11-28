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
