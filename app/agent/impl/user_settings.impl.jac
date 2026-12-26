impl setting_name(raw: str) -> str {
    key: str = raw.strip().lower().replace("_", "-");
    if key == "maxturns" {
        key = "max-turns";
    }
    return key if key in SETTING_NAMES else "";
}

impl parse_setting(name: str, raw: any) -> dict[str, any] {
    if name == "max-turns" {
        if isinstance(raw, bool) {
            return {"error": "max-turns must be an integer"};
        }
        text: str = str(raw).strip();
        if not text.isdigit() or int(text) < 1 or int(text) > MAX_TURNS_LIMIT {
            return {"error": "max-turns must be an integer 1-" + str(MAX_TURNS_LIMIT) + ", got " + repr(raw)};
        }
        return {"value": int(text)};
    }
    if not isinstance(raw, str) {
        return {"error": name + " must be a string"};
    }
    value: str = raw.strip();
    if name == "thinking" {
        level: str = value.lower();
        if level not in THINKING_LEVELS {
            return {"error": "thinking must be one of " + "|".join(THINKING_LEVELS) + ", got " + repr(raw)};
        }
        return {"value": level};
    }
    if name == "model" {
        if len(value.split()) != 1 {
            return {"error": "model must be a non-empty name without spaces, got " + repr(raw)};
        }
        return {"value": value};
    }
    return {"error": "unknown setting: " + name};
}

impl user_settings_path -> str {
    agent_dir: str = os.environ.get("JACKAL_AGENT_DIR", "");
    if agent_dir {
        return os.path.join(agent_dir, "config.json");
    }
    return os.path.join(os.path.expanduser("~"), ".jackal", "config.json");
}

impl project_settings_path(cwd: str) -> str {
    start: str = os.path.abspath(cwd or os.getcwd());
    user_path: str = os.path.abspath(user_settings_path());
    cur: str = start;
    while True {
        cand: str = os.path.join(cur, ".jackal", "config.json");
        if os.path.abspath(cand) == user_path {
            break;
        }
        if os.path.isfile(cand) {
            return cand;
        }
        parent: str = os.path.dirname(cur);
        if parent == cur {
            break;
        }
        cur = parent;
    }
    return os.path.join(start, ".jackal", "config.json");
}

impl _read_json(path: str) -> dict[str, any] {
    if not os.path.isfile(path) {
        return {};
    }
    try {
        with open(path, "r", encoding="utf-8") as fh {
            parsed: any = json.load(fh);
        }
    } except (OSError, ValueError) {
        return {};
    }
    return parsed if isinstance(parsed, dict) else {};
}

impl read_settings(path: str) -> dict[str, any] {
    raw: any = _read_json(path).get("settings");
    return dict(raw) if isinstance(raw, dict) else {};
}

impl write_setting(path: str, name: str, value: any) -> str {
    doc: any = {};
    if os.path.isfile(path) {
        try {
            with open(path, "r", encoding="utf-8") as fh {
                doc = json.load(fh);
            }
        } except (OSError, ValueError) as e {
            return "cannot update " + path + ": " + str(e);
        }
        if not isinstance(doc, dict) {
            return "cannot update " + path + ": not a JSON object";
        }
    }
    raw: any = doc.get("settings");
    section: dict[str, any] = dict(raw) if isinstance(raw, dict) else {};
    file_key: str = SETTING_FILE_KEYS[name];
    if value is None {
        section.pop(file_key, None);
    } else {
        section[file_key] = value;
    }
    if section {
        doc["settings"] = section;
    } else {
        doc.pop("settings", None);
    }
    tmp = "";
    try {
        os.makedirs(os.path.dirname(path), exist_ok=True);
        with tempfile.NamedTemporaryFile(mode="w", dir=os.path.dirname(path), delete=False, encoding="utf-8") as output {
            tmp = output.name;
            output.write(json.dumps(doc, indent=2) + "\n");
        }
        os.replace(tmp, path);
    } except OSError as e {
        return "cannot write " + path + ": " + str(e);
    } finally {
        if tmp and os.path.exists(tmp) {
            os.unlink(tmp);
        }
    }
    return "";
}

impl resolve_settings(cwd: str, cli: dict[str, any]) -> dict[str, dict[str, any]] {
    user: dict[str, any] = read_settings(user_settings_path());
    project: dict[str, any] = read_settings(project_settings_path(cwd));
    out: dict[str, dict[str, any]] = {};
    for name in SETTING_NAMES {
        file_key: str = SETTING_FILE_KEYS[name];
        layers: list[tuple[str, any]] = [
            ("cli", cli.get(name)),
            ("env", os.environ.get(SETTING_ENV[name])),
            ("project", project.get(file_key)),
            ("user", user.get(file_key)),
        ];
        choice: dict[str, any] = {
            "value": DEFAULT_MAX_TURNS if name == "max-turns" else "",
            "source": "default",
            "warnings": [],
        };
        for (source, raw) in layers {
            if raw is None or raw == "" or raw == 0 {
                continue;
            }
            got: dict[str, any] = parse_setting(name, raw);
            if "error" in got {
                choice["warnings"].append(source + ": " + str(got["error"]));
                continue;
            }
            choice["value"] = got["value"];
            choice["source"] = source;
            break;
        }
        out[name] = choice;
    }
    return out;
}

impl format_settings(resolved: dict[str, dict[str, any]], user_path: str, project_path: str) -> str {
    lines: list[str] = ["settings (precedence: cli > env > project > user > default):"];
    for name in SETTING_NAMES {
        choice: dict[str, any] = resolved[name];
        shown: str = str(choice["value"]) or "(auto)";
        lines.append("  " + name.ljust(10) + " " + shown + "  [" + str(choice["source"]) + "]");
        for warn in choice["warnings"] {
            lines.append("    ignored " + str(warn));
        }
    }
    lines.append("user:    " + user_path);
    lines.append("project: " + project_path);
    lines.append("usage: /settings [view] | set [--project] KEY VALUE | unset [--project] KEY");
    lines.append("keys: model, thinking (" + "|".join(THINKING_LEVELS) + "), max-turns (1-" + str(MAX_TURNS_LIMIT) + ")");
    return "\n".join(lines);
}
