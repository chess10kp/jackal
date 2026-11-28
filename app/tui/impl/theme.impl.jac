def _role_value(role: str) -> int;
def _set_role_value(role: str, colour: int);

impl theme_role_map -> dict[str, str] {
    return {
        "accent": "accent",
        "border": "frame",
        "borderAccent": "frame",
        "borderMuted": "hint",
        "success": "success",
        "error": "error",
        "warning": "warn",
        "muted": "muted",
        "dim": "hint",
        "thinkingText": "hint",
        "userMessageText": "user",
        "toolTitle": "tool",
        "toolOutput": "tool_out",
        "selectedBg": "sel_bg",
        "selectedText": "sel_fg",
    };
}

impl _role_value(role: str) -> int {
    if role == "accent" {
        return THEME_ACCENT;
    } elif role == "accent_soft" {
        return THEME_ACCENT_SOFT;
    } elif role == "user" {
        return THEME_USER;
    } elif role == "tool" {
        return THEME_TOOL;
    } elif role == "tool_out" {
        return THEME_TOOL_OUT;
    } elif role == "skill" {
        return THEME_SKILL;
    } elif role == "error" {
        return THEME_ERROR;
    } elif role == "success" {
        return THEME_SUCCESS;
    } elif role == "warn" {
        return THEME_WARN;
    } elif role == "muted" {
        return THEME_MUTED;
    } elif role == "hint" {
        return THEME_HINT;
    } elif role == "frame" {
        return THEME_FRAME;
    } elif role == "sel_bg" {
        return THEME_SEL_BG;
    } elif role == "sel_fg" {
        return THEME_SEL_FG;
    }
    return -1;
}

impl _set_role_value(role: str, colour: int) {
    if role == "accent" {
        THEME_ACCENT = colour;
    } elif role == "accent_soft" {
        THEME_ACCENT_SOFT = colour;
    } elif role == "user" {
        THEME_USER = colour;
    } elif role == "tool" {
        THEME_TOOL = colour;
    } elif role == "tool_out" {
        THEME_TOOL_OUT = colour;
    } elif role == "skill" {
        THEME_SKILL = colour;
    } elif role == "error" {
        THEME_ERROR = colour;
    } elif role == "success" {
        THEME_SUCCESS = colour;
    } elif role == "warn" {
        THEME_WARN = colour;
    } elif role == "muted" {
        THEME_MUTED = colour;
    } elif role == "hint" {
        THEME_HINT = colour;
    } elif role == "frame" {
        THEME_FRAME = colour;
    } elif role == "sel_bg" {
        THEME_SEL_BG = colour;
    } elif role == "sel_fg" {
        THEME_SEL_FG = colour;
    }
}

impl nearest_256(r: int, g: int, b: int) -> int {
    chan: list[int] = [max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b))];
    grey_avg: int = (chan[0] + chan[1] + chan[2]) // 3;
    if abs(chan[0] - grey_avg) < 10 and abs(chan[1] - grey_avg) < 10
        and abs(chan[2] - grey_avg) < 10
    {
        if grey_avg < 8 {
            return 16;
        }
        if grey_avg > 248 {
            return 231;
        }
        step: int = (grey_avg - 8) // 10;
        return 232 + min(23, step);
    }
    levels: list[int] = [0, 95, 135, 175, 215, 255];
    best: int = 0;
    best_dist: int = 1 << 30;
    for ri in range(6) {
        for gi in range(6) {
            for bi in range(6) {
                dr: int = levels[ri] - chan[0];
                dg: int = levels[gi] - chan[1];
                db: int = levels[bi] - chan[2];
                dist: int = dr * dr + dg * dg + db * db;
                if dist < best_dist {
                    best_dist = dist;
                    best = 16 + 36 * ri + 6 * gi + bi;
                }
            }
        }
    }
    return best;
}

def _hex_digits(text: str) -> int;

impl _hex_digits(text: str) -> int {
    try {
        return int(text, 16);
    } except Exception {
        return -1;
    }
}

