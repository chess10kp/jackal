import json;
import os;
import shutil;
import tempfile;

import from tui.theme { parse_theme_colour }
import from .ext_ui_state {
    absorb_ui_events,
    ext_footer_text,
    ext_status_text,
    ext_title_text,
    ext_ui_snapshot,
    reset_ext_ui
}
import from .plugin_bridge_core { create_bridge }
import from .plugin_bridge_host { dispose_bridge, ensure_node_host }
import from .plugin_bridge_extensions { load_extension_path }
import from .plugin_bridge_hooks { fire_hook }
import from .tools { default_registry }

test "setStatus keeps one line per extension and clears on empty" {
    reset_ext_ui();
    absorb_ui_events("alpha", [{"method": "setStatus", "args": ["indexing"]}]);
    assert ext_status_text() == "indexing", ext_status_text();
    absorb_ui_events("beta", [{"method": "setStatus", "args": ["2 tools"]}]);
    assert ext_status_text() == "alpha: indexing • beta: 2 tools", ext_status_text();
    absorb_ui_events("alpha", [{"method": "setStatus", "args": [""]}]);
    assert ext_status_text() == "2 tools", ext_status_text();
    absorb_ui_events("beta", [{"method": "setStatus", "args": [""]}]);
    assert ext_status_text() == "", ext_status_text();
    reset_ext_ui();
}

test "footer and title are single values; snapshot reflects all three" {
    reset_ext_ui();
    absorb_ui_events("alpha", [{"method": "setFooter", "args": ["press ? for help"]}]);
    absorb_ui_events("alpha", [{"method": "setTitle", "args": ["demo"]}]);
    assert ext_footer_text() == "press ? for help", ext_footer_text();
    assert ext_title_text() == "demo", ext_title_text();
    snap: dict[str, any] = ext_ui_snapshot();
    assert str(snap.get("footer", "")) == "press ? for help", str(snap);
    status: any = snap.get("status", {});
    assert isinstance(status, dict), str(snap);
    absorb_ui_events("beta", [{"method": "setFooter", "args": ["beta footer"]}]);
    assert ext_footer_text() == "beta footer", ext_footer_text();
    absorb_ui_events("beta", [{"method": "setStatus", "args": [""]}]);
    absorb_ui_events("alpha", [{"method": "setStatus", "args": [""]}]);
    assert ext_status_text() == "", ext_status_text();
    reset_ext_ui();
    assert ext_footer_text() == "" and ext_title_text() == "", "reset left state behind";
}

test "the owner field in an event wins over the caller-provided owner" {
    reset_ext_ui();
    absorb_ui_events(
        "caller", [{"method": "setStatus", "args": ["from event"], "owner": "winner"}]
    );
    snap: dict[str, any] = ext_ui_snapshot();
    status: any = snap.get("status", {});
    assert isinstance(status, dict), str(snap);
    assert str(status.get("winner", "")) == "from event", str(status);
    assert status.get("caller") is None, str(status);
    reset_ext_ui();
}

test "a node extension's ctx.ui state reaches the shared ui state" {
    base: str = tempfile.mkdtemp(prefix="jackal-ext-ui-");
    bridge: any = None;
    try {
        ext_path: str = os.path.join(base, "chrome.mjs");
        fh: any = open(ext_path, "w", encoding="utf-8");
        fh.write(
            "export default function (pi) {\n"
            + '  pi.on("session_start", async (_e, ctx) => {\n'
            + '    ctx.ui.setStatus("index", "indexing 42 files");\n'
            + '    ctx.ui.setFooter("ext footer");\n'
            + '    ctx.ui.setTitle("ext title");\n'
            + "  });\n"
            + "}\n"
        );
        fh.close();
        reset_ext_ui();
        reg = default_registry();
        bridge = create_bridge("ext-ui-test");
        ensure_node_host(bridge);
        load_extension_path(bridge, reg, "chrome", ext_path, 30.0);
        fire_hook(bridge, "session_start", {"session_id": "s-1"});
        assert ext_status_text() == "indexing 42 files", ext_status_text();
        assert ext_footer_text() == "ext footer", ext_footer_text();
        assert ext_title_text() == "ext title", ext_title_text();
    } finally {
        if bridge is not None {
            dispose_bridge(bridge);
        }
        reset_ext_ui();
        shutil.rmtree(base, ignore_errors=True);
    }
}

test "setTheme events restyle roles and snapshot the palette" {
    reset_ext_ui();
    body: dict[str, any] = {
        "method": "setTheme",
        "args": [{"name": "corp", "colors": {"accent": "#ff0000", "userMessageText": 33}}],
    };
    assert absorb_ui_events("themer", [body]) == 1;
    snap: dict[str, any] = ext_ui_snapshot();
    theme: dict[str, any] = snap["theme"];
    assert theme["name"] == "corp", str(theme);
    roles: dict[str, any] = theme["colors"];
    assert roles["accent"] == parse_theme_colour("#ff0000"), str(roles);
    assert roles["userMessageText"] == 33, str(roles);
    assert snap["theme_note"] == "", str(snap["theme_note"]);

    unknown: dict[str, any] = {"method": "setTheme", "args": ["midnight-blue"]};
    absorb_ui_events("themer", [unknown]);
    snap2: dict[str, any] = ext_ui_snapshot();
    assert "the only palettes are jackal" in str(snap2["theme_note"]), str(snap2["theme_note"]);

    reset_ext_ui();
    reset_snap: dict[str, any] = ext_ui_snapshot();
    assert reset_snap["theme"]["name"] == "jackal", str(reset_snap["theme"]);
    assert reset_snap["theme_note"] == "", str(reset_snap["theme_note"]);
}

test "theme names other than ours are refused with what we do have" {
    reset_ext_ui();
    absorb_ui_events("themer", [{"method": "setTheme", "args": ["dark"]}]);
    assert ext_ui_snapshot()["theme"]["name"] == "jackal", str(ext_ui_snapshot()["theme"]);
    absorb_ui_events("themer", [{"method": "setTheme", "args": ["light"]}]);
    snap: dict[str, any] = ext_ui_snapshot();
    assert "the only palettes are jackal" in str(snap["theme_note"]), str(snap["theme_note"]);
    absorb_ui_events("themer", [{"method": "setTheme", "args": [""]}]);
    assert ext_ui_snapshot()["theme_note"] == "", str(ext_ui_snapshot()["theme_note"]);
    reset_ext_ui();
}
