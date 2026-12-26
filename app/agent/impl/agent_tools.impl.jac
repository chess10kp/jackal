impl _cwd -> str {
    return plugins.cwd or os.getcwd();
}

impl _list_tasks_tool(args: dict[str, any]) -> str {
    return format_tasks_list(load_tasks(_cwd()));
}

impl _create_task_tool(args: dict[str, any]) -> str {
    title: str = str(args.get("title", "")).strip();
    if not title {
        return "ERROR: title is required";
    }
    task = add_task(_cwd(), title, str(args.get("description", "") or ""));
    return "created [" + str(task["id"]) + "] " + title;
}

impl _update_task_tool(args: dict[str, any]) -> str {
    task_id: str = str(args.get("id", "")).strip();
    if not task_id {
        return "ERROR: id is required";
    }
    upd: dict[str, any] = {"id": task_id};
    if args.get("status") is not None {
        status: str = str(args["status"]);
        if status not in TASK_STATUSES {
            return "ERROR: status must be one of " + ", ".join(TASK_STATUSES);
        }
        upd["status"] = status;
    }
    if args.get("title") is not None {
        upd["title"] = str(args["title"]);
    }
    if args.get("description") is not None {
        upd["description"] = str(args["description"]);
    }
    known: bool = False;
    for t in load_tasks(_cwd()) {
        if str(t["id"]) == task_id {
            known = True;
            break;
        }
    }
    if not known {
        return "ERROR: unknown task id " + task_id;
    }
    return format_tasks_list(update_tasks(_cwd(), [upd]));
}

impl _delete_task_tool(args: dict[str, any]) -> str {
    task_id: str = str(args.get("id", "")).strip();
    got = remove_task_by_id(_cwd(), task_id);
    if got is None {
        return "ERROR: unknown task id " + task_id;
    }
    return "deleted [" + task_id + "] " + str(got["title"]);
}

impl subagent_tool_names(parent: ToolRegistry, allowed: list[str] | None) -> list[str] {
    usable: list[str] = [];
    for n in sorted(parent.tools.keys()) {
        if n not in EXCLUDED_SUBAGENT_TOOLS {
            usable.append(n);
        }
    }
    if allowed is None {
        return usable;
    }
    wanted: set[str] = set();
    for raw in allowed {
        name: str = str(raw).strip();
        if name.startswith("mcp:") {
            name = name[4:];
        }
        if name {
            wanted.add(NATIVE_TOOL_NAMES.get(name, name));
        }
    }
    picked: list[str] = [];
    for n in usable {
        if n in wanted {
            picked.append(n);
        }
    }
    return picked;
}

impl _prepare_subagent(args: dict[str, any]) -> dict[str, any] | str {
    agent_name: str = str(args.get("agent", "")).strip();
    task: str = str(args.get("task", "")).strip();
    if not task {
        return "ERROR: task is required";
    }
    cwd: str = _cwd();
    system: str = SYSTEM_PROMPT;
    allowed: list[str] | None = None;
    model: str = get_model_state();
    if agent_name and agent_name != "general" {
        agent = get_subagent(cwd, agent_name);
        if agent is None {
            names: list[str] = [];
            for a in list_subagents(cwd) {
                names.append(str(a["name"]));
            }
            return "ERROR: unknown subagent "
                + agent_name
                + " (available: general"
                + ("" if not names else ", " + ", ".join(names))
                + ")";
        }
        body: str = str(agent.get("systemPrompt", "") or "");
        if body {
            system = SYSTEM_PROMPT + "\n\n" + body;
        }
        raw_tools: any = agent.get("tools");
        if isinstance(raw_tools, list) {
            allowed = [str(t) for t in raw_tools];
        }
        overrides = load_project_model_overrides(cwd);
        want: str = str(
            overrides.get(agent_name, "")
                or agent.get("model", "")
                or overrides.get("__default__", "")
                or "",
        );
        if want and want != "inherit" and not credential_error(want) {
            model = want;
        }
    }
    parent: ToolRegistry = plugins.reg if plugins.reg is not None else create_registry();
    names_ok: list[str] = subagent_tool_names(parent, allowed);
    if allowed and not names_ok {
        return "ERROR: subagent "
            + agent_name
            + " allows no available tools ("
            + ", ".join(allowed)
            + ")";
    }
    child: ToolRegistry = create_registry();
    for n in names_ok {
        ent = get_tool(parent, n);
        if ent is not None {
            child.tools[n] = ent;
        }
    }
    return {
        "label": (agent_name or "general") + ": " + task[:60],
        "system": system,
        "task": task,
        "model": model,
        "thinking": get_thinking_level_state(),
        "allowed": allowed,
        "reg": child,
    };
}

