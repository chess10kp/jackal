import from tui.harness { open_tui }

def _hex2(v: int) -> str {
    digits = "0123456789abcdef";
    return str(digits[(v // 16) % 16]) + str(digits[v % 16]);
}

def _hex256(n: int) -> str {
    if n < 232 {
        k: int = n - 16;
        steps: list[int] = [0, 95, 135, 175, 215, 255];
        return _hex2(steps[k // 36]) + _hex2(steps[(k // 6) % 6]) + _hex2(steps[k % 6]);
    }
    g: int = 8 + (n - 232) * 10;
    return _hex2(g) + _hex2(g) + _hex2(g);
}

test "roles map to distinct palette entries" {
    assert role_attrs("user").fg == THEME_USER, str(role_attrs("user"));
    assert role_attrs("tool").fg == THEME_TOOL, str(role_attrs("tool"));
    assert role_attrs("tool_output").dim, str(role_attrs("tool_output"));
    assert role_attrs("tool_output").fg == THEME_TOOL_OUT;
    assert role_attrs("skill").bold and role_attrs("skill").fg == THEME_SKILL;
    assert role_attrs("error").fg == THEME_ERROR;
    assert role_attrs("brand").fg == THEME_ACCENT and role_attrs("brand").bold;
    assert role_attrs("sel").bg == THEME_SEL_BG, str(role_attrs("sel"));
    assert role_attrs("assistant") is None, "assistant should keep the default color";
    assert role_attrs("") is None;
}

test "transcript paints colour user turns, tool calls and their output" {
    lines = [
        "hi there",
        "● read_file",
        "    path a.jac",
        "  ↳ result",
        "● skill demo — a demo",
        "  /tmp/demo/SKILL.md",
    ];
    roles = ["user", "tool", "tool", "tool", "tool", "tool"];
    paints = transcript_paints(lines, roles);
    assert len(paints) == 6, str(len(paints));
    assert paints[0].attrs.fg == THEME_USER, str(paints[0].attrs);
    assert paints[1].attrs.fg == THEME_TOOL, "tool calls are amber: " + str(paints[1].attrs);
    assert paints[2].attrs.dim, "tool args are dim";
    assert paints[3].attrs.dim, "tool output is dim";
    assert paints[4].attrs.fg == THEME_SKILL, str(paints[4].attrs);
    assert paints[5].attrs.dim, str(paints[5].attrs);
}

test "tool calls without a skill prefix use the tool colour" {
    paints = transcript_paints(["● write_file", "    path b"], ["tool", "tool"]);
    assert paints[0].attrs.fg == THEME_TOOL, str(paints[0].attrs);
    assert paints[1].attrs.dim;
}

test "assistant lines keep the terminal default colour" {
    paints = transcript_paints(
        ["here is an answer", "", "• bullet"], ["assistant", "assistant", "assistant"]
    );
    assert paints[0].attrs is None, str(paints[0].attrs);
    assert paints[2].attrs is None, str(paints[2].attrs);
}

test "header brands the product and mutes the status row" {
    paints = header_paints([
        "● jackal • mock                     ~/proj",
        "3 skills                  / help • @ files • ctrl+c interrupts",
    ]);
    assert paints[0].marker == display_width("● jackal"), str(paints[0].marker);
    assert paints[0].marker_attrs.fg == THEME_ACCENT and paints[0].marker_attrs.bold;
    assert paints[0].body_attrs.fg == THEME_MUTED, str(paints[0].body_attrs);
    assert paints[1].attrs.fg == THEME_MUTED, str(paints[1].attrs);
    loader = header_paints(["● jackal • mock", "⠹ working 4s • 3 skills       / help"]);
    assert loader[1].marker == 2, str(loader[1].marker);
    assert loader[1].marker_attrs.fg == THEME_ACCENT and loader[1].marker_attrs.bold;
    assert loader[1].body_attrs.fg == THEME_MUTED, str(loader[1].body_attrs);
    scrolled = header_paints(["● jackal • mock", "↑ 12 • ↓ 0 • ctrl+end follows"]);
    assert scrolled[1].attrs.fg == THEME_WARN, str(scrolled[1].attrs);
}

test "prompt paints the rule, the gate and the selected popup row" {
    paints = prompt_paints(
        ["→ /exit — quit jackal", "/help — list commands"], ["────────────────", "› "]
    );
    assert paints[0].marker == 2 and paints[0].marker_attrs.bg == THEME_SEL_BG, str(paints[0]);
    assert paints[0].body_attrs.fg == THEME_SEL_FG, str(paints[0].body_attrs);
    assert paints[1].attrs is None, "unselected popup rows stay default";
    assert paints[2].attrs.fg == THEME_FRAME, str(paints[2].attrs);
    assert paints[3].marker == 2 and paints[3].marker_attrs.fg == THEME_ACCENT, str(paints[3]);
}

test "window chrome frames borders, titles and the selected row" {
    lines = [
        "┌──────┐",
        "│  MCP STATUS  │",
        "│  → alpha     │",
        "│    beta      │",
        "│              │",
        "│  esc close   │",
        "└──────┘",
    ];
    paints = window_paints(lines);
    assert paints[0].attrs.fg == THEME_FRAME, str(paints[0].attrs);
    assert paints[6].attrs.fg == THEME_FRAME;
    assert paints[1].body_attrs.fg == THEME_ACCENT and paints[1].body_attrs.bold;
    assert paints[2].body_attrs.bg == THEME_SEL_BG, str(paints[2].body_attrs);
    assert paints[4].body_attrs.fg == THEME_HINT and paints[4].body_attrs.dim;
    assert paints[2].marker == 4, str(paints[2].marker);
}

test "the live screen uses colour for roles instead of gutters" {
    h = open_tui(script=[{"text": "hello back"}], columns=90, rows=24);
    try {
        h.type_text("zebra");
        h.press("enter");
        h.wait_for("hello back");
        row = h.term.find("zebra");
        assert row is not None, h.dump();
        brand = h.term.cell(0, 0);
        assert brand["fg"] == _hex256(THEME_ACCENT), str(brand);
        gate = h.term.find("›");
        assert gate is not None, h.dump();
        assert h.term.cell(int(gate[0]), int(gate[1]))["fg"] == _hex256(THEME_ACCENT);
        user_row = h.term.find("zebra");
        assert h.term.cell(int(user_row[0]), int(user_row[1]))["fg"] == _hex256(THEME_USER), str(
            h.term.cell(int(user_row[0]), int(user_row[1]))
        );
        assert "› zebra" not in h.screen(), "user lines should not carry a gutter any more";
    } finally {
        h.close();
    }
}

test "extension theme colours map onto our roles and reset cleanly" {
    base_accent: int = THEME_ACCENT;
    base_frame: int = THEME_FRAME;
    try {
        result: dict[str, any] = apply_theme(
            "corp",
            {
                "accent": "#ff0000",
                "border": "#00ff00",
                "toolTitle": "#0000ff",
                "notARole": "#123456",
                "error": "not-a-colour",
            },
        );
        assert result["ok"] is False, str(result);
        assert result["name"] == "corp", str(result);
        applied: list[any] = result["applied"];
        assert "accent" in applied and "border" in applied, str(applied);
        ignored: list[any] = result["ignored"];
        assert "notARole" in ignored, str(ignored);
        invalid: list[any] = result["invalid"];
        assert "error" in invalid, str(invalid);
        assert THEME_ACCENT == nearest_256(255, 0, 0), str(THEME_ACCENT);
        assert THEME_FRAME == nearest_256(0, 255, 0), str(THEME_FRAME);
        assert THEME_TOOL == nearest_256(0, 0, 255), str(THEME_TOOL);
        assert THEME_ERROR == 203, str(THEME_ERROR);
        palette: dict[str, any] = current_theme();
        assert palette["name"] == "corp", str(palette);
        roles: dict[str, any] = palette["colors"];
        assert roles["accent"] == THEME_ACCENT, str(roles);
    } finally {
        reset_theme_palette();
    }
    assert THEME_ACCENT == base_accent, str(THEME_ACCENT);
    assert THEME_FRAME == base_frame, str(THEME_FRAME);
    assert current_theme()["name"] == "jackal", str(current_theme());
}

test "theme colour parsing accepts palette indices, hex and defaults" {
    assert parse_theme_colour(196) == 196;
    assert parse_theme_colour("196") == 196;
    assert parse_theme_colour("") == -1;
    assert parse_theme_colour("#FF0000") == nearest_256(255, 0, 0);
    assert parse_theme_colour("#f00") == nearest_256(255, 0, 0);
    assert parse_theme_colour("#808080") == nearest_256(128, 128, 128);
    assert parse_theme_colour("oklch(0.5 0.1 200)") == -2;
    assert parse_theme_colour(None) == -2;
    assert parse_theme_colour(300) == -2;
    assert theme_names() == ["jackal"], str(theme_names());
}