impl parse_theme_colour(value: any) -> int {
    if isinstance(value, bool) {
        return -2;
    }
    if isinstance(value, int) {
        idx: int = int(value);
        if idx >= 0 and idx <= 255 {
            return idx;
        }
        return -2;
    }
    if not isinstance(value, str) {
        return -2;
    }
    text: str = value.strip();
    if not text {
        return -1;
    }
    if text.startswith("#") {
        body: str = text[1:];
        if len(body) == 3 {
            r: int = _hex_digits(body[0] + body[0]);
            g: int = _hex_digits(body[1] + body[1]);
            b: int = _hex_digits(body[2] + body[2]);
            if r < 0 or g < 0 or b < 0 {
                return -2;
            }
            return nearest_256(r, g, b);
        }
        if len(body) == 6 {
            r2: int = _hex_digits(body[0:2]);
            g2: int = _hex_digits(body[2:4]);
            b2: int = _hex_digits(body[4:6]);
            if r2 < 0 or g2 < 0 or b2 < 0 {
                return -2;
            }
            return nearest_256(r2, g2, b2);
        }
        return -2;
    }
    if text.isdigit() {
        idx2: int = int(text);
        if idx2 >= 0 and idx2 <= 255 {
            return idx2;
        }
    }
    return -2;
}

impl reset_theme_palette -> int {
    restored: int = 0;
    for role in THEME_BASELINE {
        _set_role_value(str(role), int(THEME_BASELINE[role]));
        restored += 1;
    }
    THEME_APPLIED.clear();
    THEME_NAME = "jackal";
    return restored;
}

impl apply_theme(name: str, colors: dict[str, any]) -> dict[str, any] {
    applied: list[str] = [];
    ignored: list[str] = [];
    invalid: list[str] = [];
    roles: dict[str, str] = theme_role_map();
    if not THEME_BASELINE {
        for our_role in [
            "accent",
            "accent_soft",
            "user",
            "tool",
            "tool_out",
            "skill",
            "error",
            "success",
            "warn",
            "muted",
            "hint",
            "frame",
            "sel_bg",
            "sel_fg",
        ] {
            THEME_BASELINE[str(our_role)] = _role_value(str(our_role));
        }
    }
    for key in colors {
        pi_role: str = str(key);
        our_role: str = str(roles.get(pi_role, ""));
        if not our_role {
            ignored.append(pi_role);
            continue;
        }
        colour: int = parse_theme_colour(colors[key]);
        if colour == -2 {
            invalid.append(pi_role);
            continue;
        }
        _set_role_value(our_role, colour);
        THEME_APPLIED[pi_role] = pi_role;
        applied.append(pi_role);
    }
    if name.strip() {
        THEME_NAME = name.strip();
    } elif not applied and not ignored {
        THEME_NAME = "jackal";
    } else {
        THEME_NAME = "extension";
    }
    return {
        "ok": len(invalid) == 0,
        "applied": applied,
        "ignored": ignored,
        "invalid": invalid,
        "name": THEME_NAME,
    };
}

impl current_theme -> dict[str, any] {
    colors: dict[str, any] = {};
    for pi_role in theme_role_map() {
        our_role: str = str(theme_role_map()[pi_role]);
        colors[str(pi_role)] = _role_value(our_role);
    }
    return {"name": THEME_NAME, "colors": colors};
}

impl theme_names -> list[str] {
    return ["jackal"];
}

impl theme_setting -> dict[str, any] {
    return {"name": THEME_NAME, "themes": theme_names()};
}

glob THEME_BRAND: str = "● jackal",
     THEME_PROMPT: str = "› ";

impl _attrs(
    fg: int = -1,
    bg: int = -1,
    bold: bool = False,
    dim: bool = False,
    italic: bool = False,
    underline: bool = False,
) -> StyleAttrs {
    out = StyleAttrs();
    if fg >= 0 {
        out.fg = fg;
    }
    if bg >= 0 {
        out.bg = bg;
    }
    out.bold = bold;
    out.dim = dim;
    out.italic = italic;
    out.underline = underline;
    return out;
}

