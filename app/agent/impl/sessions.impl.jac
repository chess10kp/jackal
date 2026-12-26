impl session_tree_command(
    cwd: str, sid: str, command: str, history: list[dict[str, any]]
) -> dict[str, any] {
    if not is_valid_session_id(sid) {
        return {"message": "No valid session to operate on."};
    }
    parts: list[str] = str(command).strip().split(None, 1);
    head: str = parts[0] if parts else "";
    arg: str = parts[1].strip() if len(parts) > 1 else "";
    if head not in ("/tree", "/branch", "/fork", "/clone", "/label") {
        return {"message": _TREE_USAGE};
    }
    if head == "/clone" and arg {
        return {"message": "Usage: /clone"};
    }
    try {
        entries: list[dict[str, any]] = sync_session_entries(cwd, sid, history);
        ctx: _TreeContext = _TreeContext(cwd, sid, history, entries, live_leaf_id());
        if head == "/branch" {
            return ctx.branch(arg);
        }
        if head == "/label" {
            return ctx.label(arg);
        }
        if head == "/clone" {
            return ctx.clone();
        }
        return ctx.navigate(arg, head == "/fork");
    } except ValueError as exc {
        return {"message": "Session update failed: " + str(exc)};
    }
}

impl _row_by_id(entries: list[dict[str, any]]) -> dict[str, dict[str, any]] {
    by_id: dict[str, dict[str, any]] = {};
    for row in entries {
        ident: str = entry_id_of(row);
        if ident {
            by_id[ident] = row;
        }
    }
    return by_id;
}

impl _children_of(entries: list[dict[str, any]]) -> dict[str, list[str]] {
    by_id: dict[str, dict[str, any]] = _row_by_id(entries);
    children: dict[str, list[str]] = {"": []};
    for row in entries {
        ident: str = entry_id_of(row);
        if not ident {
            continue;
        }
        parent: any = row.get("parentId");
        key: str = parent if isinstance(parent, str) and parent in by_id else "";
        children.setdefault(key, []).append(ident);
    }
    return children;
}

impl _text_of(content: any) -> str {
    if isinstance(content, str) {
        return content;
    }
    if not isinstance(content, list) {
        return "";
    }
    texts: list[str] = [];
    for part in content {
        if isinstance(part, dict) and isinstance(part.get("text"), str) {
            texts.append(part["text"]);
        } elif isinstance(part, str) {
            texts.append(part);
        }
    }
    return "\n".join(texts);
}

impl _preview(row: dict[str, any]) -> str {
    kind: str = str(row.get("type", ""));
    text: str = "";
    if kind == "message" {
        body: any = row.get("message");
        msg: dict[str, any] = body if isinstance(body, dict) else {};
        role: str = str(msg.get("role", ""));
        text = role + ": " + _text_of(msg.get("content"));
        calls: any = msg.get("tool_calls");
        if role == "assistant" and isinstance(calls, list) and calls {
            names: list[str] = [];
            for call in calls {
                if not isinstance(call, dict) {
                    continue;
                }
                fn: any = call.get("function");
                names.append(str(fn.get("name", "?")) if isinstance(fn, dict) else str(call.get("name", "?")));
            }
            text = text + " [tools: " + ", ".join(names) + "]";
        }
    } elif kind == "compaction" or kind == "branch_summary" {
        text = kind + ": " + str(row.get("summary", ""));
    } else {
        text = kind + ": " + _text_of(row.get("content"));
    }
    flat: str = " ".join(text.split());
    if len(flat) > _PREVIEW_MAX {
        return flat[:_PREVIEW_MAX - 3] + "...";
    }
    return flat;
}

impl _restored(
    history: list[dict[str, any]], entries: list[dict[str, any]], leaf_id: str
) -> list[dict[str, any]] {
    out: list[dict[str, any]] = [];
    for msg in history {
        if not isinstance(msg, dict) or str(msg.get("role", "")) != "system" {
            break;
        }
        out.append(dict(msg));
    }
    for restored in branch_context(entries, leaf_id)["messages"] {
        out.append(dict(restored));
    }
    return out;
}

