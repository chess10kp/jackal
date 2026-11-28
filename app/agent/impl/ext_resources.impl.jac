import os;

impl reset_extension_resources {
    EXT_SKILL_PATHS.clear();
    EXT_PROMPT_PATHS.clear();
    EXT_THEME_PATHS.clear();
    EXT_RESOURCE_WARNINGS.clear();
}

impl absolute_resource_path(raw: any, base_cwd: str = "") -> str {
    if raw is None {
        return "";
    }
    p: str = str(raw).strip();
    if not p {
        return "";
    }
    if os.path.isabs(p) {
        return os.path.normpath(p);
    }
    base: str = base_cwd or os.getcwd();
    return os.path.normpath(os.path.join(base, p));
}

def _collect_kind(
    verdicts: list[any], key: str, base_cwd: str, sink: list[str], check_exists: bool
) -> int;
def _warn(message: str) -> int;

impl _warn(message: str) -> int {
    if message not in EXT_RESOURCE_WARNINGS {
        EXT_RESOURCE_WARNINGS.append(message);
        return 1;
    }
    return 0;
}

impl _collect_kind(
    verdicts: list[any], key: str, base_cwd: str, sink: list[str], check_exists: bool
) -> int {
    added: int = 0;
    for result in verdicts {
        if not isinstance(result, dict) {
            continue;
        }
        declared: any = result.get("verdict");
        if not isinstance(declared, dict) {
            continue;
        }
        listed: any = declared.get(key);
        if not isinstance(listed, list) {
            continue;
        }
        owner: str = str(result.get("extension_id", "extension"));
        for raw in listed {
            resolved: str = absolute_resource_path(raw, base_cwd);
            if not resolved {
                continue;
            }
            if check_exists and not os.path.exists(resolved) {
                _warn(f"{owner}: {key} path does not exist: {resolved}");
                continue;
            }
            if resolved in sink {
                continue;
            }
            sink.append(resolved);
            added += 1;
        }
    }
    return added;
}

impl collect_extension_resources(
    results: list[any], base_cwd: str = ""
) -> dict[str, list[str]] {
    reset_extension_resources();
    _collect_kind(results, "skillPaths", base_cwd, EXT_SKILL_PATHS, True);
    _collect_kind(results, "promptPaths", base_cwd, EXT_PROMPT_PATHS, False);
    _collect_kind(results, "themePaths", base_cwd, EXT_THEME_PATHS, False);
    for p in EXT_PROMPT_PATHS {
        _warn("extension prompt templates are not supported yet: " + p);
    }
    for t in EXT_THEME_PATHS {
        _warn("extension themes are not supported yet: " + t);
    }
    return {
        "skillPaths": list(EXT_SKILL_PATHS),
        "promptPaths": list(EXT_PROMPT_PATHS),
        "themePaths": list(EXT_THEME_PATHS),
    };
}

impl extension_skill_paths -> list[str] {
    return list(EXT_SKILL_PATHS);
}

impl extension_prompt_paths -> list[str] {
    return list(EXT_PROMPT_PATHS);
}

impl extension_theme_paths -> list[str] {
    return list(EXT_THEME_PATHS);
}

impl extension_resource_warnings -> list[str] {
    return list(EXT_RESOURCE_WARNINGS);
}

impl extension_resource_notes -> list[str] {
    notes: list[str] = [];
    for p in EXT_SKILL_PATHS {
        notes.append("skills from " + p);
    }
    for w in EXT_RESOURCE_WARNINGS {
        notes.append(w);
    }
    return notes;
}
