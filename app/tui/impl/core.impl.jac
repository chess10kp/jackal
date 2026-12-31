impl _rule(width: int, ch: str = "─") -> str {
    if width < 1 {
        return "";
    }
    return ch * width;
}

impl _meter(value: float, width: int) -> str {
    if width < 1 {
        return "";
    }
    filled = int(max(0.0, min(1.0, value)) * float(width));
    if filled > width {
        filled = width;
    }
    return ("█" * filled) + ("░" * (width - filled));
}

impl _pad_to(text: str, width: int) -> str {
    w = display_width(text);
    if w >= width {
        return truncate_text(text, width, ellipsis="…");
    }
    return text + (" " * (width - w));
}

impl _justify(left: str, right: str, width: int) -> str {
    if width < 8 {
        return truncate_text(left, width, ellipsis="…");
    }
    lw = display_width(left);
    rw = display_width(right);
    if lw + rw + 2 > width {
        right = truncate_text(right, max(0, width - lw - 3), ellipsis="…");
        rw = display_width(right);
    }
    gap = width - lw - rw;
    if gap < 1 {
        gap = 1;
    }
    return truncate_text(left + (" " * gap) + right, width, ellipsis="…");
}

impl _cwd_label -> str {
    cwd = os.getcwd();
    home = os.path.expanduser("~");
    if home and home != "/" and cwd.startswith(home) {
        cwd = "~" + cwd[len(home):];
    }
    return cwd;
}

impl _busy(app: LiveShell) -> bool {
    return app.phase == "streaming";
}

impl _brand(app: LiveShell) -> str {
    if _busy(app) {
        return spin_glyph(app.spin_i) + " jackal";
    }
    return THEME_READY_GLYPH + " jackal";
}

impl _busy_chip(app: LiveShell) -> str {
    if not _busy(app) {
        return "";
    }
    elapsed: float = 0.0;
    if app.turn_started > 0.0 {
        elapsed = time.time() - app.turn_started;
    }
    label = busy_label(app.phase, elapsed);
    if not label {
        return "";
    }
    queued = app.queued_steer + app.queued_follow;
    if queued > 0 {
        label = label + " • " + str(queued) + " queued";
    }
    return spin_glyph(app.spin_i) + " " + label + " • ";
}

impl _header_lines(app: LiveShell) -> list[str] {
    w = max(20, app.columns);
    skills_n: int = 0;
    try {
        skills_n = len(cached_skills());
    } except Exception {
        skills_n = 0;
    }
    left1 = _brand(app) + " • " + get_model();
    right1 = _cwd_label();
    left2 = _busy_chip(app) + str(skills_n) + " skill" + ("" if skills_n == 1 else "s");
    if app.jobs_chip {
        left2 = left2 + " • " + app.jobs_chip;
    }
    try {
        ext_line: str = ext_status_text();
        if ext_line {
            left2 = left2 + " • " + ext_line;
        }
    } except Exception {}
    right2 = "/ help • @ files • ctrl+c interrupts";
    if not app.proj.view.follow_tail {
        st = scroll_state(app.proj);
        above = int(st.get("hidden_above", 0));
        below = int(st.get("hidden_below", 0));
        right2 = (
            "↑ " + str(above) + " • ↓ " + str(below) + " • ctrl+end follows • shift+↑↓ lines"
        );
    }
    return [_justify(left1, right1, w), _justify(left2, right2, w)];
}

impl _welcome_lines(app: LiveShell) -> list[str] {
    w = max(20, app.columns);
    skills_n: int = 0;
    try {
        skills_n = len(cached_skills());
    } except Exception {
        skills_n = 0;
    }
    rows: list[str] = [
        "",
        "  " + THEME_READY_GLYPH + " jackal — a terminal coding agent, written in Jac.",
        "",
        "  Ask a question, describe a task, or type / for commands.",
        "  @path attaches a file • tools run without prompts • ctrl+c interrupts",
        "",
        "  /help     all commands        /skills   " + str(skills_n) + " available",
        "  /mcp      server status       /model    switch model",
        "",
    ];
    out: list[str] = [];
    for row in rows {
        out.append(truncate_text(str(row), w, ellipsis="…"));
    }
    return out;
}

impl _next_id(app: LiveShell) -> str {
    app.msg_n += 1;
    return "m" + str(app.msg_n);
}

