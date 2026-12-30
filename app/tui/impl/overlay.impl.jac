impl _ui_modal_lines(app: LiveShell) -> list[str] {
    m: any = _ui_modal_state(app);
    inner = 46;
    method = str(m.get("method", ""));
    head = "? [ui] " + method.upper();
    body: list[str] = [];
    title = str(m.get("title", ""));
    message = str(m.get("message", ""));
    placeholder = str(m.get("placeholder", ""));
    if method == "permission" {
        width = max(12, min(86, app.columns - 4));
        size = width - 6;
        height = max(1, min(10, app.rows - 10));
        offset = int(m["selected"]);
        count = (len(message) + size - 1) // size;
        m["last"] = max(0, count - height);
        for idx in range(offset, min(count, offset + height)) {
            body.append(message[idx * size:(idx + 1) * size]);
        }
        if count > height {
            body.append("↑↓ scroll " + str(offset + 1) + "/" + str(count));
        }
        body.append("y allow once   n/Esc deny");
        return window_frame(WindowSpec(title="Tool permission", width=width), body);
    }
    if title {
        body.append(title[:inner - 4]);
    }
    if message {
        body.append(message[:inner - 4]);
    }
    body.append("");
    if method == "select" {
        options: list[any] = list(m.get("options", []));
        sel = int(m.get("selected", 0));
        i = 0;
        for opt in options[:8] {
            mark = "→" if i == sel else " ";
            body.append(mark + " " + str(opt)[:inner - 6]);
            i += 1;
        }
        body.append("");
        body.append("  ↑↓ move   Enter choose   Esc cancel");
    } elif method == "confirm" {
        body.append("  y yes    n/Esc no");
    } else {
        draft = str(m.get("draft", ""));
        shown = draft or placeholder;
        body.append("  › " + shown[:inner - 6]);
        body.append("");
        body.append("  Enter submit (empty allowed)   Esc cancel");
    }
    return window_frame(WindowSpec(title=head, width=inner), body);
}