impl resolve_entry_ref(entries: list[dict[str, any]], ref: str) -> dict[str, str] {
    token: str = str(ref).strip();
    if not token {
        return {"id": "", "error": "Missing entry reference."};
    }
    by_id: dict[str, dict[str, any]] = _row_by_id(entries);
    if token in by_id {
        return {"id": token, "error": ""};
    }
    labels: dict[str, str] = labels_map(entries);
    named: list[str] = [target for target in labels if labels[target] == token and target in by_id];
    if len(named) == 1 {
        return {"id": named[0], "error": ""};
    }
    shown: str = token[:64];
    if len(named) > 1 {
        return {"id": "", "error": "Label '" + shown + "' is ambiguous."};
    }
    lowered: str = token.lower();
    if re.match(_ENTRY_PREFIX_PATTERN, lowered) is not None {
        hits: list[str] = [ident for ident in by_id if ident.startswith(lowered)];
        if len(hits) == 1 {
            return {"id": hits[0], "error": ""};
        }
        if len(hits) > 1 {
            return {"id": "", "error": "Entry prefix '" + shown + "' is ambiguous."};
        }
    }
    return {"id": "", "error": "Unknown entry '" + shown + "'."};
}

impl tool_group_error(entries: list[dict[str, any]], leaf_id: str) -> str {
    pending: list[str] = [];
    for row in branch_context(entries, leaf_id)["rows"] {
        if str(row.get("type", "")) != "message" {
            pending = [];
            continue;
        }
        body: any = row.get("message");
        msg: dict[str, any] = body if isinstance(body, dict) else {};
        role: str = str(msg.get("role", ""));
        calls: any = msg.get("tool_calls");
        if role == "assistant" and isinstance(calls, list) and calls {
            pending = [str(call.get("id", "")) for call in calls if isinstance(call, dict)];
        } elif role == "tool" {
            call_id: str = str(msg.get("tool_call_id", ""));
            if call_id in pending {
                pending.remove(call_id);
            }
        } else {
            pending = [];
        }
    }
    if pending {
        return "Entry splits a tool call group (" + str(len(pending)) + " tool result(s) missing); choose the last tool result or a later entry.";
    }
    return "";
}

impl _navigate_target(entries: list[dict[str, any]], target_id: str) -> dict[str, str] {
    row: dict[str, any] | None = _row_by_id(entries).get(target_id);
    if row is None {
        return {"leaf": "", "editor": "", "error": "Unknown entry '" + target_id + "'."};
    }
    target: dict[str, any] = row;
    if not is_context_entry(target) {
        return {"leaf": "", "editor": "", "error": "Entry " + target_id + " is not a conversation entry."};
    }
    leaf: str = target_id;
    editor: str = "";
    body: any = target.get("message");
    if str(target.get("type", "")) == "message" and isinstance(body, dict) and str(body.get("role", "")) == "user" {
        parent: any = target.get("parentId");
        leaf = parent if isinstance(parent, str) else "";
        editor = _text_of(body.get("content"));
    }
    return {"leaf": leaf, "editor": editor, "error": tool_group_error(entries, leaf)};
}

impl render_session_tree(entries: list[dict[str, any]], leaf_id: str) -> str {
    by_id: dict[str, dict[str, any]] = _row_by_id(entries);
    children: dict[str, list[str]] = _children_of(entries);
    active: set[str] = set();
    current: str = "";
    for row in (branch_entries(entries, leaf_id) if leaf_id else []) {
        active.add(entry_id_of(row));
        if is_context_entry(row) {
            current = entry_id_of(row);
        }
    }
    labels: dict[str, str] = labels_map(entries);
    lines: list[str] = [];
    stack: list[tuple[str, int]] = [];
    roots: list[str] = list(children[""]);
    roots.reverse();
    for first in roots {
        stack.append((first, 0));
    }
    while stack {
        (ident, depth) = stack.pop();
        row: dict[str, any] = by_id[ident];
        kids: list[str] = list(children.get(ident, []));
        shown_depth: int = depth;
        if is_context_entry(row) {
            line: str = "  " * depth + ("* " if ident in active else "  ") + ident + " " + _preview(row);
            if labels.get(ident) {
                line = line + " [" + labels[ident] + "]";
            }
            if ident == current {
                line = line + " <- current";
            }
            lines.append(line);
            if len(kids) > 1 {
                shown_depth = depth + 1;
            }
        }
        kids.reverse();
        for kid in kids {
            stack.append((kid, shown_depth));
        }
    }
    if not lines {
        return "No entries in this session yet.";
    }
    head: str = "Session tree (* = active branch). /tree <id|label> moves there; a user entry is reopened in the editor.";
    if not current {
        head = head + "\nCurrent position: start of session (empty context).";
    }
    return head + "\n" + "\n".join(lines);
}