impl _commit_messages(app: LiveShell) {
    app.rev += 1;
    apply_transcript_revision(app.proj, app.rev, app.messages);
    app.message_ends = [];
    app.dirty = True;
}

impl _append_turn(app: LiveShell, role: str, body: str) -> str {
    mid = _next_id(app);
    content = format_turn(role, body);
    if app.messages and role != "tool" {
        content = "\n" + content;
    }
    app.messages.append(TranscriptMessage(message_id=mid, content=content, content_rev=1, role=role));
    return mid;
}

impl _show_history(app: LiveShell, msgs: list[dict[str, any]]) {
    app.messages = [];
    for m in msgs {
        if isinstance(m, dict) and str(m.get("role", "")) != "system" {
            body = str(m.get("content", ""));
            reason = str(m.get("stopReason", ""));
            if reason in ("failed", "interrupted") {
                body += "\n[" + reason + "]";
            }
            _append_turn(app, str(m.get("role", "")), body);
        }
    }
    _commit_messages(app);
}

impl _push_turn(app: LiveShell, role: str, body: str) -> str {
    mid = _append_turn(app, role, body);
    _commit_messages(app);
    return mid;
}

impl _rewrite_turn(app: LiveShell, message_id: str, role: str, body: str) {
    updated: list[TranscriptMessage] = [];
    for message in app.messages {
        if message.message_id == message_id {
            updated.append(
                TranscriptMessage(
                    message_id=message_id,
                    content=format_turn(role, body),
                    content_rev=message.content_rev + 1,
                    role=role,
                ),
            );
        } else {
            updated.append(message);
        }
    }
    app.messages = updated;
    _commit_messages(app);
}

impl _finish_turn(app: LiveShell, message_id: str, role: str, body: str) {
    kept: list[TranscriptMessage] = [];
    found: bool = False;
    trailing: bool = False;
    for message in app.messages {
        if message.message_id == message_id {
            found = True;
        } else {
            if found {
                trailing = True;
            }
            kept.append(message);
        }
    }
    if not found or not trailing {
        _rewrite_turn(app, message_id, role, body);
        return;
    }
    kept.append(
        TranscriptMessage(
            message_id=_next_id(app), content=format_turn(role, body), content_rev=1, role=role
        ),
    );
    app.messages = kept;
    _commit_messages(app);
}

impl _install_layout(app: LiveShell) {
    configure_main_shell_layout(app.renderer.layout, app.shell);
    set_node_contract(
        app.renderer, app.shell.header, LayoutSpec(width=fill_axis(), height=fixed_axis(2))
    );
    set_node_contract(
        app.renderer, app.shell.status, LayoutSpec(width=fill_axis(), height=fixed_axis(0))
    );
    set_node_contract(
        app.renderer, app.shell.prompt, LayoutSpec(width=fill_axis(), height=fixed_axis(2))
    );
}

impl _prompt_lines(app: LiveShell) -> list[str] {
    draft = app.shell.prompt.draft;
    w = app.columns;
    body = truncate_text("› " + draft, w, ellipsis="…");
    footer: str = "";
    try {
        footer = ext_footer_text();
    } except Exception {
        footer = "";
    }
    if not footer {
        return [_rule(w), body];
    }
    footer = truncate_text(footer, max(1, w - 4), ellipsis="…");
    pad: int = max(0, w - display_width(footer) - 2);
    return [_rule(pad) + " " + footer + " ", body];
}

impl _scroll_transcript(app: LiveShell, delta: int) {
    if delta == 0 {
        return;
    }
    scroll_lines(app.proj, delta);
    app.dirty = True;
}

impl _scroll_transcript_page(app: LiveShell, direction: int) {
    scroll_page(app.proj, direction);
    app.dirty = True;
}

impl _scroll_transcript_prompt(app: LiveShell, direction: int) {
    scroll_prompt(app.proj, direction);
    app.dirty = True;
}

impl _scroll_transcript_top(app: LiveShell) {
    scroll_top(app.proj);
    app.dirty = True;
}

impl _scroll_transcript_bottom(app: LiveShell) {
    scroll_bottom(app.proj);
    app.dirty = True;
}

impl _transcript_following(app: LiveShell) -> bool {
    return bool(scroll_state(app.proj).get("following", True));
}
