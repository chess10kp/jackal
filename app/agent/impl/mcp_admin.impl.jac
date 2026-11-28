import json;
import os;
import re;
import shlex;

impl mcp_scope_path(scope: str, cwd: str = "") -> str {
    if scope == MCP_SCOPE_PROJECT {
        base: str = os.path.abspath(cwd or os.getcwd());
        return os.path.join(base, ".mcp.json");
    }
    agent_dir: str = os.environ.get("JACKAL_AGENT_DIR", "");
    if not agent_dir {
        agent_dir = os.path.join(os.path.expanduser("~"), ".jackal");
    }
    return os.path.join(agent_dir, "mcp.json");
}

impl mcp_read_config(path: str) -> dict[str, any] {
    out: dict[str, any] = {};
    if not path or not os.path.isfile(path) {
        return out;
    }
    try {
        with open(path, "r", encoding="utf-8") as fh {
            parsed: any = json.load(fh);
        }
        if isinstance(parsed, dict) {
            out = parsed;
        }
    } except Exception {}
    return out;
}

impl mcp_write_config(path: str, cfg: dict[str, any]) -> bool {
    if not path {
        return False;
    }
    parent: str = os.path.dirname(path);
    if parent and not os.path.isdir(parent) {
        try {
            os.makedirs(parent, exist_ok=True);
        } except Exception {
            return False;
        }
    }
    try {
        with open(path, "w", encoding="utf-8") as fh {
            json.dump(cfg, fh, indent=2);
            fh.write("\n");
        }
        return True;
    } except Exception {
        return False;
    }
}

impl mcp_config_servers(path: str) -> dict[str, any] {
    cfg: dict[str, any] = mcp_read_config(path);
    out: dict[str, any] = {};
    raw_top: any = cfg.get("mcpServers");
    if isinstance(raw_top, dict) {
        for (name, ent) in raw_top.items() {
            if isinstance(ent, dict) {
                out[str(name)] = ent;
            }
        }
    }
    raw_mcp: any = cfg.get("mcp");
    if isinstance(raw_mcp, dict) {
        raw_servers: any = raw_mcp.get("servers");
        if isinstance(raw_servers, dict) {
            for (name2, ent2) in raw_servers.items() {
                if isinstance(ent2, dict) {
                    out[str(name2)] = ent2;
                }
            }
        }
    }
    return out;
}

impl mcp_config_paths(cwd: str = "") -> list[str] {
    paths: list[str] = [];
    agent_dir: str = os.environ.get("JACKAL_AGENT_DIR", "");
    home: str = os.path.expanduser("~");
    if agent_dir {
        paths.append(os.path.join(agent_dir, "mcp.json"));
    }
    paths.append(os.path.join(home, ".pi", "agent", "mcp.json"));
    paths.append(os.path.join(home, ".jackal", "mcp.json"));
    base: str = os.path.abspath(cwd or os.getcwd());
    for rel in [".mcp.json", os.path.join(".jackal", "mcp.json"), os.path.join(".pi", "mcp.json")] {
        paths.append(os.path.join(base, str(rel)));
    }
    deduped: list[str] = [];
    for p in paths {
        if p not in deduped {
            deduped.append(p);
        }
    }
    return deduped;
}

impl mcp_put_server(scope: str, name: str, serv: dict[str, any], cwd: str = "") -> str {
    path: str = mcp_scope_path(scope, cwd);
    cfg: dict[str, any] = mcp_read_config(path);
    servers: dict[str, any] = mcp_config_servers(path);
    servers[name] = serv;
    top: dict[str, any] = {};
    for (key, val) in cfg.items() {
        if key != "mcpServers" {
            top[str(key)] = val;
        }
    }
    top["mcpServers"] = servers;
    if not mcp_write_config(path, top) {
        return "";
    }
    return path;
}

impl mcp_drop_server(name: str, cwd: str = "") -> list[str] {
    removed: list[str] = [];
    for path in mcp_config_paths(cwd) {
        if not os.path.isfile(path) {
            continue;
        }
        cfg: dict[str, any] = mcp_read_config(path);
        servers: dict[str, any] = mcp_config_servers(path);
        if name not in servers {
            continue;
        }
        servers.pop(name, None);
        top: dict[str, any] = {};
        for (key, val) in cfg.items() {
            if key != "mcpServers" {
                top[str(key)] = val;
            }
        }
        if servers {
            top["mcpServers"] = servers;
        }
        if mcp_write_config(path, top) {
            removed.append(path);
        }
    }
    return removed;
}

