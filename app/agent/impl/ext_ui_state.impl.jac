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
    return {"status": status, "footer": EXT_FOOTER, "title": EXT_TITLE};
}

impl reset_ext_ui {
    EXT_STATUS.clear();
    EXT_FOOTER = "";
    EXT_TITLE = "";
}