impl _run_subagent(prep: dict[str, any], cancel: any, parent_cancel: any = None, job_id: str = "") -> str {
    messages: list[dict[str, any]] = [
        {
            "role": "system",
            "content": str(prep["system"])
                + "\n\nYou are a subagent. Complete the task, then reply with a concise final report; the caller sees only that report.",
        },
        {"role": "user", "content": str(prep["task"])},
    ];
    tools_used: list[int] = [0];

    def on_event(kind: str, data: dict[str, any]) {
        if parent_cancel is not None and parent_cancel.cancelled and cancel is not None {
            cancel.cancelled = True;
            cancel.reason = parent_cancel.reason;
        }
        if kind == "tool_call" {
            tools_used[0] = tools_used[0] + 1;
            if job_id {
                job_progress(job_id, "tool " + str(data.get("tool", "")));
            }
        }
    }
    try {
        on_event("start", {});
        transport = make_transport(str(prep["model"]), prep["thinking"]);
        transport.role = "subagent";
        answer: str = react_loop(
            messages,
            [],
            transport,
            on_event,
            max_iters=SUBAGENT_MAX_ITERS,
            reg=prep["reg"],
            bridge=None,
            cancel=cancel,
        );
        steer: any = cancel.steer if cancel is not None else None;
        late: str = str(steer()) if steer is not None and answer and not cancel.cancelled else "";
        while late {
            messages.append({"role": "user", "content": late});
            answer = react_loop(
                messages,
                [],
                transport,
                on_event,
                max_iters=SUBAGENT_MAX_ITERS,
                reg=prep["reg"],
                bridge=None,
                cancel=cancel,
            );
            late = str(steer()) if answer and not cancel.cancelled else "";
        }
    } except Exception as e {
        return "ERROR: subagent failed: " + str(e);
    }
    if cancel is not None and cancel.cancelled {
        return "ERROR: subagent cancelled (" + str(tools_used[0]) + " tool calls)";
    }
    if not answer {
        return "ERROR: subagent returned no answer (" + str(tools_used[0]) + " tool calls)";
    }
    return answer[:SUBAGENT_RESULT_CAP];
}

impl _subagent_tool(args: dict[str, any]) -> str {
    prep: any = _prepare_subagent(args);
    if isinstance(prep, str) {
        return prep;
    }
    if args.get("background") is True {
        def work(cancel: TurnCancel) -> str {
            _child_message_tools(prep["reg"], cancel.turn_id);
            allowed: any = prep["allowed"];
            if allowed is not None {
                for capability in ("send_message", "report_progress") {
                    if capability not in allowed {
                        prep["reg"].tools.pop(capability, None);
                    }
                }
            }
            prep["system"] = str(prep["system"]) + CHILD_MESSAGING_PROMPT.replace("{job}", cancel.turn_id);
            return _run_subagent(prep, cancel, None, cancel.turn_id);
        }
        job_id: str = submit_job("subagent " + str(prep["label"]), work, True);
        return "started background subagent job "
            + job_id
            + "; its messages and final report arrive as user turns. Use the job tool to check status, wait, cancel, or send it a message.";
    }
    parent_cancel: any = plugins.active_cancel;
    child_cancel = TurnCancel(
        turn_id=(str(parent_cancel.turn_id) if parent_cancel is not None else "") + ":subagent",
    );
    return _run_subagent(prep, child_cancel, parent_cancel);
}

impl agent_tool_specs -> list[ToolSpec] {
    return [
        make_tool_spec(
            name="subagent",
            description=("Delegate a self-contained task (research, codebase search, focused edits) to a subagent "
                "with a fresh context. It runs its own tool loop and returns only a final report, keeping "
                "your context small. agent=\"general\" (default) or a named subagent from the project catalog. "
                "Subagents run with full tool access and cannot ask the user questions. Several subagent calls in one "
                "turn run in parallel. background=true returns a job id immediately instead of waiting."),
            parameters={
                "type": "object",
                "properties": {
                    "agent": {
                        "type": "string",
                        "description": "Subagent name (default \"general\").",
                    },
                    "task": {
                        "type": "string",
                        "description": "Complete, self-contained instructions including all context the subagent needs.",
                    },
                    "background": {
                        "type": "boolean",
                        "description": "Run as a background job and return its id immediately (default false).",
                    },
                },
                "required": ["task"],
            },
            handler=_subagent_tool,
        ),
        make_tool_spec(
            name="skill",
            description="Load a skill: its full instructions plus the files that sit next to its SKILL.md. Call this when a task matches one of the skills listed in the system prompt. Pass file= to read one of the skill's reference files instead.",
            parameters={
                "type": "object",
                "properties": {
                    "name": {"type": "string", "description": "Skill name from the available_skills catalog."},
                    "file": {
                        "type": "string",
                        "description": "Optional path inside the skill directory, e.g. references/api.md.",
                    },
                },
                "required": ["name"],
            },
            handler=_skill_tool,
        ),
    ];
}