impl mcp_server_origin(name: str, cwd: str = "") -> str {
    for path in mcp_config_paths(cwd) {
        if not os.path.isfile(path) {
            continue;
        }
        if name in mcp_config_servers(path) {
            return path;
        }
    }
    return "";
}

impl mcp_name_valid(name: str) -> bool {
    if not name {
        return False;
    }
    return bool(re.match(MCP_NAME_PATTERN, name));
}

impl mcp_parse_add(args: str) -> dict[str, any] {
    out: dict[str, any] = {
        "ok": False,
        "error": "",
        "scope": MCP_SCOPE_GLOBAL,
        "no_login": False,
        "env": {},
        "headers": {},
        "name": "",
        "kind": "",
        "url": "",
        "cmd": [],
    };
    text: str = str(args).strip();
    if not text {
        out["error"] = "mcp add needs a NAME";
        return out;
    }
    head: str = text;
    tail_cmd: list[str] = [];
    if " -- " in (" " + text + " ") {
        idx: int = text.find(" -- ");
        if idx >= 0 {
            head = text[:idx];
            rest_cmd: str = text[idx + 4:].strip();
            if rest_cmd {
                for part in rest_cmd.split() {
                    tail_cmd.append(str(part));
                }
            }
        }
    }
    env: dict[str, str] = {};
    headers: dict[str, str] = {};
    positional: list[str] = [];
    toks: list[str] = [];
    try {
        toks = shlex.split(head);
    } except Exception {
        toks = head.split();
    }
    i: int = 0;
    while i < len(toks) {
        tok: str = str(toks[i]);
        if tok == "--global" or tok == "-g" {
            out["scope"] = MCP_SCOPE_GLOBAL;
        } elif tok == "--project" or tok == "-l" or tok == "--local" {
            out["scope"] = MCP_SCOPE_PROJECT;
        } elif tok == "--no-login" {
            out["no_login"] = True;
        } elif tok == "--env" or tok == "--header" {
            if i + 1 >= len(toks) {
                out["error"] = tok + " needs K=V";
                return out;
            }
            pair: str = str(toks[i + 1]);
            i += 1;
            eq: int = pair.find("=");
            if eq <= 0 {
                out["error"] = tok + " needs K=V, got " + pair;
                return out;
            }
            key: str = pair[:eq].strip();
            val: str = pair[eq + 1:].strip();
            if tok == "--env" {
                env[key] = val;
            } else {
                headers[key] = val;
            }
        } elif tok.startswith("-") {
            out["error"] = "unknown option " + tok;
            return out;
        } else {
            positional.append(tok);
        }
        i += 1;
    }
    if not positional {
        out["error"] = "mcp add needs a NAME";
        return out;
    }
    name: str = str(positional[0]);
    if not mcp_name_valid(name) {
        out["error"] = "invalid server name '" + name + "' (letters, digits, _ and - only)";
        return out;
    }
    out["name"] = name;
    out["env"] = env;
    out["headers"] = headers;
    if tail_cmd {
        out["kind"] = "stdio";
        out["cmd"] = tail_cmd;
        out["ok"] = True;
        return out;
    }
    if len(positional) >= 2 {
        target: str = str(positional[1]);
        if target.startswith("http://") or target.startswith("https://") {
            out["kind"] = "http";
            out["url"] = target;
            out["ok"] = True;
            return out;
        }
        out["error"] = "mcp add NAME URL expects an http(s) url, got " + target;
        return out;
    }
    out["error"] = (
        "mcp add " + name + " needs a url or '-- COMMAND [ARGS...]'\n" + mcp_add_usage()
    );
    return out;
}

