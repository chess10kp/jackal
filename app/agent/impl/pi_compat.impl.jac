import os;
import re;

impl _call_span(text: str, start: int) -> str {
    depth: int = 0;
    idx: int = start;
    began: bool = False;
    while idx < len(text) {
        ch: str = text[idx];
        if ch == "(" {
            depth += 1;
            began = True;
        } elif ch == ")" {
            depth -= 1;
            if began and depth <= 0 {
                idx += 1;
                break;
            }
        }
        idx += 1;
    }
    return text[start:idx];
}

impl impl_sources(app_root: str) -> list[str] {
    found: list[str] = [];
    for rel in PI_EVENT_SOURCES {
        base: str = os.path.join(app_root, str(rel));
        if not os.path.isdir(base) {
            continue;
        }
        for walked in os.walk(base) {
            filenames: any = walked[2];
            dirpath: str = str(walked[0]);
            for name in filenames {
                if str(name).endswith(".impl.jac") {
                    found.append(os.path.join(dirpath, str(name)));
                }
            }
        }
    }
    return found;
}

impl fired_pi_events(sources: list[str]) -> list[str] {
    found: list[str] = [];
    for path in sources {
        text: str = "";
        try {
            with open(str(path), "r", encoding="utf-8") as fh {
                text = fh.read();
            }
        } except Exception {
            continue;
        }
        for m in re.finditer(r"fire_hook_data\(|fire_hook\(", text) {
            span: str = _call_span(text, m.start());
            hit = re.search(r'"([a-z][a-z0-9_]*)"', span);
            if hit is None {
                continue;
            }
            name: str = str(hit.group(1));
            if name not in found {
                found.append(name);
            }
        }
    }
    found.sort();
    return found;
}

impl unknown_fired_events(fired: list[str], declared: list[str]) -> list[str] {
    unknown_event: list[str] = [];
    for name in fired {
        if name not in declared {
            unknown_event.append(str(name));
        }
    }
    return unknown_event;
}