impl _skill_dir_listing(base_dir: str, limit: int = 20) -> list[str] {
    out: list[str] = [];
    if not base_dir or not os.path.isdir(base_dir) {
        return out;
    }
    try {
        names: list[str] = sorted(os.listdir(base_dir));
    } except Exception {
        return out;
    }
    for name in names {
        if len(out) >= limit {
            out.append("…");
            break;
        }
        full: str = os.path.join(base_dir, str(name));
        if os.path.isdir(full) {
            out.append(str(name) + "/");
        } else {
            out.append(str(name));
        }
    }
    return out;
}

impl _skill_file_read(base_dir: str, rel: str) -> str {
    if not base_dir or not rel {
        return "";
    }
    base_abs: str = os.path.abspath(base_dir);
    target: str = os.path.abspath(os.path.join(base_abs, rel));
    if not (target == base_abs or target.startswith(base_abs + os.sep)) {
        return "! skill: " + rel + " is outside the skill directory";
    }
    if not os.path.isfile(target) {
        return "! skill: no file " + rel + " in " + base_abs;
    }
    try {
        with open(target, "r", encoding="utf-8", errors="replace") as fh {
            text: str = fh.read();
        }
    } except Exception as exc {
        return "! skill: cannot read " + rel + ": " + str(exc);
    }
    if len(text) > 200_000 {
        text = text[:200_000] + "\n…(truncated)";
    }
    return text;
}

impl _skill_body(skill: dict[str, any]) -> str {
    path: str = str(skill.get("filePath", ""));
    name: str = str(skill.get("name", ""));
    base_dir: str = str(skill.get("baseDir", ""));
    try {
        with open(path, "r", encoding="utf-8", errors="replace") as fh {
            raw: str = fh.read();
        }
    } except Exception as exc {
        return "! skill: cannot read " + path + ": " + str(exc);
    }
    fm_body: tuple[dict[str, any], str] = parse_frontmatter(raw);
    body: str = str(fm_body[1]).strip();
    lines: list[str] = ['<skill name="' + name + '" location="' + path + '">'];
    lines.append("References are relative to " + base_dir + ".");
    extra: list[str] = _skill_dir_listing(base_dir);
    if extra {
        lines.append("Files here: " + " ".join(extra));
    }
    lines.append("");
    lines.append(body);
    lines.append("</skill>");
    return "\n".join(lines);
}

impl _skill_tool(args: dict[str, any]) -> str {
    name: str = str(args.get("name", "")).strip();
    rel: str = str(args.get("file", "")).strip();
    skills: list[dict[str, any]] = cached_skills();
    if not skills {
        return "! skill: no skills are loaded (see /skills)";
    }
    if not name {
        names: list[str] = [];
        for s in skills {
            names.append(str(s.get("name", "")));
        }
        names.sort();
        return "! skill: name is required. Available: " + ", ".join(names);
    }
    found: dict[str, any] | None = None;
    for s in skills {
        if str(s.get("name", "")) == name {
            found = s;
            break;
        }
    }
    if found is None {
        for s2 in skills {
            if str(s2.get("name", "")).lower() == name.lower() {
                found = s2;
                break;
            }
        }
    }
    if found is None {
        names2: list[str] = [];
        for s3 in skills {
            names2.append(str(s3.get("name", "")));
        }
        names2.sort();
        return "! skill: no skill named " + name + ". Available: " + ", ".join(names2);
    }
    if rel {
        return _skill_file_read(str(found.get("baseDir", "")), rel);
    }
    return _skill_body(found);
}

impl register_agent_tools(reg: ToolRegistry) {
    for spec in agent_tool_specs() {
        register_native_spec(reg, spec);
    }
}

impl _child_message_tools(reg: ToolRegistry, job_id: str) {
    def send(args: dict[str, any]) -> str {
        to: str = str(args.get("to", "parent")).strip() or "parent";
        text: str = str(args.get("text", ""));
        if to == "parent" {
            return post_to_parent(job_id, text);
        }
        if to == job_id {
            return "ERROR: cannot message yourself";
        }
        return send_job_message(to, text, job_id);
    }
    def progress(args: dict[str, any]) -> str {
        return job_progress(job_id, str(args.get("text", "")));
    }
    register_native(
        reg,
        "send_message",
        "Send a message to the parent agent (to=\"parent\") or a peer background job (to=job id).",
        {
            "type": "object",
            "properties": {"to": {"type": "string"}, "text": {"type": "string"}},
            "required": ["text"],
        },
        send
    );
    register_native(
        reg,
        "report_progress",
        "Publish a one-line progress update shown live to the user.",
        {"type": "object", "properties": {"text": {"type": "string"}}, "required": ["text"]},
        progress
    );
}