impl role_attrs(role: str) -> StyleAttrs | None {
    if role == "user" {
        return _attrs(fg=THEME_USER);
    }
    if role == "tool" {
        return _attrs(fg=THEME_TOOL);
    }
    if role == "tool_output" {
        return _attrs(fg=THEME_TOOL_OUT, dim=True);
    }
    if role == "skill" {
        return _attrs(fg=THEME_SKILL, bold=True);
    }
    if role == "error" {
        return _attrs(fg=THEME_ERROR, bold=True);
    }
    if role == "success" {
        return _attrs(fg=THEME_SUCCESS);
    }
    if role == "warn" {
        return _attrs(fg=THEME_WARN);
    }
    if role == "muted" {
        return _attrs(fg=THEME_MUTED, dim=True);
    }
    if role == "hint" {
        return _attrs(fg=THEME_HINT, dim=True);
    }
    if role == "brand" {
        return _attrs(fg=THEME_ACCENT, bold=True);
    }
    if role == "frame" {
        return _attrs(fg=THEME_FRAME);
    }
    if role == "sel" {
        return _attrs(fg=THEME_SEL_FG, bg=THEME_SEL_BG, bold=True);
    }
    return None;
}

impl transcript_paints(lines: list[str], roles: list[str]) -> list[LinePaint] {
    paints: list[LinePaint] = [];
    for (i, line) in enumerate(lines) {
        text = str(line);
        role = str(roles[i]) if i < len(roles) else "";
        if text.startswith("● skill ") {
            paints.append(LinePaint(attrs=role_attrs("skill")));
            continue;
        }
        if role == "tool" {
            if text.startswith("  ") or text.startswith("\t") {
                paints.append(LinePaint(attrs=role_attrs("tool_output")));
            } elif not text.strip() {
                paints.append(LinePaint());
            } else {
                paints.append(LinePaint(attrs=role_attrs("tool")));
            }
            continue;
        }
        if role == "skill" {
            if text.startswith("  ") {
                paints.append(LinePaint(attrs=role_attrs("tool_output")));
            } else {
                paints.append(LinePaint(attrs=role_attrs("skill")));
            }
            continue;
        }
        if role == "user" {
            if not text.strip() {
                paints.append(LinePaint());
            } else {
                paints.append(LinePaint(attrs=role_attrs("user")));
            }
            continue;
        }
        paints.append(LinePaint(attrs=role_attrs(role)));
    }
    return paints;
}

impl _is_spinner(first: str) -> bool {
    return first in THEME_SPINNER;
}

impl header_paints(lines: list[str]) -> list[LinePaint] {
    paints: list[LinePaint] = [];
    for (i, line) in enumerate(lines) {
        text = str(line);
        if i == 0 {
            word = text.find("jackal");
            if word >= 0 {
                paints.append(
                    LinePaint(
                        marker=word + display_width("jackal"),
                        marker_attrs=role_attrs("brand"),
                        body_attrs=_attrs(fg=THEME_MUTED),
                    ),
                );
            } else {
                paints.append(LinePaint(attrs=role_attrs("brand")));
            }
            continue;
        }
        if "↑ " in text and "↓ " in text {
            paints.append(LinePaint(attrs=role_attrs("warn")));
            continue;
        }
        if _is_spinner(str(text[:1])) {
            spin_end = text.find(" • ");
            if spin_end < 0 {
                spin_end = len(text);
            }
            paints.append(
                LinePaint(
                    marker=2,
                    marker_attrs=_attrs(fg=THEME_ACCENT, bold=True),
                    body_attrs=role_attrs("muted"),
                ),
            );
            continue;
        }
        paints.append(LinePaint(attrs=role_attrs("muted")));
    }
    return paints;
}

