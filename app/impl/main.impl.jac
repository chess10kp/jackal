impl _approve_tool(name: str, args: dict[str, any]) -> bool {
    try {
        return input("Allow " + json.dumps(name) + " " + json.dumps(args) + " once? [y/N] ").strip().lower() == "y";
    } except EOFError {
        return False;
    }
}

impl print_banner {
    print("jackal - all-Jac agent harness");
    skills: list[str] = skill_names();
    print(f"model: {_session.get_model()}   cwd: {os.getcwd()}   skills: {len(skills)}");
    print("/help for commands, /exit to quit");
}

impl print_help {
    print(
        "commands:\n"
            "  /help          this help\n"
            "  /model NAME    switch model (e.g. openrouter/anthropic/claude-sonnet-5)\n"
            "  /clear         clear conversation history\n"
            "  /abort         cancel the active turn (streaming or tool)\n"
            "  /sessions      list saved sessions\n"
            "  /resume [ID]   load a session transcript (default: latest)\n"
            "  /tree [ENTRY]  show the session tree or continue from an entry\n"
            "  /branch [ID]   branch from an entry\n"
            "  /fork [ENTRY]  copy a branch to a new session\n"
            "  /clone         duplicate the session\n"
            "  /label         label a session entry\n"
            "  /jobs [ID]     show background jobs or one job's progress\n"
            "  /send ID TEXT  message a running agent\n"
            "  /cancel ID     cancel a background job\n"
            "  /settings      show or change persistent defaults\n"
            "  /permissions   show the active tool policy\n"
            "  /worktree      list, create or remove isolated Git worktrees\n"
            "  /package       install, list, update or remove extensions\n"
            "  /commit        preview or apply a selective Git commit\n"
            "  /export [PATH] write the current transcript as markdown\n"
            "  /logout PROV   remove a stored provider credential\n"
            "  /compact       summarize older history to free context\n"
            "  /reload        reload skills from disk\n"
            "  /skills        list available skills\n"
            "  /skill:NAME    run a skill (/skill:NAME args…)\n"
            "  /commands      list extension commands\n"
            "  /exit          quit",
    );
}

