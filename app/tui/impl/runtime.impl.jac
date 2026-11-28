impl _apply_resize(app: LiveShell, columns: int, rows: int) {
    if columns < 40 {
        columns = 40;
    }
    if rows < 12 {
        rows = 12;
    }
    if columns == app.columns and rows == app.rows {
        return;
    }
    app.columns = columns;
    app.rows = rows;
    shell_resize(app.session, app.shell, columns, rows);
    app.renderer = create_renderer(columns, rows);
    _install_layout(app);
    app.proj.viewport_width = max(12, columns - 2);
    app.proj.viewport_height = max(4, rows - 4);
    app.dirty = True;
}

impl _begin_assistant_reply(app: LiveShell, user_text: str, model_text: str = "") {
    payload = model_text or user_text;
    _push_turn(app, "user", user_text);
    app.phase = "streaming";
    app.turn_started = time.time();
    app.stream_full = "";
    app.stream_shown = 0;
    app.stream_tick = 0;
    q = queue.Queue();
    app.evq = q;
    app.stream_msg_id = _push_turn(app, "assistant", "");
    def collector(kind: str, data: dict[str, any]) {
        try {
            q.put((str(kind), dict(data)));
        } except Exception {}
    }
    def worker_main {
        try {
            answer = run_turn(payload, collector);
            q.put(("__done__", {"answer": str(answer)}));
        } except Exception as e {
            try {
                q.put(("error", {"message": str(e)}));
            } except Exception {}
            q.put(("__done__", {"answer": ""}));
        }
    }

    app.worker = threading.Thread(target=worker_main, daemon=True);
    app.worker.start();
}

impl _finish_stream(app: LiveShell, final_body: str) {
    body = final_body or app.stream_full;
    if not body.strip() {
        body = "(no response)";
    }
    _finish_turn(app, app.stream_msg_id, "assistant", body.rstrip());
    app.phase = "ready";
    app.turn_started = 0.0;
    app.worker = None;
    app.evq = None;
    app.dirty = True;
}

impl _tick_stream(app: LiveShell) {
    if app.phase != "streaming" or app.evq is None {
        return;
    }
    app.spin_i += 1;
    drained = False;
    chunks_pending: bool = False;
    while True {
        try {
            item: any = app.evq.get_nowait();
        } except queue.Empty {
            break;
        }
        kind = str(item[0]);
        data: any = item[1];
        drained = True;
        if kind == "chunk" {
            app.stream_full = app.stream_full + str(data.get("content", ""));
            chunks_pending = True;
        } elif kind == "tool_call" {
            args: any = data.get("args", {});
            summary = format_tool_call(
                str(data.get("tool", "")), args if isinstance(args, dict) else {}
            );
            app.tool_msg_id = _push_turn(app, "tool", summary);
            _rewrite_turn(app, app.tool_msg_id, "tool", summary);
        } elif kind == "tool_result" {
            _push_turn(
                app, "tool", format_tool_result(tool_result_preview(str(data.get("result", ""))))
            );
        } elif kind == "retry" {
            note = "retry "
                + str(data.get("attempt", "?"))
                + "/"
                + str(data.get("max_retries", "?"));
            _push_turn(
                app, "tool", "retry  " + note + "\n        " + str(data.get("message", ""))[:120]
            );
        } elif kind == "cancelled" {
            app.stream_full = app.stream_full + "\n[cancelled]";
            _finish_stream(app, app.stream_full);
            return;
        } elif kind == "loop_limit" {
            _push_turn(app, "tool", "stop  iteration limit reached");
        } elif kind == "extensions" {
            label = str(data.get("label", ""));
            if label {
                _push_turn(app, "tool", "ext  " + label);
            }
            notes_raw: any = data.get("notes", []);
            notes_list: list[any] = notes_raw if isinstance(notes_raw, list) else [];
            for note in notes_list {
                note_text = str(note);
                if note_text {
                    _push_turn(app, "tool", "note  " + note_text);
                }
            }
        } elif kind == "entry" {
            _push_turn(
                app,
                "tool",
                "log  "
                    + str(data.get("type", "entry"))
                    + "  "
                    + str(data.get("content", ""))[:100],
            );
        } elif kind == "error" {
            msg = str(data.get("message", "unknown error"));
            _rewrite_turn(app, app.stream_msg_id, "assistant", "ERROR: " + msg[:400]);
            _finish_stream(app, "ERROR: " + msg[:400]);
            return;
        } elif kind == "__done__" {
            _finish_stream(app, str(data.get("answer", "")));
            return;
        }
    }
    if chunks_pending {
        _rewrite_turn(app, app.stream_msg_id, "assistant", app.stream_full);
    }
    if drained {
        app.dirty = True;
    }
}

impl _interrupt_turn(app: LiveShell) {
    if app.phase == "streaming" {
        cancel_active_turn();
        app.dirty = True;
        return;
    }
    app.running = False;
}