impl welcome_paints(lines: list[str]) -> list[LinePaint] {
    paints: list[LinePaint] = [];
    for line in lines {
        text = str(line);
        if "jackal —" in text {
            idx = text.find(THEME_READY_GLYPH);
            paints.append(
                LinePaint(
                    marker=idx + display_width(THEME_BRAND),
                    marker_attrs=role_attrs("brand"),
                    body_attrs=_attrs(fg=THEME_MUTED),
                ),
            );
        } elif text.strip().startswith("/") {
            paints.append(LinePaint(attrs=_attrs(fg=THEME_ACCENT_SOFT)));
        } elif text.strip() {
            paints.append(LinePaint(attrs=role_attrs("muted")));
        } else {
            paints.append(LinePaint());
        }
    }
    return paints;
}

impl prompt_paints(popup_rows: list[str], prompt_lines: list[str]) -> list[LinePaint] {
    paints: list[LinePaint] = [];
    for row in popup_rows {
        text = str(row);
        if text.startswith("→ ") {
            paints.append(
                LinePaint(
                    marker=2,
                    marker_attrs=_attrs(fg=THEME_ACCENT, bg=THEME_SEL_BG, bold=True),
                    body_attrs=role_attrs("sel"),
                ),
            );
        } elif text.startswith("› ") {
            paints.append(LinePaint(attrs=role_attrs("brand")));
        } elif text.startswith("↑↓") or text.startswith("Enter") or text.startswith("Space") {
            paints.append(LinePaint(attrs=role_attrs("hint")));
        } elif text.startswith("/ ") {
            paints.append(LinePaint(attrs=role_attrs("muted")));
        } elif text.startswith("  No matches") {
            paints.append(LinePaint(attrs=role_attrs("muted")));
        } else {
            paints.append(LinePaint());
        }
    }
    for line in prompt_lines {
        text = str(line);
        if text.startswith("──") {
            paints.append(LinePaint(attrs=role_attrs("frame")));
            continue;
        }
        gate = text.find("›");
        if gate >= 0 and gate <= 12 {
            paints.append(
                LinePaint(
                    marker=gate + display_width("› "),
                    marker_attrs=_attrs(fg=THEME_ACCENT, bold=True),
                    body_attrs=None,
                ),
            );
            continue;
        }
        paints.append(LinePaint());
    }
    return paints;
}

impl window_paints(lines: list[str]) -> list[LinePaint] {
    paints: list[LinePaint] = [];
    last = len(lines) - 1;
    for (i, line) in enumerate(lines) {
        text = str(line);
        if i == 0 or i == last {
            paints.append(LinePaint(attrs=role_attrs("frame")));
            continue;
        }
        if i == 1 {
            paints.append(
                LinePaint(
                    marker=1,
                    marker_attrs=role_attrs("frame"),
                    body_attrs=_attrs(fg=THEME_ACCENT, bold=True),
                ),
            );
            continue;
        }
        if i >= last - 2 {
            paints.append(
                LinePaint(marker=1, marker_attrs=role_attrs("frame"), body_attrs=role_attrs("hint"))
            );
            continue;
        }
        if text.startswith("│") and "→ " in text {
            idx = text.find("→ ") + 1;
            paints.append(
                LinePaint(
                    marker=idx,
                    marker_attrs=role_attrs("frame"),
                    body_attrs=_attrs(fg=THEME_SEL_FG, bg=THEME_SEL_BG, bold=True),
                ),
            );
            continue;
        }
        if text.startswith("│") and "│" in text[1:] {
            paints.append(LinePaint(attrs=None));
            continue;
        }
        paints.append(LinePaint());
    }
    return paints;
}

impl spin_glyph(tick: int) -> str {
    if len(THEME_SPINNER) == 0 {
        return THEME_READY_GLYPH;
    }
    idx = tick % len(THEME_SPINNER);
    if idx < 0 {
        idx += len(THEME_SPINNER);
    }
    return str(THEME_SPINNER[idx]);
}

impl busy_label(phase: str, elapsed_s: float) -> str {
    if phase != "streaming" {
        return "";
    }
    secs = int(elapsed_s);
    if secs <= 0 {
        return "working";
    }
    if secs < 60 {
        return "working " + str(secs) + "s";
    }
    return "working " + str(secs // 60) + "m" + str(secs % 60) + "s";
}
