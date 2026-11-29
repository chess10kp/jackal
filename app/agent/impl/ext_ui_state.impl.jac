impl absorb_ui_events(owner: str, events: list[dict[str, any]]) -> int {
    applied: int = 0;
    for ev in events {
        if not isinstance(ev, dict) {
            continue;
        }
        method: str = str(ev.get("method", ""));
        raw_args: any = ev.get("args", []);
        args: list[any] = [];
        if isinstance(raw_args, list) {
            args = list(raw_args);
        }
        who: str = str(ev.get("owner", "")) or owner;
        text: str = str(args[0]) if args else "";
        if method == "setStatus" {
            if text {
                EXT_STATUS[who] = text;
            } else {
                EXT_STATUS.pop(who, None);
            }
            applied += 1;
        } elif method == "setFooter" {
            EXT_FOOTER = text;
            applied += 1;
        } elif method == "setTitle" {
            EXT_TITLE = text;
            applied += 1;
        } elif method == "setTheme" or method == "resetTheme" {
            apply_theme_event(who, ev);
            applied += 1;
        }
    }
    return applied;
}

impl ext_status_text -> str {
    keys: list[str] = [];
    for name in EXT_STATUS.keys() {
        keys.append(str(name));
    }
    keys.sort();
    parts: list[str] = [];
    for name in keys {
        label: str = str(EXT_STATUS.get(name, ""));
        if not label {
            continue;
        }
        if len(keys) == 1 {
            parts.append(label);
        } else {
            parts.append(name + ": " + label);
        }
    }
    return " • ".join(parts);
}

impl ext_footer_text -> str {
    return EXT_FOOTER;
}

impl ext_title_text -> str {
    return EXT_TITLE;
}

impl ext_ui_snapshot -> dict[str, any] {
    status: dict[str, str] = {};
    for name in EXT_STATUS.keys() {
        status[str(name)] = str(EXT_STATUS.get(name, ""));
    }
    return {
        "status": status,
        "footer": EXT_FOOTER,
        "title": EXT_TITLE,
        "theme": current_theme(),
        "theme_note": EXT_THEME_NOTE,
    };
}

impl reset_ext_ui {
    EXT_STATUS.clear();
    EXT_FOOTER = "";
    EXT_TITLE = "";
    EXT_THEME_NOTE = "";
    reset_theme_palette();
}

impl apply_theme_event(owner: str, event: dict[str, any]) -> dict[str, any] {
    out: dict[str, any] = {"ok": False, "name": "", "applied": [], "ignored": []};
    method: str = str(event.get("method", ""));
    args_raw: any = event.get("args", []);
    args: list[any] = args_raw if isinstance(args_raw, list) else [];
    if method == "setTheme" {
        if len(args) == 0 {
            reset_theme_palette();
            EXT_THEME_NOTE = "";
            out["ok"] = True;
            out["name"] = "jackal";
            return out;
        }
        target: any = args[0];
        colors: dict[str, any] = {};
        chosen: str = "";
        if isinstance(target, str) {
            name_in: str = target.strip();
            if not name_in {
                reset_theme_palette();
                EXT_THEME_NOTE = "";
                out["ok"] = True;
                out["name"] = "jackal";
                return out;
            }
            known: list[str] = theme_names();
            if name_in == "default" or name_in == "dark" or name_in == "system" {
                name_in = known[0];
            }
            if name_in not in known {
                EXT_THEME_NOTE = (
                    "extension requested theme '" + target + "' but the only palettes are "
                    + ", ".join(known) + "; pass {colors: {...}} to restyle roles"
                );
                out["ok"] = False;
                out["name"] = target;
                out["ignored"] = [target];
                return out;
            }
            chosen = name_in;
            palette: dict[str, any] = current_theme();
            palette_colors: any = palette.get("colors", {});
            if isinstance(palette_colors, dict) {
                colors = palette_colors;
            }
        } elif isinstance(target, dict) {
            raw_colors: any = target.get("colors", target);
            if isinstance(raw_colors, dict) {
                colors = raw_colors;
            }
            chosen = str(target.get("name", ""));
        }
        result: dict[str, any] = apply_theme(chosen, colors);
        applied_list: any = result.get("applied", []);
        ignored_list: any = result.get("ignored", []);
        out["ok"] = bool(result.get("ok", False));
        out["name"] = str(result.get("name", ""));
        out["applied"] = applied_list if isinstance(applied_list, list) else [];
        out["ignored"] = ignored_list if isinstance(ignored_list, list) else [];
        invalid_list: any = result.get("invalid", []);
        if isinstance(invalid_list, list) and invalid_list {
            EXT_THEME_NOTE = (
                "unparsed theme colours from " + owner + ": " + ", ".join([str(x) for x in invalid_list])
            );
        } else {
            EXT_THEME_NOTE = "";
        }
        return out;
    }
    if method == "resetTheme" {
        reset_theme_palette();
        EXT_THEME_NOTE = "";
        out["ok"] = True;
        return out;
    }
    return out;
}