impl branch_tips(entries: list[dict[str, any]]) -> list[str] {
    children: dict[str, list[str]] = _children_of(entries);
    tips: list[str] = [];
    for row in entries {
        ident: str = entry_id_of(row);
        if ident and not children.get(ident) {
            tips.append(ident);
        }
    }
    return tips;
}

impl _TreeContext.move(leaf_id: str, message: str, editor: str = "") -> dict[str, any] {
    commit_session_tree(self.cwd, self.sid, self.entries, leaf_id);
    out: dict[str, any] = {
        "message": message,
        "session_id": self.sid,
        "history": _restored(self.history, self.entries, leaf_id),
    };
    if editor {
        out["editor"] = editor;
    }
    return out;
}

impl _TreeContext.navigate(arg: str, fork_session: bool) -> dict[str, any] {
    entries: list[dict[str, any]] = self.entries;
    if not arg {
        if not fork_session {
            return {"message": render_session_tree(entries, self.leaf)};
        }
        if not self.leaf {
            return {"message": "Nothing to fork yet."};
        }
        error: str = tool_group_error(entries, self.leaf);
        if error {
            return {"message": error};
        }
        return self.fork(self.leaf, "");
    }
    found: dict[str, str] = resolve_entry_ref(entries, arg);
    if found["error"] {
        return {"message": found["error"]};
    }
    nav: dict[str, str] = _navigate_target(entries, found["id"]);
    if nav["error"] {
        return {"message": nav["error"]};
    }
    if fork_session {
        return self.fork(nav["leaf"], nav["editor"]);
    }
    where: str = nav["leaf"] or "start of session";
    return self.move(
        nav["leaf"],
        "Moved to " + where + "; the next message starts a new branch.", nav["editor"]
    );
}

impl _TreeContext.branch(arg: str) -> dict[str, any] {
    entries: list[dict[str, any]] = self.entries;
    leaf: str = self.leaf;
    tips: list[str] = branch_tips(entries);
    if not arg {
        if not tips {
            return {"message": "No branches yet."};
        }
        labels: dict[str, str] = labels_map(entries);
        lines: list[str] = ["Branches (* = current). /branch <id|label> resumes the newest tip under that entry."];
        for tip in tips {
            path: list[dict[str, any]] = branch_entries(entries, tip);
            ids: list[str] = [entry_id_of(row) for row in path];
            rows: list[dict[str, any]] = branch_context(entries, tip)["rows"];
            last: str = _preview(rows[len(rows) - 1]) if rows else "(empty)";
            marks: list[str] = [labels[ident] for ident in ids if labels.get(ident)];
            line: str = ("* " if leaf and leaf in ids else "  ") + tip + " " + str(len(rows)) + " msgs " + last;
            if marks {
                line = line + " [" + ", ".join(marks) + "]";
            }
            lines.append(line);
        }
        return {"message": "\n".join(lines)};
    }
    found: dict[str, str] = resolve_entry_ref(entries, arg);
    if found["error"] {
        return {"message": found["error"]};
    }
    children: dict[str, list[str]] = _children_of(entries);
    under: set[str] = set();
    queue: list[str] = [found["id"]];
    while queue {
        ident: str = queue.pop();
        under.add(ident);
        queue.extend(children.get(ident, []));
    }
    chosen: str = "";
    for tip in tips {
        if tip in under {
            chosen = tip;
        }
    }
    error: str = tool_group_error(entries, chosen);
    if error {
        return {"message": error};
    }
    return self.move(chosen, "Switched to branch " + chosen + ".");
}