impl _picker_popup_rows(app: LiveShell) -> list[str] {
    p: any = _picker_state(app);
    if p is None {
        return [];
    }
    width = max(12, app.columns - 2);
    title = str(p.get("title", "CHOICE"));
    out: list[str] = [truncate_text(" " + title, width, ellipsis="…")];
    if str(p.get("mode", "select")) == "input" {
        draft = str(p.get("draft", ""));
        if title == "LOGIN" {
            hint = "(paste redirect URL or code)" if p.get("providerId") == "anthropic" else "(paste API key)";
            if p.get("providerId") == "openai" {
                hint = "(paste callback URL)";
            }
            shown = ("*" * len(draft)) if draft else hint;
            out.append(truncate_text("  " + str(p.get("providerId", "")), width, ellipsis="…"));
        } else {
            shown = draft or "(type a value)";
        }
        out.append(truncate_text("› " + shown, width, ellipsis="…"));
        out.append("Enter submit • Esc cancel");
        return out;
    }
    vis: tuple[list[str], list[str]] = _picker_filtered(p);
    labels: list[str] = [];
    opts = vis[0];
    ids = vis[1];
    toggled: list[str] = list(p.get("toggled", []));
    for i in range(len(opts)) {
        label = str(opts[i]);
        if bool(p.get("multi", False)) {
            rid = str(ids[i]) if i < len(ids) else "";
            label = ("✓ " if rid in toggled else "  ") + label;
        }
        labels.append(label);
    }
    if str(p.get("filter", "")) {
        out.append(truncate_text("/ " + str(p.get("filter", "")), width, ellipsis="…"));
    }
    if labels {
        max_rows = min(6, max(1, app.rows // 3));
        view: tuple[list[str], int] = window_view(labels, int(p.get("selected", 0)), max_rows);
        out.extend([truncate_text(row, width, ellipsis="…") for row in view[0]]);
    } else {
        out.append("  No matches");
    }
    if bool(p.get("multi", False)) {
        out.append("↑↓ move • type filter • Space toggle • Enter choose • Esc close");
    } else {
        out.append("↑↓ move • type filter • Enter choose • Esc close");
    }
    return [truncate_text(row, width, ellipsis="…") for row in out];
}

impl _ui_select_popup_rows(app: LiveShell) -> list[str] {
    m: any = _ui_modal_state(app);
    if m is None {
        return [];
    }
    options: list[any] = list(m.get("options", []));
    filt = str(m.get("filter", ""));
    q = filt.lower();
    labels: list[str] = [];
    for option in options {
        label = str(option);
        if not q or q in label.lower() {
            labels.append(label);
        }
    }
    width = max(12, app.columns - 2);
    title = str(m.get("title", "")) or str(m.get("message", "SELECT"));
    out: list[str] = [truncate_text(" " + title, width, ellipsis="…")];
    if filt {
        out.append(truncate_text("/ " + filt, width, ellipsis="…"));
    }
    if labels {
        max_rows = min(6, max(1, app.rows // 3));
        view: tuple[list[str], int] = window_view(labels, int(m.get("selected", 0)), max_rows);
        out.extend([truncate_text(row, width, ellipsis="…") for row in view[0]]);
    } else {
        out.append("  No matches");
    }
    out.append("↑↓ move • type filter • Enter choose • Esc cancel");
    return [truncate_text(row, width, ellipsis="…") for row in out];
}

impl _paint_overlay(app: LiveShell, lines: list[str], outer_width: int = 48) {
    ov: UiNode | None = app.shell.approval;
    if ov is None {
        return;
    }
    app.overlay_width = outer_width;
    set_node_contract(
        app.renderer,
        ov,
        LayoutSpec(
            width=fixed_axis(outer_width),
            height=fixed_axis(len(lines)),
            overlay_anchor=OverlayAnchor.CENTER,
        ),
    );
    set_node_content(app.renderer, ov, lines);
    set_line_paints(node_id(ov), window_paints(lines));
    mark_semantic_dirty(app.renderer, ov);
    mark_layout_dirty(app.renderer, ov);
}

impl _model_completion_candidates(prefix: str) -> list[list[str]] {
    p = prefix.strip().lower();
    pool: list[str] = [];
    seen: dict[str, bool] = {};
    prefs: dict[str, any] = {};
    try {
        prefs = dict(model_preferences());
    } except Exception {
        prefs = {};
    }
    for prov in PROVIDER_ROUTES {
        if not route_available(str(prov)) {
            continue;
        }
        models = catalog_models(str(prov));
        for m in models {
            mid = routed_model_id(str(prov), str(m));
            if mid not in seen {
                seen[mid] = True;
                pool.append(mid);
            }
        }
        last = str(prefs.get(str(prov), "") or "");
        if last and last not in seen {
            seen[last] = True;
            pool.append(last);
        }
    }
    active = get_model();
    if active and active not in seen {
        pool.insert(0, active);
        seen[active] = True;
    }
    filtered: list[str] = [];
    for idx in fuzzy_rank(p, pool, 40) {
        filtered.append(str(pool[idx]));
    }
    out: list[list[str]] = [];
    for mid in filtered {
        prov = provider_for(mid);
        desc = "";
        route: any = PROVIDER_ROUTES.get(prov);
        if isinstance(route, dict) {
            desc = str(route.get("description", "") or "");
        }
        if prov == "openai" {
            desc = account_model_label(mid);
        }
        out.append(["/model " + mid, desc]);
    }
    return out;
}

impl _skill_completion_candidates(prefix: str) -> list[list[str]] {
    rows: list[str] = [];
    descs: dict[str, str] = {};
    for skill in cached_skills() {
        name = str(skill.get("name", ""));
        if not name {
            continue;
        }
        label = "/skill:" + name;
        rows.append(label);
        descs[label] = str(skill.get("description", ""));
    }
    out: list[list[str]] = [];
    for idx in fuzzy_rank(prefix.strip(), rows, 40) {
        label = str(rows[idx]);
        out.append([label, descs.get(label, "")]);
    }
    return out;
}

impl _slash_command_candidates(prefix: str) -> list[list[str]] {
    rows: list[str] = [];
    descs: dict[str, str] = {};
    for name in SLASH_BUILTINS {
        label = "/" + str(name);
        rows.append(label);
        descs[label] = str(SLASH_BUILTINS[name]);
    }
    for skill in cached_skills() {
        sname = str(skill.get("name", ""));
        if not sname {
            continue;
        }
        label = "/skill:" + sname;
        rows.append(label);
        descs[label] = str(skill.get("description", ""));
    }
    out: list[list[str]] = [];
    for idx in fuzzy_rank(prefix.strip(), rows, 40) {
        label = str(rows[idx]);
        desc = descs.get(label, "");
        if len(desc) > 60 {
            desc = desc[:57] + "…";
        }
        out.append([label, desc]);
    }
    return out;
}

impl _popup_suppressed(raw: str, dismissed: str) -> bool {
    return raw == dismissed;
}

impl _slash_popup_state(app: LiveShell) -> list[list[str]] | None {
    if _picker_state(app) is not None or _ui_modal_state(app) is not None {
        return None;
    }
    raw = app.shell.prompt.draft;
    if _popup_suppressed(raw, app.slash_dismissed) {
        return None;
    }
    trimmed_start = raw.lstrip();
    if not trimmed_start.startswith("/") {
        return None;
    }
    if trimmed_start.startswith("/model") {
        rest = trimmed_start[len("/model"):];
        if rest == "" or rest[0] == " " {
            cands = _model_completion_candidates(rest.strip());
            if cands {
                return cands;
            }
            return None;
        }
    }
    if trimmed_start.startswith("/skill:") {
        body = trimmed_start[len("/skill:"):];
        if " " in body {
            return None;
        }
        cands = _skill_completion_candidates(body);
        if cands {
            return cands;
        }
        return None;
    }
    if " " in trimmed_start {
        return None;
    }
    cands = _slash_command_candidates(trimmed_start);
    if cands {
        return cands;
    }
    return None;
}

impl _slash_popup_pick(matches: list[list[str]], draft: str, sel: int) -> tuple[str, bool] {
    count = len(matches);
    idx = int(sel);
    if idx >= count {
        idx = count - 1;
    }
    if idx < 0 {
        idx = 0;
    }
    chosen = str(matches[idx][0]);
    return (chosen, chosen == draft.strip());
}

impl _slash_popup_rows(app: LiveShell, matches: list[list[str]]) -> list[str] {
    max_w = max(10, app.columns - 2);
    sel = int(app.slash_sel);
    if sel >= len(matches) {
        sel = len(matches) - 1;
    }
    if sel < 0 {
        sel = 0;
    }
    labels: list[str] = [];
    for m in matches {
        label = str(m[0]);
        desc = str(m[1]);
        if desc {
            label += " — " + desc;
        }
        labels.append(truncate_text(label, max_w - 2, ellipsis="…"));
    }
    max_rows: int = min(8, max(3, int(app.rows) // 3));
    view: tuple[list[str], int] = window_view(labels, sel, max_rows);
    out: list[str] = [];
    for row in view[0] {
        out.append(truncate_text(str(row), max_w, ellipsis="…"));
    }
    return out;
}

impl _transcript_lines(app: LiveShell) -> list[str] {
    proj = app.proj;
    app.visible_roles = [];
    if not proj.messages {
        app.visible_messages = {};
        app.message_ends = [];
        return _welcome_lines(app);
    }
    width = proj.viewport_width;
    height = proj.viewport_height;
    ends = app.message_ends;
    if not ends {
        total = 0;
        for message in proj.messages {
            total += measure_message_height(proj, message, width);
            ends.append(total);
        }
    }
    if proj.view.follow_tail {
        proj.view.scroll_offset = max(0, ends[len(ends) - 1] - height);
    }
    start = max(0, proj.view.scroll_offset);
    end = start + height;
    lines: list[str] = [];
    cache: dict[str, list[str]] = {};
    lo = 0;
    hi = len(ends);
    while lo < hi {
        mid = (lo + hi) // 2;
        if ends[mid] <= start {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    pos = ends[lo - 1] if lo > 0 else 0;
    for idx in range(lo, len(ends)) {
        if pos >= end {
            break;
        }
        msg = proj.messages[idx];
        next_pos = ends[idx];
        if next_pos > start {
            key = measure_cache_key(msg.message_id, width, msg.content_rev, msg.style_rev);
            wrapped = app.visible_messages.get(key);
            if wrapped is None {
                wrapped = _message_lines(msg, width);
            }
            cache[key] = wrapped;
            if not lines {
                proj.anchor_message_id = msg.message_id;
                proj.anchor_line_offset = max(0, start - pos);
            }
            for i in range(max(0, start - pos), min(len(wrapped), end - pos)) {
                lines.append(wrapped[i]);
                app.visible_roles.append(msg.role);
            }
        }
        pos = next_pos;
    }
    app.visible_messages = cache;
    return lines or _welcome_lines(app);
}

impl _paint(app: LiveShell) {
    app.overlay_width = 0;
    lines = _transcript_lines(app);
    header_lines = _header_lines(app);
    prompt_lines = _prompt_lines(app);
    popup: list[list[str]] | None = _slash_popup_state(app);
    mention: any = None;
    if popup is None {
        mention = _mention_popup_state(app);
    }
    popup_rows: list[str] = [];
    if _picker_state(app) is not None {
        popup_rows = _picker_popup_rows(app);
    } elif _ui_modal_state(app) is not None
        and str(_ui_modal_state(app).get("method", "")) == "select"
    {
        popup_rows = _ui_select_popup_rows(app);
    } elif popup is not None {
        popup_rows = _slash_popup_rows(app, popup);
    } elif mention is not None {
        popup_rows = _mention_popup_rows(app, mention);
    }
    set_node_contract(
        app.renderer,
        app.shell.prompt,
        LayoutSpec(width=fill_axis(), height=fixed_axis(len(prompt_lines) + len(popup_rows))),
    );
    overlay: list[str] | None = None;
    if _ui_modal_state(app) is not None and str(_ui_modal_state(app).get("method", "")) != "select"
    {
        overlay = _ui_modal_lines(app);
    }
    win_lines: list[str] | None = None;
    if overlay is None
        and _picker_state(app) is None
        and not (
            _ui_modal_state(app) is not None
            and str(_ui_modal_state(app).get("method", "")) == "select"
        )
    {
        win_lines = _window_paint_lines(app);
        if win_lines is not None {
            _paint_overlay(app, win_lines, len(win_lines[0]));
        }
    }
    if overlay is not None {
        _paint_overlay(app, overlay, display_width(overlay[0]));
    }

    set_line_paints(node_id(app.shell.header), header_paints(header_lines));
    if app.proj.messages {
        set_line_paints(node_id(app.shell.transcript), transcript_paints(lines, app.visible_roles));
    } else {
        set_line_paints(node_id(app.shell.transcript), welcome_paints(lines));
    }
    set_line_paints(node_id(app.shell.prompt), prompt_paints(popup_rows, prompt_lines));
    set_node_content(app.renderer, app.shell.header, header_lines);
    set_node_content(app.renderer, app.shell.transcript, lines);
    set_node_content(app.renderer, app.shell.prompt, popup_rows + prompt_lines);
    mark_semantic_dirty(app.renderer, app.shell.header);
    mark_semantic_dirty(app.renderer, app.shell.transcript);
    mark_semantic_dirty(app.renderer, app.shell.prompt);
    mark_layout_dirty(app.renderer, app.shell.screen);
    prefix_w = display_width("› ");
    draft_w = display_width(app.shell.prompt.draft);
    cursor_col = prefix_w + draft_w;
    max_col = app.columns - 1;
    if cursor_col > max_col {
        cursor_col = max_col;
    }
    request_cursor(
        app.renderer, app.shell.prompt, row_offset=1 + len(popup_rows), col_offset=cursor_col
    );
}

impl _styled_row(line: str, paints: list[LinePaint] | None, index: int) -> str {
    if paints is None {
        return line;
    }
    paint = paint_at(paints, index);
    if paint is None {
        return line;
    }
    out = "";
    for span in paint_line_spans(paint, line) {
        attrs = span.attrs;
        if attrs is None {
            out += span.text;
        } else {
            out += sgr_for(attrs) + span.text + sgr_reset();
        }
    }
    return out;
}

impl _shell_rows(app: LiveShell) -> list[str] {
    rows: list[str] = ["" for i in range(app.rows)];
    state = app.renderer.layout;
    prompt = node_id(app.shell.prompt);
    transcript = node_id(app.shell.transcript);
    prompt_y = app.rows - len(state.content[prompt].lines);
    if prompt_y < 2 {
        return [];
    }
    for nid in [node_id(app.shell.header), transcript, prompt] {
        lines = state.content[nid].lines;
        start = 0;
        count = len(lines);
        if nid == prompt {
            start = prompt_y;
        } elif nid == transcript {
            start = 2;
            count = min(count, prompt_y - start);
        }
        paints = line_paints(nid);
        for i in range(count) {
            line = lines[i];
            if not line.isprintable() or display_width(line) > app.columns {
                return [];
            }
            rows[start + i] = _styled_row(line, paints, i);
        }
    }
    ov = app.shell.approval;
    if ov is not None {
        width = app.overlay_width;
        if width <= 0 or width > app.columns {
            return [];
        }
        oid = node_id(ov);
        panel = state.content[oid].lines;
        top = (app.rows - len(panel)) // 2;
        left = (app.columns - width) // 2;
        if top < 0 {
            return [];
        }
        styles = line_paints(oid);
        for i in range(len(panel)) {
            text = panel[i];
            if not text.isprintable() or display_width(text) != width {
                return [];
            }
            y = top + i;
            rows[y] += f"\x1b[{y + 1};{left + 1}H" + _styled_row(text, styles, i);
        }
    }
    return rows;
}

impl _patch_rows(app: LiveShell, rows: list[str]) {
    r = app.renderer;
    parts: list[str] = [sgr_reset()];
    for y in range(app.rows) {
        if not app.painted_rows or rows[y] != app.painted_rows[y] {
            parts.append(f"\x1b[{y + 1};1H\x1b[2K" + rows[y]);
        }
    }
    col = r.cursor_col_offset;
    parts.append(f"\x1b[{app.rows};{col + 1}H");
    if not app.term.cursor_visible {
        app.term.show_cursor();
    }
    synchronized_write(app.term, "".join(parts));
    r.previous = None;
    r.last_cursor_row = app.rows - 1;
    r.last_cursor_col = col;
    r.last_cursor_visible = True;
    app.painted_rows = rows;
}

impl _render(app: LiveShell) {
    if not app.dirty {
        return;
    }
    _paint(app);
    sized = app.columns == app.term.columns and app.rows == app.term.rows;
    rows: list[str] = _shell_rows(app) if sized else [];
    if rows {
        _patch_rows(app, rows);
    } else {
        render_frame(app.renderer, app.shell.screen, app.term);
        app.painted_rows = rows;
    }
    app.dirty = False;
}
