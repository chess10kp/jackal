import json;
import os;

impl canonical_path(path: str) -> str {
    if not path {
        return "";
    }
    try {
        return os.path.realpath(os.path.abspath(path));
    } except Exception {
        return os.path.abspath(path);
    }
}

impl trust_agent_dirs -> list[str] {
    dirs: list[str] = [];
    jackal_dir: str = os.environ.get("JACKAL_AGENT_DIR", "");
    if not jackal_dir {
        jackal_dir = os.path.join(os.path.expanduser("~"), ".jackal");
    }
    dirs.append(jackal_dir);
    pi_dir: str = os.environ.get("PI_CODING_AGENT_DIR", "");
    if not pi_dir {
        pi_dir = os.path.join(os.path.expanduser("~"), ".pi", "agent");
    }
    if pi_dir not in dirs {
        dirs.append(pi_dir);
    }
    return dirs;
}

impl trust_file_paths -> list[str] {
    paths: list[str] = [];
    for d in trust_agent_dirs() {
        paths.append(os.path.join(str(d), "trust.json"));
    }
    return paths;
}

impl read_trust_store(path: str) -> dict[str, any] {
    store: dict[str, any] = {};
    if not path or not os.path.isfile(path) {
        return store;
    }
    try {
        with open(path, "r", encoding="utf-8") as fh {
            parsed: any = json.load(fh);
        }
        if isinstance(parsed, dict) {
            for key in parsed {
                val: any = parsed[key];
                if isinstance(val, bool) {
                    store[str(key)] = val;
                }
            }
        }
    } except Exception {
        return {};
    }
    return store;
}

impl nearest_trust_entry(store: dict[str, any], cwd: str) -> any {
    if not store {
        return None;
    }
    target: str = canonical_path(cwd);
    cur: str = target;
    while True {
        for key in store {
            if canonical_path(str(key)) == cur {
                return store[key];
            }
        }
        parent: str = os.path.dirname(cur);
        if parent == cur {
            return None;
        }
        cur = parent;
    }
}

impl stored_trust_decision(cwd: str) -> any {
    for path in trust_file_paths() {
        decision: any = nearest_trust_entry(read_trust_store(str(path)), cwd);
        if decision is not None {
            return decision;
        }
    }
    return None;
}

impl remember_trust(cwd: str, trusted: bool) -> bool {
    paths: list[str] = trust_file_paths();
    if not paths {
        return False;
    }
    target: str = str(paths[0]);
    key: str = canonical_path(cwd);
    if not key {
        return False;
    }
    store: dict[str, any] = read_trust_store(target);
    store[key] = trusted;
    try {
        parent: str = os.path.dirname(target);
        if parent and not os.path.isdir(parent) {
            os.makedirs(parent, exist_ok=True);
        }
        ordered: list[str] = sorted([k for k in store]);
        lines: list[str] = ["{"];
        idx: int = 0;
        for k in ordered {
            sep: str = "," if idx < len(ordered) - 1 else "";
            value: str = "true" if store[k] is True else "false";
            lines.append("  " + json.dumps(str(k)) + ": " + value + sep);
            idx += 1;
        }
        lines.append("}");
        with open(target, "w", encoding="utf-8") as fh {
            fh.write("\n".join(lines) + "\n");
        }
        return True;
    } except Exception {
        return False;
    }
}

impl trust_env_override -> any {
    raw: str = os.environ.get(TRUST_ENV, "").strip().lower();
    if not raw {
        return None;
    }
    if raw in ["1", "true", "yes", "on", "approve"] {
        return True;
    }
    if raw in ["0", "false", "no", "off", "deny"] {
        return False;
    }
    return None;
}

def _default_trust_from_file(path: str) -> str;

impl _default_trust_from_file(path: str) -> str {
    if not path or not os.path.isfile(path) {
        return "";
    }
    try {
        with open(path, "r", encoding="utf-8") as fh {
            parsed: any = json.load(fh);
        }
        if isinstance(parsed, dict) {
            value: any = parsed.get("defaultProjectTrust");
            if isinstance(value, str) {
                return value.strip().lower();
            }
        }
    } except Exception {
        return "";
    }
    return "";
}

impl default_project_trust -> str {
    dirs: list[str] = trust_agent_dirs();
    jackal_dir: str = str(dirs[0]) if dirs else "";
    from_jackal: str = _default_trust_from_file(os.path.join(jackal_dir, "config.json"));
    if from_jackal in ["always", "ask", "never"] {
        return from_jackal;
    }
    if len(dirs) > 1 {
        pi_dir: str = str(dirs[1]);
        from_pi: str = _default_trust_from_file(os.path.join(str(pi_dir), "settings.json"));
        if from_pi in ["always", "ask", "never"] {
            return from_pi;
        }
    }
    return "ask";
}

impl has_project_resources(cwd: str) -> bool {
    cur: str = canonical_path(cwd or os.getcwd());
    while True {
        for base in [".pi", ".jackal"] {
            base_root: str = os.path.join(cur, str(base));
            if os.path.isdir(os.path.join(base_root, "extensions")) {
                return True;
            }
            for name in TRUST_REQUIRED_RESOURCES {
                if os.path.exists(os.path.join(base_root, str(name))) {
                    return True;
                }
            }
        }
        parent: str = os.path.dirname(cur);
        if parent == cur {
            return False;
        }
        cur = parent;
    }
}

impl trust_note(cwd: str) -> str {
    files: list[str] = trust_file_paths();
    target: str = str(files[0]) if files else "trust.json";
    return (
        "project extensions under "
        + canonical_path(cwd)
        + " were skipped: the project is not trusted. Set "
        + TRUST_ENV
        + "=1 for this run, or add "
        + json.dumps(canonical_path(cwd))
        + ": true to "
        + target
    );
}
