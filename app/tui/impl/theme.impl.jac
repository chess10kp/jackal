glob THEME_BRAND: str = "◆ jackal",
     THEME_PROMPT: str = "❯ ";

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
        if text.startswith("⏺ skill ") {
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

impl _badge_attrs(badge: str) -> StyleAttrs {
    if "normal" in badge {
        return _attrs(fg=THEME_SUCCESS, bold=True);
    }
    if "plan" in badge {
        return _attrs(fg=THEME_ACCENT, bold=True);
    }
    if "auto" in badge {
        return _attrs(fg=THEME_WARN, bold=True);
    }
    if "yolo" in badge {
        return _attrs(fg=THEME_ERROR, bold=True);
    }
    if "ask" in badge {
        return _attrs(fg=THEME_SKILL, bold=True);
    }
    return _attrs(fg=THEME_MUTED, bold=True);
}

impl header_paints(lines: list[str]) -> list[LinePaint] {
    paints: list[LinePaint] = [];
    for (i, line) in enumerate(lines) {
        text = str(line);
        if i == 0 {
            brand_w = display_width(THEME_BRAND);
            if text.startswith(THEME_BRAND) {
                paints.append(
                    LinePaint(
                        marker=brand_w,
                        marker_attrs=role_attrs("brand"),
                        body_attrs=_attrs(fg=THEME_MUTED),
                    ),
                );
            } else {
                paints.append(LinePaint(attrs=role_attrs("brand")));
            }
            continue;
        }
        if "▲" in text {
            paints.append(LinePaint(attrs=role_attrs("warn")));
            continue;
        }
        badge_end = text.find(" · ");
        if badge_end > 0 {
            badge = text[:badge_end];
            paints.append(
                LinePaint(
                    marker=display_width(badge),
                    marker_attrs=_badge_attrs(badge),
                    body_attrs=role_attrs("hint"),
                ),
            );
            continue;
        }
        paints.append(LinePaint(attrs=role_attrs("hint")));
    }
    return paints;
}

impl welcome_paints(lines: list[str]) -> list[LinePaint] {
    paints: list[LinePaint] = [];
    for line in lines {
        text = str(line);
        if "◆ jackal" in text {
            idx = text.find("◆ jackal");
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
        if text.startswith("> ") {
            paints.append(
                LinePaint(
                    marker=2,
                    marker_attrs=_attrs(fg=THEME_ACCENT, bg=THEME_SEL_BG, bold=True),
                    body_attrs=role_attrs("sel"),
                ),
            );
        } elif text.startswith("⌃ ") {
            paints.append(LinePaint(attrs=role_attrs("brand")));
        } elif text.startswith("↑↓") or text.startswith("Enter") or text.startswith("Space") {
            paints.append(LinePaint(attrs=role_attrs("hint")));
        } elif text.startswith("/ ") {
            paints.append(LinePaint(attrs=role_attrs("muted")));
        } elif text.startswith("(no matches)") {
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
        gate = text.find("❯");
        if gate >= 0 and gate <= 12 {
            paints.append(
                LinePaint(
                    marker=gate + display_width("❯ "),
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
        if text.startswith("│") and "> " in text {
            idx = text.find("> ") + 1;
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
