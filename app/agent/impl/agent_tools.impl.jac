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
    wanted: set[str] = set();
    if allowed {
        for raw in allowed {
            name: str = str(raw).strip();
            if name.startswith("mcp:") {
                name = name[4:];
            }
            if name {
                wanted.add(NATIVE_TOOL_NAMES.get(name, name));
            }
        }
    }
    excluded: set[str] = set(EXCLUDED_SUBAGENT_TOOLS);
    excluded.add("subagent");
    usable: list[str] = [];
    for n in sorted(parent.tools.keys()) {
        if n not in excluded {
            usable.append(n);
        }
    }
    if not wanted {
        return usable;
    }
    picked: list[str] = [];
    for n in usable {
        if n in wanted {
            picked.append(n);
        }
    }
    return picked or usable;
}

impl _subagent_tool(args: dict[str, any]) -> str {
    agent_name: str = str(args.get("agent", "")).strip();
    task: str = str(args.get("task", "")).strip();
    if not task {
        return "ERROR: task is required";
    }
    system: str = SYSTEM_PROMPT;
    allowed: list[str] | None = None;
    model: str = get_model_state();
    if agent_name and agent_name != "general" {
        agent = get_subagent(_cwd(), agent_name);
        if agent is None {
            names: list[str] = [];
            for a in list_subagents(_cwd()) {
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
            allowed = raw_tools;
        }
        overrides = load_project_model_overrides(_cwd());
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
    child: ToolRegistry = create_registry();
    for n in subagent_tool_names(parent, allowed) {
        ent = get_tool(parent, n);
        if ent is not None {
            child.tools[n] = ent;
        }
    }
    messages: list[dict[str, any]] = [
        {
            "role": "system",
            "content": system
                + "\n\nYou are a subagent. Complete the task, then reply with a concise final report; the caller sees only that report.",
        },
        {"role": "user", "content": task},
    ];
    tools_used: list[int] = [0];

    def on_event(kind: str, data: dict[str, any]) {
        if kind == "tool_call" {
            tools_used[0] = tools_used[0] + 1;
        }
    }
    try {
        transport = make_transport(model, get_thinking_level_state());
        transport.role = "subagent";
        answer: str = react_loop(
            messages,
            [],
            transport,
            on_event,
            max_iters=SUBAGENT_MAX_ITERS,
            reg=child,
            bridge=None,
            cancel=plugins.active_cancel,
        );
    } except Exception as e {
        return "ERROR: subagent failed: " + str(e);
    }
    if not answer {
        return "ERROR: subagent returned no answer (" + str(tools_used[0]) + " tool calls)";
    }
    return answer[:SUBAGENT_RESULT_CAP];
}

impl agent_tool_specs -> list[ToolSpec] {
    return [
        make_tool_spec(
            name="list_tasks",
            description="Show the project task board (.jackal/tasks.json) with ids and statuses.",
            parameters={"type": "object", "properties": {}, "required": []},
            handler=_list_tasks_tool,
        ),
        make_tool_spec(
            name="create_task",
            description="Add a pending task to the task board. Use this to plan multi-step work and track progress; keep titles short and actionable.",
            parameters={
                "type": "object",
                "properties": {
                    "title": {"type": "string", "description": "Short task title."},
                    "description": {"type": "string", "description": "Optional detail."},
                },
                "required": ["title"],
            },
            handler=_create_task_tool,
        ),
        make_tool_spec(
            name="update_task",
            description="Update a task's status (pending, in_progress, completed), title, or description. Mark one task in_progress while working on it and completed as soon as it is done.",
            parameters={
                "type": "object",
                "properties": {
                    "id": {"type": "string", "description": "Task id from list_tasks/create_task."},
                    "status": {"type": "string", "enum": TASK_STATUSES},
                    "title": {"type": "string"},
                    "description": {"type": "string"},
                },
                "required": ["id"],
            },
            handler=_update_task_tool,
        ),
        make_tool_spec(
            name="delete_task",
            description="Remove a task from the board by id.",
            parameters={
                "type": "object",
                "properties": {"id": {"type": "string", "description": "Task id."}},
                "required": ["id"],
            },
            handler=_delete_task_tool,
        ),
        make_tool_spec(
            name="subagent",
            description=("Delegate a self-contained task (research, codebase search, focused edits) to a subagent "
                "with a fresh context. It runs its own tool loop and returns only a final report, keeping "
                "your context small. agent=\"general\" (default) or a named subagent from the project catalog. "
                "Subagents run with full tool access and cannot ask the user questions."),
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
