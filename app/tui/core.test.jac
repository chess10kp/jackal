import time;

import from tui.harness { open_tui }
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
    assert busy_label("approval", 1.0) == "waiting for approval";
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
        h.app.phase = "approval";
        assert "waiting for approval" in _busy_chip(h.app), _busy_chip(h.app);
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
    paints = header_paints([spin_glyph(2) + " jackal • mock      ~/proj", "⠹ working 2s • ● normal"]);
    assert paints[0].marker_attrs.fg == THEME_ACCENT and paints[0].marker_attrs.bold;
    assert paints[0].body_attrs.fg == THEME_MUTED, str(paints[0].body_attrs);
    assert paints[1].marker == 2, str(paints[1].marker);
    assert paints[1].marker_attrs.fg == THEME_ACCENT;
    assert paints[1].body_attrs.fg == THEME_MUTED, str(paints[1].body_attrs);
    idle = header_paints(["● jackal • mock      ~/proj", "● normal • 2 skills"]);
    assert idle[1].marker_attrs.fg == THEME_SUCCESS, str(idle[1].marker_attrs);
}
