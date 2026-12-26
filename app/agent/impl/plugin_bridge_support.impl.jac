impl _path_abspath(p: str) -> str {
    return str(os.path.abspath(p));
}

impl _path_dirname(p: str) -> str {
    return str(os.path.dirname(p));
}

impl resolve_host_mjs(explicit: str = "") -> str {
    if explicit {
        if os.path.isfile(explicit) {
            return _path_abspath(explicit);
        }
        raise FileNotFoundError(f"host.mjs not found: {explicit}");
    }
    install = os.environ.get("JACKAL_ROOT", "");
    candidates: list[str] = [];
    if install {
        candidates.append(os.path.join(install, "app", "plugin_host", "host.mjs"));
        candidates.append(os.path.join(install, "plugin_host", "host.mjs"));
    }
    binary_dir = os.path.dirname(os.path.realpath(sys.executable));
    candidates.append(os.path.join(binary_dir, "..", "lib", "jackal-agent", "plugin_host", "host.mjs"));
    candidates.append(os.path.join(binary_dir, "..", "..", "plugin_host", "host.mjs"));
    if not install {
        mod_dir = _path_dirname(_path_abspath(str(__file__)));
        candidates.append(os.path.join(mod_dir, "..", "plugin_host", "host.mjs"));
        candidates.append(os.path.join(os.getcwd(), "plugin_host", "host.mjs"));
        candidates.append(os.path.join(os.getcwd(), "app", "plugin_host", "host.mjs"));
    }
    for c in candidates {
        if os.path.isfile(c) {
            return _path_abspath(c);
        }
    }
    raise FileNotFoundError("plugin_host/host.mjs not found; set JACKAL_ROOT to the Jackal installation directory");
}

impl resolve_stub_echo(explicit: str = "") -> str {
    if explicit {
        if os.path.isfile(explicit) {
            return _path_abspath(explicit);
        }
        raise FileNotFoundError(f"stub_echo not found: {explicit}");
    }
    host = resolve_host_mjs();
    path = os.path.join(_path_dirname(host), "fixtures", "stub_echo.mjs");
    if not os.path.isfile(path) {
        raise FileNotFoundError(f"stub_echo fixture missing: {path}");
    }
    return path;
}

impl resolve_pi_greet(explicit: str = "") -> str {
    if explicit {
        if os.path.isfile(explicit) {
            return _path_abspath(explicit);
        }
        raise FileNotFoundError(f"pi_greet not found: {explicit}");
    }
    host = resolve_host_mjs();
    path = os.path.join(_path_dirname(host), "fixtures", "pi_greet.mjs");
    if not os.path.isfile(path) {
        raise FileNotFoundError(f"pi_greet fixture missing: {path}");
    }
    return path;
}

impl resolve_pi_ctx_probe(explicit: str = "") -> str {
    if explicit {
        if os.path.isfile(explicit) {
            return _path_abspath(explicit);
        }
        raise FileNotFoundError(f"pi_ctx_probe not found: {explicit}");
    }
    host = resolve_host_mjs();
    path = os.path.join(_path_dirname(host), "fixtures", "pi_ctx_probe.mjs");
    if not os.path.isfile(path) {
        raise FileNotFoundError(f"pi_ctx_probe fixture missing: {path}");
    }
    return path;
}

impl resolve_stub_commands(explicit: str = "") -> str {
    if explicit {
        if os.path.isfile(explicit) {
            return _path_abspath(explicit);
        }
        raise FileNotFoundError(f"stub_commands not found: {explicit}");
    }
    host = resolve_host_mjs();
    path = os.path.join(_path_dirname(host), "fixtures", "stub_commands.mjs");
    if not os.path.isfile(path) {
        raise FileNotFoundError(f"stub_commands fixture missing: {path}");
    }
    return path;
}

impl resolve_pi_gated(explicit: str = "") -> str {
    if explicit {
        if os.path.isfile(explicit) {
            return _path_abspath(explicit);
        }
        raise FileNotFoundError(f"pi_gated not found: {explicit}");
    }
    host = resolve_host_mjs();
    path = os.path.join(_path_dirname(host), "fixtures", "pi_gated.mjs");
    if not os.path.isfile(path) {
        raise FileNotFoundError(f"pi_gated fixture missing: {path}");
    }
    return path;
}

impl resolve_node_bin(explicit: str = "") -> str {
    if explicit {
        return explicit;
    }
    env = os.environ.get("JACKAL_NODE_BIN", "");
    if env {
        return env;
    }
    try {
        host = resolve_host_mjs();
        host_dir = _path_dirname(host);
        pinned = [
            os.path.join(host_dir, "node", "bin", "node"),
            os.path.join(host_dir, ".node-bin"),
        ];
        for p in pinned {
            if os.path.isfile(p) {
                return p;
            }
        }
    } except FileNotFoundError {}
    which = shutil.which("node");
    if which {
        return which;
    }
    return "node";
}

impl envelope_to_dict(env: Envelope) -> dict[str, any] {
    return {
        "version": env.version,
        "session_id": env.session_id,
        "request_id": env.request_id,
        "turn_id": env.turn_id,
        "tool_id": env.tool_id,
        "sequence": env.sequence,
        "correlation_id": env.correlation_id,
        "kind": env.kind,
        "payload": env.payload if env.payload is not None else {},
    };
}

impl envelope_from_dict(data: dict[str, any]) -> Envelope {
    raw_payload: any = data.get("payload", {});
    payload: dict[str, any] = {};
    if isinstance(raw_payload, dict) {
        payload = raw_payload;
    }
    return make_envelope(
        kind=str(data.get("kind", "")),
        payload=payload,
        session_id=str(data.get("session_id", "")),
        request_id=str(data.get("request_id", "")),
        turn_id=str(data.get("turn_id", "")),
        tool_id=str(data.get("tool_id", "")),
        sequence=int(data.get("sequence", 0)),
        correlation_id=str(data.get("correlation_id", "")),
        version=int(data.get("version", 1)),
    );
}
