import json;
import os;
import subprocess;

import from .pi_compat {
    PI_SURFACE_GROUPS,
    fired_pi_events,
    impl_sources,
    unknown_fired_events,
}
import from .plugin_bridge_host { resolve_node_bin }
import from .plugin_bridge_support { resolve_host_mjs }

def _host_dir -> str {
    host: str = resolve_host_mjs();
    return os.path.dirname(str(host));
}

def _surface_manifest -> dict[str, any] {
    path: str = os.path.join(_host_dir(), "pi_surface.json");
    with open(path, "r", encoding="utf-8") as fh {
        parsed: any = json.load(fh);
    }
    if isinstance(parsed, dict) {
        return parsed;
    }
    return {};
}

def _app_root -> str {
    test_dir: str = os.path.dirname(os.path.abspath(__file__));
    return os.path.dirname(test_dir);
}

test "host surface covers the pinned Pi manifest" {
    host_dir: str = _host_dir();
    script: str = os.path.join(host_dir, "check_surface.mjs");
    assert os.path.isfile(script), script;
    node_bin: str = resolve_node_bin();
    res = subprocess.run([node_bin, script], capture_output=True, text=True, timeout=120.0);
    out: str = str(res.stdout) + str(res.stderr);
    assert res.returncode == 0, out;
    assert "surface ok" in str(res.stdout), out;
}

test "pinned manifest carries every surface group" {
    manifest: dict[str, any] = _surface_manifest();
    assert str(manifest.get("pi_version", "")) != "";
    for group in PI_SURFACE_GROUPS {
        rows: any = manifest.get(str(group), []);
        assert isinstance(rows, list) and len(rows) > 0, str(group);
    }
    events: any = manifest.get("events", []);
    assert isinstance(events, list) and len(events) >= 41, str(len(events));
}

test "every fired event name exists in the pinned Pi manifest" {
    manifest: dict[str, any] = _surface_manifest();
    declared: list[str] = [];
    raw_events: any = manifest.get("events", []);
    if isinstance(raw_events, list) {
        for name in raw_events {
            declared.append(str(name));
        }
    }
    fired: list[str] = fired_pi_events(impl_sources(_app_root()));
    assert len(fired) > 0, "no fire_hook call sites found";
    unknown_event: list[str] = unknown_fired_events(fired, declared);
    assert unknown_event == [], "events not in Pi's surface: " + str(unknown_event);
}
