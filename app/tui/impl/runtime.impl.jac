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
    app.painted_rows = [];
    app.message_ends = [];
    _install_layout(app);
    app.proj.viewport_width = max(12, columns - 2);
    app.proj.viewport_height = max(4, rows - 4);
    app.dirty = True;
}

impl _begin_assistant_reply(app: LiveShell, user_text: str, model_text: str = "") {
    payload = model_text or user_text;
    session = admit_turn();
    _push_turn(app, "user", user_text);
    app.phase = "streaming";
    app.turn_started = time.time();
    app.stream_parts.clear();
    app.painted_parts = 0;
    app.next_stream_paint = 0.0;
    app.turn_outcome = "";
    app.turn_shown = False;
    app.next_spin = time.monotonic() + 0.08;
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
            answer = run_turn(payload, collector, session=session);
            q.put(("__done__", {"answer": str(answer)}));
        } except Exception as e {
            try {
                q.put(("error", {"message": str(e)}));
            } except Exception {}
            q.put(("__done__", {"answer": ""}));
        }
    }

    app.worker = start_session_thread(worker_main, (), "jackal-turn");
}

impl _seal_segment(app: LiveShell, marker: str = "") {
    text = "".join(app.stream_parts).rstrip();
    if app.stream_msg_id {
        if text.strip() {
            body = text + ("\n" + marker if marker else "");
            _finish_turn(app, app.stream_msg_id, "assistant", body);
            app.turn_shown = True;
        } else {
            app.messages = [m for m in app.messages if m.message_id != app.stream_msg_id];
            _commit_messages(app);
        }
    }
    app.stream_parts.clear();
    app.painted_parts = 0;
    app.stream_msg_id = "";
}

impl _finish_stream(app: LiveShell, final_body: str) {
    if app.turn_outcome {
        _seal_segment(app, "[" + app.turn_outcome + "]");
    } elif app.stream_parts {
        _seal_segment(app);
    } else {
        _seal_segment(app);
        answer = final_body.strip();
        if answer {
            _push_turn(app, "assistant", final_body.rstrip());
        } elif not app.turn_shown {
            _push_turn(app, "assistant", "(no response)");
        }
    }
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
    now = time.monotonic();
    if now >= app.next_spin {
        app.spin_i += 1;
        app.next_spin = now + 0.08;
        app.dirty = True;
    }
    deadline = now + 0.005;
    drained = False;
    while not drained or time.monotonic() < deadline {
        try {
            item: any = app.evq.get_nowait();
        } except queue.Empty {
            break;
        }
        kind = str(item[0]);
        data: any = item[1];
        drained = True;
        if kind == "chunk" {
            if not app.stream_msg_id {
                app.stream_msg_id = _push_turn(app, "assistant", "");
            }
            app.stream_parts.append(str(data.get("content", "")));
        } elif kind == "tool_call" {
            _seal_segment(app);
            args: any = data.get("args", {});
            summary = format_tool_call(
                str(data.get("tool", "")), args if isinstance(args, dict) else {}
            );
            app.tool_msg_id = _push_turn(app, "tool", summary);
        } elif kind == "tool_result" {
            _seal_segment(app);
            _push_turn(
                app, "tool", format_tool_result(tool_result_preview(str(data.get("result", ""))))
            );
        } elif kind == "retry" {
            app.stream_parts.clear();
            _seal_segment(app);
            note = "retry "
                + str(data.get("attempt", "?"))
                + "/"
                + str(data.get("max_retries", "?"));
            _push_turn(
                app, "tool", note + "\n        " + str(data.get("message", ""))[:120]
            );
        } elif kind == "steering" {
            if app.queued_steer > 0 {
                app.queued_steer -= 1;
            }
            _seal_segment(app);
            _push_turn(app, "user", str(data.get("text", "")));
        } elif kind == "cancelled" {
            _clear_queued_inputs(app);
            if not app.turn_outcome {
                app.turn_outcome = "cancelled";
                had_text = bool(app.stream_parts);
                _seal_segment(app, "[cancelled]");
                if not had_text {
                    _push_turn(app, "tool", "cancelled");
                }
            }
        } elif kind == "loop_limit" {
            app.turn_outcome = "failed";
            _clear_queued_inputs(app);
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
            if not app.turn_outcome {
                app.turn_outcome = "failed";
            }
            _seal_segment(app, "[failed]");
            _push_turn(app, "assistant", "ERROR: " + msg[:400]);
            _clear_queued_inputs(app);
        } elif kind == "__done__" {
            outcome = app.turn_outcome;
            _finish_stream(app, str(data.get("answer", "")));
            if not outcome {
                _start_next_queued(app);
            }
            return;
        }
    }
    if len(app.stream_parts) > app.painted_parts and now >= app.next_stream_paint {
        _rewrite_turn(app, app.stream_msg_id, "assistant", "".join(app.stream_parts));
        app.painted_parts = len(app.stream_parts);
        app.next_stream_paint = now + 1.0 / 30.0;
        app.dirty = True;
    }
}

impl _interrupt_turn(app: LiveShell) {
    if app.phase == "streaming" {
        cancel_active_turn();
        _clear_queued_inputs(app);
        app.dirty = True;
        return;
    }
    app.running = False;
}

impl _queue_turn_input(app: LiveShell, text: str, follow_up: bool) {
    enqueue_turn_input(text, follow_up);
    if follow_up {
        app.queued_follow += 1;
    } else {
        app.queued_steer += 1;
    }
    _push_turn(app, "tool", ("queued follow-up  " if follow_up else "queued steer  ") + text[:100]);
    app.dirty = True;
}

impl _clear_queued_inputs(app: LiveShell) {
    pending = app.queued_steer + app.queued_follow;
    clear_turn_inputs();
    app.queued_steer = 0;
    app.queued_follow = 0;
    if pending > 0 {
        _push_turn(app, "tool", "dropped " + str(pending) + " queued message" + ("" if pending == 1 else "s"));
        app.dirty = True;
    }
}

impl _start_next_queued(app: LiveShell) -> bool {
    text = take_next_input();
    if not text {
        app.queued_steer = 0;
        app.queued_follow = 0;
        return False;
    }
    if app.queued_steer > 0 {
        app.queued_steer -= 1;
    } elif app.queued_follow > 0 {
        app.queued_follow -= 1;
    }
    _begin_assistant_reply(app, text);
    return True;
}

impl _tick_jobs(app: LiveShell) {
    for (kind, job_id, text) in take_job_events() {
        if kind == "reply" {
            _push_turn(app, "tool", "job " + job_id + " → you  " + text[:300]);
        } elif kind == "message" {
            _push_turn(app, "tool", "message  " + text[:200]);
        } elif kind == "finished" {
            _push_turn(app, "tool", "job " + job_id + " " + text);
        }
        app.dirty = True;
    }
    chip = jobs_chip();
    if chip != app.jobs_chip {
        app.jobs_chip = chip;
        app.dirty = True;
    }
    if app.phase == "ready" and has_parent_messages() {
        text = take_parent_messages();
        if text {
            _begin_assistant_reply(app, text);
        }
    }
}
