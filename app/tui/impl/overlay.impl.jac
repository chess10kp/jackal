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
    lines = visible_lines(app.proj);
    if lines {
        return lines;
    }
    return _welcome_lines(app);
}

impl _paint(app: LiveShell) {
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
        _paint_overlay(app, overlay);
    }

    set_line_paints(node_id(app.shell.header), header_paints(header_lines));
    tr_roles: list[str] = [];
    try {
        tr_roles = visible_line_roles(app.proj);
    } except Exception {
        tr_roles = [];
    }
    if app.proj.messages {
        set_line_paints(node_id(app.shell.transcript), transcript_paints(lines, tr_roles));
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

impl _same_row(a: list[TextSpan], b: list[TextSpan]) -> bool {
    if len(a) != len(b) {
        return False;
    }
    for i in range(len(a)) {
        if a[i].text != b[i].text {
            return False;
        }
        left = a[i].attrs;
        right = b[i].attrs;
        if left is None or right is None {
            if left is not right {
                return False;
            }
        } elif not attrs_eq(left, right) {
            return False;
        }
    }
    return True;
}

impl _shell_rows(app: LiveShell) -> list[list[TextSpan]] {
    rows: list[list[TextSpan]] = [[] for i in range(app.rows)];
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
        if nid == prompt {
            start = prompt_y;
        } elif nid == transcript {
            start = 2;
            if len(lines) > prompt_y - start {
                return [];
            }
        }
        paints = line_paints(nid);
        for i in range(len(lines)) {
            line = lines[i];
            if "\n" in line or "\r" in line or display_width(line) > app.columns {
                return [];
            }
            paint: LinePaint | None = None;
            if paints is not None {
                paint = paint_at(paints, i);
            }
            if paint is None {
                rows[start + i] = [TextSpan(text=line)];
            } else {
                rows[start + i] = paint_line_spans(paint, line);
            }
        }
    }
    return rows;
}

impl _patch_rows(app: LiveShell, previous: CellBuffer, rows: list[list[TextSpan]]) {
    r = app.renderer;
    buf = CellBuffer(columns=app.columns, rows=app.rows, cells=list(previous.cells));
    patches: list[Rect] = [];
    for y in range(app.rows) {
        if not _same_row(rows[y], app.painted_rows[y]) {
            buf.cells[y] = create_buffer(app.columns, 1).cells[0];
            buffer_blit_spans(buf, y, 0, rows[y], app.columns);
            patches.append(Rect(x=0, y=y, width=app.columns, height=1));
        }
    }
    ansi = "";
    if patches {
        ansi = diff_buffers_ansi(previous, buf, patches).text;
    }
    row = app.rows - 1;
    col = r.cursor_col_offset;
    synchronized_write(app.term, ansi + f"\x1b[{row + 1};{col + 1}H");
    r.previous = buf;
    r.last_cursor_row = row;
    r.last_cursor_col = col;
    app.painted_rows = rows;
}

impl _render(app: LiveShell) {
    if not app.dirty {
        return;
    }
    _paint(app);
    previous = app.renderer.previous;
    flat = app.shell.approval is None and app.columns == app.term.columns and app.rows == app.term.rows;
    rows: list[list[TextSpan]] = _shell_rows(app) if flat else [];
    if rows and previous is not None and app.painted_rows and app.term.cursor_visible
        and previous.columns == app.columns and previous.rows == app.rows
    {
        _patch_rows(app, previous, rows);
    } else {
        render_frame(app.renderer, app.shell.screen, app.term);
        app.painted_rows = rows;
    }
    app.dirty = False;
}