impl _TreeContext.fork(leaf_id: str, editor: str) -> dict[str, any] {
    entries: list[dict[str, any]] = self.entries;
    copied: list[dict[str, any]] = [];
    if leaf_id {
        copied = [dict(row) for row in branch_entries(entries, leaf_id)];
    }
    tip: str = leaf_id;
    labels: dict[str, str] = labels_map(entries);
    for idx in range(len(copied)) {
        row: dict[str, any] = copied[idx];
        label: str = labels.get(entry_id_of(row), "");
        if label {
            mark: dict[str, any] = make_label_entry(entry_id_of(row), label, tip);
            copied.append(mark);
            tip = entry_id_of(mark);
        }
    }
    name: str = session_name_of(entries);
    if name and session_name_of(copied) != name {
        info: dict[str, any] = make_session_info_entry(name, tip);
        copied.append(info);
        tip = entry_id_of(info);
    }
    return self.save_copy(copied, tip, "Forked " + self.sid + " into new session ", editor);
}

impl _TreeContext.clone -> dict[str, any] {
    if not self.entries {
        return {"message": "Nothing to clone yet."};
    }
    copied: list[dict[str, any]] = [dict(row) for row in self.entries];
    return self.save_copy(copied, self.leaf, "Cloned " + self.sid + " with all branches into new session ");
}

impl _TreeContext.save_copy(
    copied: list[dict[str, any]], tip: str, message: str, editor: str = ""
) -> dict[str, any] {
    commit_session_tree(self.cwd, self.sid, self.entries, self.leaf);
    new_sid: str = new_session_id();
    commit_session_tree(self.cwd, new_sid, copied, tip, self.sid);
    out: dict[str, any] = {
        "message": message + new_sid + ".",
        "session_id": new_sid,
        "history": _restored(self.history, copied, tip),
    };
    if editor {
        out["editor"] = editor;
    }
    return out;
}

impl _TreeContext.label(arg: str) -> dict[str, any] {
    entries: list[dict[str, any]] = self.entries;
    labels: dict[str, str] = labels_map(entries);
    by_id: dict[str, dict[str, any]] = _row_by_id(entries);
    if not arg {
        if not labels {
            return {"message": "No labels. Usage: /label <entry> <text> sets, /label <entry> clears."};
        }
        lines: list[str] = ["Labels:"];
        for target in labels {
            if target in by_id {
                lines.append("  " + labels[target] + " -> " + target + " " + _preview(by_id[target]));
            }
        }
        return {"message": "\n".join(lines)};
    }
    parts: list[str] = arg.split(None, 1);
    found: dict[str, str] = resolve_entry_ref(entries, parts[0]);
    if found["error"] {
        return {"message": found["error"]};
    }
    target_id: str = found["id"];
    if not is_context_entry(by_id[target_id]) {
        return {"message": "Entry " + target_id + " is not a conversation entry."};
    }
    text: str = " ".join(parts[1].split()) if len(parts) > 1 else "";
    current: str = labels.get(target_id, "");
    if not text and not current {
        return {"message": "Entry " + target_id + " has no label."};
    }
    if text {
        if len(text) > _LABEL_MAX {
            return {"message": "Label is longer than " + str(_LABEL_MAX) + " characters."};
        }
        if re.match(_ENTRY_PREFIX_PATTERN, text.lower()) is not None {
            return {"message": "Label must not look like an entry id."};
        }
        if text == current {
            return {"message": "Entry " + target_id + " is already labeled '" + text + "'."};
        }
        for other in labels {
            if labels[other] == text {
                return {"message": "Label '" + text + "' is already used by " + other + "."};
            }
        }
    }
    mark: dict[str, any] = make_label_entry(target_id, text, self.leaf);
    entries.append(mark);
    commit_session_tree(self.cwd, self.sid, entries, entry_id_of(mark));
    if text {
        return {"message": "Labeled " + target_id + " '" + text + "'."};
    }
    return {"message": "Cleared label on " + target_id + "."};
}