impl mcp_add(args: str, cwd: str = "") -> str {
    parsed: dict[str, any] = mcp_parse_add(args);
    if not bool(parsed.get("ok", False)) {
        return "! mcp: " + str(parsed.get("error", "bad arguments"));
    }
    name: str = str(parsed.get("name", ""));
    kind: str = str(parsed.get("kind", ""));
    serv: dict[str, any] = {};
    env: any = parsed.get("env", {});
    headers: any = parsed.get("headers", {});
    if kind == "http" {
        serv["type"] = "http";
        serv["url"] = str(parsed.get("url", ""));
        if isinstance(headers, dict) and headers {
            serv["headers"] = dict(headers);
        }
    } else {
        cmd: list[str] = [str(c) for c in parsed.get("cmd", [])];
        if not cmd {
            return "! mcp: mcp add needs a command after --";
        }
        serv["type"] = "stdio";
        serv["command"] = cmd[0];
        if len(cmd) > 1 {
            serv["args"] = cmd[1:];
        }
        if isinstance(env, dict) and env {
            serv["env"] = dict(env);
        }
    }
    scope: str = str(parsed.get("scope", MCP_SCOPE_GLOBAL));
    path: str = mcp_put_server(scope, name, serv, cwd);
    if not path {
        return "! mcp: could not write " + mcp_scope_path(scope, cwd);
    }
    target: str = " ".join([str(c) for c in parsed.get("cmd", [])]);
    if kind == "http" {
        target = str(serv.get("url", ""));
    }
    return (
        "mcp: added "
        + name
        + " ("
        + kind
        + ") to "
        + path
        + "\n  "
        + str(target)
        + "\n  /reload to connect it in this session"
    );
}

impl mcp_remove(name: str, cwd: str = "") -> str {
    if not mcp_name_valid(name) {
        return "! mcp: invalid server name '" + name + "'";
    }
    removed: list[str] = mcp_drop_server(name, cwd);
    if not removed {
        return "! mcp: no server named " + name + " in any config file";
    }
    return "mcp: removed " + name + " from " + ", ".join(removed);
}

impl mcp_show(name: str, cwd: str = "") -> str {
    if not mcp_name_valid(name) {
        return "! mcp: invalid server name '" + name + "'";
    }
    origin: str = mcp_server_origin(name, cwd);
    if not origin {
        return "! mcp: no server named " + name + " (see /mcp for the list)";
    }
    serv: dict[str, any] = mcp_config_servers(origin).get(name, {});
    lines: list[str] = ["mcp: " + name, "  configured in " + origin];
    raw_url: any = serv.get("url");
    if isinstance(raw_url, str) and str(raw_url) {
        lines.append("  type http");
        lines.append("  url " + str(raw_url));
    } else {
        cmd_parts: list[str] = [str(serv.get("command", ""))];
        raw_args: any = serv.get("args");
        if isinstance(raw_args, list) {
            for a in raw_args {
                cmd_parts.append(str(a));
            }
        }
        lines.append("  type stdio");
        lines.append("  command " + " ".join(cmd_parts).strip());
    }
    raw_hdrs: any = serv.get("headers");
    if isinstance(raw_hdrs, dict) and raw_hdrs {
        keys: list[str] = [];
        for hk in raw_hdrs.keys() {
            keys.append(str(hk));
        }
        keys.sort();
        lines.append("  headers " + ", ".join(keys));
    }
    raw_env: any = serv.get("env");
    if isinstance(raw_env, dict) and raw_env {
        keys2: list[str] = [];
        for ek in raw_env.keys() {
            keys2.append(str(ek));
        }
        keys2.sort();
        lines.append("  env " + ", ".join(keys2));
    }
    if serv.get("enabled") is False {
        lines.append("  enabled false");
    }
    return "\n".join(lines);
}

impl mcp_list_text(cwd: str = "") -> str {
    lines: list[str] = [];
    seen: dict[str, bool] = {};
    for path in mcp_config_paths(cwd) {
        if not os.path.isfile(path) {
            continue;
        }
        servers: dict[str, any] = mcp_config_servers(path);
        names: list[str] = [];
        for name in servers.keys() {
            names.append(str(name));
        }
        names.sort();
        for name in names {
            if seen.get(name, False) {
                continue;
            }
            seen[name] = True;
            serv: dict[str, any] = servers.get(name, {});
            target: str = " ".join([str(serv.get("command", ""))]);
            raw_url2: any = serv.get("url");
            if isinstance(raw_url2, str) and raw_url2 {
                target = str(raw_url2);
            }
            lines.append(name + "  " + target + "  [" + path + "]");
        }
    }
    if not lines {
        return "mcp: no servers configured";
    }
    return "\n".join(lines);
}

impl mcp_add_usage -> str {
    return (
        "  usage: /mcp add [--global | --project] [--no-login] [--header K=V]... NAME URL\n"
        + "         /mcp add [--global | --project] [--env K=V]... NAME -- COMMAND [ARGS...]\n"
        + "    --global    write the agent-dir mcp.json (default)\n"
        + "    --project   write ./.mcp.json\n"
        + "    --no-login  do not sign in to an HTTP server that needs a login"
    );
}