impl handle_command(line: str) -> str | None {
    if line in ("/exit", "/quit") {
        return None;
    }
    if line == "/help" {
        print_help();
        return "";
    }
    action = _session.session_action(line);
    if action is not None {
        if "editor" in action {
            return str(action["message"]) + "\nPrevious prompt: " + str(action["editor"]);
        }
        return str(action.get("message", ""));
    }
    if line in ("/clear", "/new") {
        _session.clear_history();
        _session.set_current_session_id("");
        return "history cleared";
    }
    if line == "/skills" {
        names: list[str] = skill_names();
        if not names {
            return "no skills found (agent/skills, ~/.jackal/skills, ~/.agents/skills, .agents/skills, .pi/skills)";
        }
        lines: list[str] = ["available skills:"];
        for name in names {
            lines.append("  /skill:" + name);
        }
        return "\n".join(lines);
    }
    if line.startswith("/skill:") {
        unknown = line[7:].split(" ", 1)[0];
        return "unknown skill: " + unknown + " (/skills for the list)";
    }
    if line == "/mcp" {
        mcp_rows: list[str] = _session.mcp_status_lines();
        if not mcp_rows {
            return "no mcp servers configured";
        }
        return "mcp servers:\n" + "\n".join(mcp_rows);
    }
    if line.startswith("/mcp ") {
        rest = line[len("/mcp"):].strip();
        hd = rest.split(None, 1);
        sub: str = str(hd[0]);
        arg: str = str(hd[1]).strip() if len(hd) > 1 else "";
        if sub == "show" {
            if not arg {
                return mcp_list_text(os.getcwd());
            }
            return mcp_show(arg, os.getcwd());
        }
        if sub == "add" {
            return mcp_add(arg, os.getcwd());
        }
        if sub == "remove" {
            if not arg {
                return "! mcp: /mcp remove needs one server NAME";
            }
            removed: str = mcp_remove(arg, os.getcwd());
            if not removed.startswith("! mcp:") {
                mcp_auth_clear(arg);
            }
            return removed;
        }
        if sub == "login" {
            no_browser: bool = False;
            name2: str = arg;
            if name2.startswith("--no-browser") {
                no_browser = True;
                name2 = name2[len("--no-browser"):].strip();
            }
            if not name2 {
                return "! mcp: /mcp login needs one server NAME";
            }
            kind: str = _mcp_kind_of(name2, os.getcwd());
            if not kind {
                return "! mcp: no server named " + name2 + " (see /mcp)";
            }
            if kind != "http" {
                return "! mcp: " + name2 + " is a stdio server; it does not use a sign-in";
            }
            url: str = _mcp_url_of(name2, os.getcwd());
            return mcp_login_blocking(name2, url, not no_browser, 300.0);
        }
        if sub == "logout" {
            if not arg {
                return "! mcp: /mcp logout needs one server NAME";
            }
            return mcp_logout(arg);
        }
        if sub == "restart" {
            if not arg {
                return _session.mcp_restart_failed();
            }
            return _session.mcp_restart(arg);
        }
        if sub == "resources" {
            if not arg {
                return _session.mcp_resources("", "");
            }
            stoks: list[str] = arg.split(None, 1);
            s_uri: str = stoks[1] if len(stoks) > 1 else "";
            return _session.mcp_resources(str(stoks[0]), s_uri);
        }
        if sub == "list" {
            return mcp_list_text(os.getcwd());
        }
        toks: list[str] = rest.split(None, 2);
        if len(toks) >= 2 {
            args_json: str = toks[2] if len(toks) >= 3 else "";
            return _session.mcp_prompt(str(toks[0]), str(toks[1]), args_json);
        }
        return (
            "usage: /mcp [show [NAME] | add ... | remove NAME | login NAME | logout NAME"
            + " | restart NAME | resources [SERVER [URI]] | SERVER PROMPT [JSON_ARGS]]\n"
            + mcp_add_usage()
        );
    }
    if line == "/reload" {
        try {
            reloaded: list[dict[str, any]] = refresh_skills();
        } except Exception as e {
            return "ERROR: reload failed: " + str(e);
        }
        return "reloaded skills: " + str(len(reloaded));
    }
    if line == "/compact" {
        return _session.compact_now();
    }
    if line == "/abort" {
        return "turn aborted" if _session.cancel_active_turn() else "no active turn";
    }
    if line == "/sessions" {
        rows = list_sessions(os.getcwd());
        if not rows {
            return "no saved sessions";
        }
        lines: list[str] = ["saved sessions:"];
        for row in rows[:20] {
            lines.append("  " + str(row.get("id", "")) + "  " + str(row.get("name", "")));
        }
        return "\n".join(lines);
    }
    if line.startswith("/resume") {
        return resume_session(line[len("/resume"):].strip());
    }
    if line.startswith("/export") {
        arg = line[len("/export"):].strip();
        path = arg or "jackal-transcript.md";
        hist = _session.get_history();
        has_content = False;
        for m in hist {
            if isinstance(m, dict) and str(m.get("role", "")) != "system" {
                has_content = True;
                break;
            }
        }
        if not has_content {
            return "nothing to export yet";
        }
        if not is_valid_session_id(str(_session.plugins.session_id)) {
            _session.set_current_session_id("");
        }
        try {
            meta = save_session(os.getcwd(), hist, session_id=_session.plugins.session_id);
        } except Exception as e {
            return "ERROR: could not save transcript: " + str(e);
        }
        if export_session(os.getcwd(), str(meta["id"]), path) {
            return "exported to " + path;
        }
        return "ERROR: could not write " + path;
    }
    if line == "/commands" {
        cmds = _session.list_commands();
        if not cmds {
            return "no extension commands loaded";
        }
        lines: list[str] = ["extension commands:"];
        for raw_name in sorted(cmds.keys()) {
            ent = cmds[raw_name];
            name = str(raw_name);
            desc = "";
            if isinstance(ent, dict) {
                got = ent.get("description", "");
                if isinstance(got, str) {
                    desc = got;
                }
            }
            if desc {
                lines.append("  /" + name + "  " + desc);
            } else {
                lines.append("  /" + name);
            }
        }
        return "\n".join(lines);
    }
    if line.startswith("/logout") {
        prov = line[len("/logout"):].strip();
        if not prov {
            return "usage: /logout PROVIDER";
        }
        return logout_provider(prov);
    }
    if line == "/connect" or line.startswith("/connect ") {
        arg = line[len("/connect"):].strip();
        return format_connect_report(connect_from_pi(arg));
    }
    if line == "/model" or line.startswith("/model ") {
        name = line[len("/model"):].strip();
        if name {
            return "model -> " + _session.set_model(name);
        }
        return "current model: " + _session.get_model();
    }
    if line.startswith("/") {
        parts = line[1:].split(None, 1);
        name = parts[0] if parts else "";
        args = parts[1].strip() if len(parts) > 1 else "";
        if name and name in _session.list_commands() {
            return _session.run_command(name, args);
        }
        hint = " (/commands for extension commands)";
        return "unknown command: " + line + " (/help for list)" + hint;
    }
    return "";
}

