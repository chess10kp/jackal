impl _parse_permissions(raw: any) -> ToolPolicy {
    if not isinstance(raw, dict) or set(raw) - {"default", "rules"} {
        return ToolPolicy(fallback="deny", error="expected permissions with default and/or rules");
    }
    fallback: any = raw.get("default", "allow");
    rules: any = raw.get("rules", []);
    if fallback not in _ACTIONS or not isinstance(rules, list) {
        return ToolPolicy(fallback="deny", error="invalid permissions.default or permissions.rules");
    }
    for (idx, rule) in enumerate(rules) {
        err = f"invalid permissions.rules[{idx}]";
        if not isinstance(rule, dict) or set(rule) - {"tool", "action", "args"} {
            return ToolPolicy(fallback="deny", error=err);
        }
        tool: any = rule.get("tool");
        patterns: any = rule.get("args", {});
        if not isinstance(tool, str) or not tool.strip() or rule.get("action") not in _ACTIONS or not isinstance(patterns, dict) {
            return ToolPolicy(fallback="deny", error=err);
        }
        for (key, pat) in patterns.items() {
            if not key or not isinstance(pat, str) {
                return ToolPolicy(fallback="deny", error=err + ".args");
            }
        }
    }
    return ToolPolicy(fallback=fallback, rules=rules);
}

impl load_permissions -> ToolPolicy {
    try {
        with open(user_settings_path(), "r", encoding="utf-8") as fh {
            cfg: any = json.load(fh);
        }
    } except FileNotFoundError {
        return ToolPolicy();
    } except OSError {
        return ToolPolicy(fallback="deny", error="unreadable user config");
    } except ValueError {
        return ToolPolicy(fallback="deny", error="invalid user config");
    }
    if not isinstance(cfg, dict) {
        return ToolPolicy(fallback="deny", error="expected user config object");
    }
    return _parse_permissions(cfg.get("permissions", {}));
}

impl _permission_action(policy: ToolPolicy, name: str, args: dict[str, any]) -> str {
    matched = "";
    for rule in policy.rules {
        if not fnmatch.fnmatchcase(name, rule["tool"]) {
            continue;
        }
        matches = True;
        for (key, pat) in rule.get("args", {}).items() {
            if key not in args or not fnmatch.fnmatchcase(str(args[key]), pat) {
                matches = False;
                break;
            }
        }
        if matches {
            if rule["action"] == "deny" {
                return "deny";
            }
            if not matched or rule["action"] == "ask" {
                matched = rule["action"];
            }
        }
    }
    return matched or policy.fallback;
}

impl permission_error(policy: ToolPolicy, name: str, args: dict[str, any], approve: any = None) -> str {
    action = _permission_action(policy, name, args);
    if action == "allow" {
        return "";
    }
    denied = f"ERROR: permission denied for {name}";
    if action == "ask" {
        if approve is None {
            return denied + ": approval unavailable";
        }
        with _APPROVAL_LOCK {
            try {
                if approve(name, args) is True {
                    return "";
                }
            } except Exception {
                return denied + ": approval failed";
            }
        }
    }
    return denied + (": " + policy.error if policy.error else "");
}

impl permissions_summary(policy: ToolPolicy | None = None) -> str {
    active = policy if policy is not None else load_permissions();
    lines = ["Tool permissions: " + user_settings_path(), "Default: " + active.fallback];
    if active.error {
        lines.append("ERROR: " + active.error);
    }
    for rule in active.rules {
        lines.append(json.dumps(rule, sort_keys=True));
    }
    lines.append("Matching rules: deny > ask > allow. Without interactive approval, ask denies.");
    return "\n".join(lines);
}
