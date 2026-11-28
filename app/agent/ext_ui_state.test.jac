import json;
import os;
import shutil;
import tempfile;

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