impl _mcp_kind_of(name: str, cwd: str) -> str {
    specs: dict[str, list[str]] = mcp_server_specs(mcp_config(cwd));
    if name not in specs {
        return "";
    }
    parts: list[str] = specs.get(name, []);
    first: str = str(parts[0]) if parts else "";
    if first.startswith("http://") or first.startswith("https://") {
        return "http";
    }
    return "stdio";
}

impl _mcp_url_of(name: str, cwd: str) -> str {
    specs: dict[str, list[str]] = mcp_server_specs(mcp_config(cwd));
    if name not in specs {
        return "";
    }
    parts: list[str] = specs.get(name, []);
    url: str = str(parts[0]) if parts else "";
    if url.startswith("http") {
        return url;
    }
    return "";
}

impl resume_session(sid: str) -> str {
    if not sid {
        got = latest_session_id(os.getcwd());
        if got is None {
            return "no saved sessions to resume";
        }
        sid = got;
    }
    rec: dict[str, any] | None = get_session_record(os.getcwd(), sid);
    if rec is None {
        return "unknown session: " + sid;
    }
    msgs: any = rec.get("messages", []);
    if not isinstance(msgs, list) or not msgs {
        return "session has no transcript: " + sid;
    }
    _session.restore_history(msgs as list[dict[str, any]]);
    _session.set_current_session_id(sid);
    rec_model: any = rec.get("model");
    reply: str = "resumed " + sid + " (" + str(len(msgs)) + " messages)";
    if isinstance(rec_model, str) and rec_model and rec_model != _session.get_model() {
        reply += "\nmodel -> " + _session.restore_model(rec_model);
    }
    return reply;
}

impl apply_cli_options(opts: dict[str, any]) -> str {
    if opts["continue"] or opts["resume"] {
        got = resume_session(str(opts["resume"]));
        if not got.startswith("resumed") {
            return got;
        }
    }
    return apply_settings({
        "model": opts["model"],
        "thinking": opts["thinking"],
        "max-turns": opts["max_turns"],
    });
}

impl run_print(prompt: str, opts: dict[str, any]) -> int {
    prompt = expand_skill_command(prompt, cached_skills());
    fmt: str = str(opts["output_format"]);
    errors: list[str] = [];
    stats: dict[str, any] = {"tools": 0, "secs": 0.0};

    def on_event(kind: str, data: dict[str, any]) {
        if kind == "error" {
            errors.append(str(data.get("message", "")));
        }
        if kind == "tool_call" {
            stats["tools"] = int(stats["tools"]) + 1;
        }
        if kind == "turn_end" {
            stats["secs"] = data.get("secs", 0.0);
        }
        if fmt == "stream-json" {
            _session.json_event(kind, data);
        } elif kind == "error" {
            sys.stderr.write("[error] " + str(data.get("message", "")) + "\n");
            sys.stderr.flush();
        }
    }
    answer: str = "";
    try {
        answer = _session.run_turn(prompt, on_event, max_iters=int(opts["max_turns"]));
    } except KeyboardInterrupt {
        errors.append("interrupted");
    } except Exception as e {
        errors.append(str(e));
        sys.stderr.write("[error] " + str(e) + "\n");
    }
    is_error: bool = not answer and len(errors) > 0;
    if fmt == "text" {
        if answer {
            sys.stdout.write(answer + ("" if answer.endswith("\n") else "\n"));
            sys.stdout.flush();
        }
    } else {
        _session.json_event(
            "result",
            {
                "result": answer,
                "is_error": is_error,
                "errors": errors,
                "session_id": str(_session.plugins.session_id),
                "model": _session.get_model(),
                "num_tools": stats["tools"],
                "duration_s": stats["secs"],
            },
        );
    }
    return 1 if is_error else 0;
}
