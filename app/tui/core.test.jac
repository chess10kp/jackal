import time;

import from tui.harness { open_tui }
import from agent.ext_ui_state { absorb_ui_events, reset_ext_ui }
import from tui.theme { THEME_ACCENT, THEME_MUTED, THEME_SPINNER, THEME_SUCCESS, header_paints }

test "the working logo spins through Pi's loader frames" {
    assert len(THEME_SPINNER) == 10, str(len(THEME_SPINNER));
    assert THEME_READY_GLYPH == "●", THEME_READY_GLYPH;
    seen: list[str] = [];
    for i in range(12) {
        seen.append(spin_glyph(i));
    }
    assert seen[0] == "⠋", str(seen);
    assert seen[1] == "⠙", str(seen);
    assert seen[10] == "⠋", "the spinner wraps: " + str(seen);
    assert seen[11] == "⠙", str(seen);
    assert spin_glyph(-1) == "⠏", "negative ticks wrap safely: " + str(spin_glyph(-1));
}

test "the busy label reports elapsed time in Pi's loader wording" {
    assert busy_label("ready", 3.0) == "";
    assert busy_label("streaming", 0.2) == "working";
    assert busy_label("streaming", 5.9) == "working 5s";
    assert busy_label("streaming", 75.0) == "working 1m15s";
    assert busy_label("approval", 1.0) == "";
}

test "the header swaps the brand dot for the spinner while working" {
    h = open_tui(columns=100, rows=24);
    try {
        idle = _brand(h.app);
        assert idle == "● jackal", idle;
        assert _busy_chip(h.app) == "", _busy_chip(h.app);
        h.app.phase = "streaming";
        h.app.turn_started = time.time() - 4.0;
        h.app.spin_i = 3;
        spinning = _brand(h.app);
        assert spinning.endswith(" jackal"), spinning;
        assert spin_glyph(3) in spinning, spinning;
        chip = _busy_chip(h.app);
        assert chip.startswith(spin_glyph(3)), chip;
        assert "working" in chip, chip;
        assert chip.endswith(" • "), chip;
        h.app.phase = "ready";
        assert _busy_chip(h.app) == "", _busy_chip(h.app);
    } finally {
        h.close();
    }
}

test "the live screen animates the logo and keeps the header on one width" {
    h = open_tui(columns=100, rows=24);
    try {
        h.app.phase = "streaming";
        h.app.turn_started = time.time();
        h.app.spin_i = 0;
        h.app.dirty = True;
        h.step();
        first = h.term.viewport()[0];
        assert first.startswith(spin_glyph(0) + " jackal"), first;
        h.app.spin_i = 1;
        h.app.dirty = True;
        h.step();
        second = h.term.viewport()[0];
        assert second.startswith(spin_glyph(1) + " jackal"), second;
        assert first != second, "the logo animates between frames";
        assert "working" in h.term.viewport()[1], str(h.dump());
        for line in h.term.viewport() {
            assert len(line) <= 100, str(h.dump());
        }
        h.app.phase = "ready";
        h.app.turn_started = 0.0;
        h.app.dirty = True;
        h.step();
        assert h.term.viewport()[0].startswith("● jackal"), str(h.dump());
        assert "working" not in h.term.viewport()[1], str(h.dump());
    } finally {
        h.close();
    }
}

test "the spinning logo is painted with the accent colour" {
    paints = header_paints([spin_glyph(2) + " jackal • mock      ~/proj", "⠹ working 2s • 2 skills"]);
    assert paints[0].marker_attrs.fg == THEME_ACCENT and paints[0].marker_attrs.bold;
    assert paints[0].body_attrs.fg == THEME_MUTED, str(paints[0].body_attrs);
    assert paints[1].marker == 2, str(paints[1].marker);
    assert paints[1].marker_attrs.fg == THEME_ACCENT;
    assert paints[1].body_attrs.fg == THEME_MUTED, str(paints[1].body_attrs);
    idle = header_paints(["● jackal • mock      ~/proj", "2 skills"]);
    assert idle[1].attrs.fg == THEME_MUTED, str(idle[1].attrs);
}

test "extension status rides on header line two" {
    h = open_tui(columns=100, rows=24);
    try {
        reset_ext_ui();
        h.app.dirty = True;
        h.step();
        assert "indexing" not in h.screen(), str(h.dump());
        absorb_ui_events("index", [{"method": "setStatus", "args": ["indexing 42 files"]}]);
        h.app.dirty = True;
        h.step();
        lines: list[str] = h.term.viewport();
        assert "2 skills • indexing 42 files" in lines[1], str(h.dump());
        absorb_ui_events("alpha", [{"method": "setStatus", "args": ["ready"]}]);
        h.app.dirty = True;
        h.step();
        assert "alpha: ready • index: indexing 42 files" in h.term.viewport()[1], str(h.dump());
        reset_ext_ui();
        h.app.dirty = True;
        h.step();
        assert "indexing" not in h.term.viewport()[1], str(h.dump());
    } finally {
        reset_ext_ui();
        h.close();
    }
}

test "extension footer replaces the rule row above the prompt" {
    h = open_tui(columns=80, rows=24);
    try {
        reset_ext_ui();
        h.app.dirty = True;
        h.step();
        assert h.term.viewport()[-2] == "─" * 80, str(h.dump());
        absorb_ui_events("alpha", [{"method": "setFooter", "args": ["shift+tab switches model"]}]);
        h.app.dirty = True;
        h.step();
        footer_row: str = h.term.viewport()[-2].rstrip();
        assert footer_row.endswith(" shift+tab switches model"), footer_row;
        assert footer_row.startswith("─"), footer_row;
        assert len(footer_row) <= 80, str(len(footer_row));
        reset_ext_ui();
        h.app.dirty = True;
        h.step();
        assert h.term.viewport()[-2] == "─" * 80, str(h.dump());
    } finally {
        reset_ext_ui();
        h.close();
    }
}

test "extension title reaches the terminal title" {
    h = open_tui(columns=80, rows=24);
    try {
        reset_ext_ui();
        assert h.term.title.startswith("Jackal"), h.term.title;
        absorb_ui_events("alpha", [{"method": "setTitle", "args": ["ext demo"]}]);
        h.step();
        assert h.term.title.startswith("ext demo — "), h.term.title;
        reset_ext_ui();
        h.step();
        assert h.term.title.startswith("Jackal"), h.term.title;
    } finally {
        reset_ext_ui();
        h.close();
    }
}
