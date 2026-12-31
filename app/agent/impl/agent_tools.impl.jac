impl _list_tasks_tool(ctx: AgentContext, args: dict[str, any]) -> str {
    return format_tasks_list(load_tasks(context_cwd(resolve_context(ctx))));
}

impl _create_task_tool(ctx: AgentContext, args: dict[str, any]) -> str {
    title: str = str(args.get("title", "")).strip();
    if not title {
        return "ERROR: title is required";
    }
    task = add_task(context_cwd(resolve_context(ctx)), title, str(args.get("description", "") or ""));
    return "created [" + str(task["id"]) + "] " + title;
}

impl _update_task_tool(ctx: AgentContext, args: dict[str, any]) -> str {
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
    cwd: str = context_cwd(resolve_context(ctx));
    known: bool = False;
    for t in load_tasks(cwd) {
        if str(t["id"]) == task_id {
            known = True;
            break;
        }
    }
    if not known {
        return "ERROR: unknown task id " + task_id;
    }
    return format_tasks_list(update_tasks(cwd, [upd]));
}

impl _delete_task_tool(ctx: AgentContext, args: dict[str, any]) -> str {
    task_id: str = str(args.get("id", "")).strip();
    got = remove_task_by_id(context_cwd(resolve_context(ctx)), task_id);
    if got is None {
        return "ERROR: unknown task id " + task_id;
    }
    return "deleted [" + task_id + "] " + str(got["title"]);
}

impl subagent_tool_names(parent: ToolRegistry, allowed: list[str] | None) -> list[str] {
    usable: list[str] = [];
    for n in sorted([k for k in parent.tools]) {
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

impl _check_result_schema(schema: any, path: str = "result_schema") -> str {
    if not isinstance(schema, dict) {
        return path + " must be a JSON schema object";
    }
    for key in schema {
        if key not in ("type", "properties", "required", "additionalProperties", "items", "enum", "title", "description") {
            return path + ": unsupported keyword " + str(key);
        }
    }
    if "type" in schema and schema["type"] not in ("object", "array", "string", "integer", "number", "boolean", "null") {
        return path + ".type must name one JSON type";
    }
    for field in ("title", "description") {
        if field in schema and not isinstance(schema[field], str) {
            return path + "." + field + " must be a string";
        }
    }
    if "enum" in schema and (not isinstance(schema["enum"], list) or not schema["enum"]) {
        return path + ".enum must be a nonempty array";
    }
    if not isinstance(schema.get("additionalProperties", True), bool) {
        return path + ".additionalProperties must be boolean";
    }
    required: any = schema.get("required", []);
    if not isinstance(required, list) {
        return path + ".required must be an array of strings";
    }
    seen: set[str] = set();
    for name in required {
        if not isinstance(name, str) or name in seen {
            return path + ".required must contain unique strings";
        }
        seen.add(name);
    }
    props: any = schema.get("properties", {});
    if not isinstance(props, dict) {
        return path + ".properties must be an object";
    }
    for name in props {
        problem = _check_result_schema(props[name], path + ".properties." + str(name));
        if problem {
            return problem;
        }
    }
    if "items" in schema {
        return _check_result_schema(schema["items"], path + ".items");
    }
    return "";
}

impl _result_type(value: any) -> str {
    if value is None {
        return "null";
    }
    if isinstance(value, bool) {
        return "boolean";
    }
    if isinstance(value, str) {
        return "string";
    }
    if isinstance(value, dict) {
        return "object";
    }
    if isinstance(value, list) {
        return "array";
    }
    if isinstance(value, int) or value.is_integer() {
        return "integer";
    }
    return "number";
}

impl _result_equal(left: any, right: any) -> bool {
    if _result_type(left) != _result_type(right) {
        return False;
    }
    if isinstance(left, dict) or isinstance(left, list) {
        if len(left) != len(right) {
            return False;
        }
        if isinstance(left, dict) {
            for key in left {
                if key not in right or not _result_equal(left[key], right[key]) {
                    return False;
                }
            }
        } else {
            for i in range(len(left)) {
                if not _result_equal(left[i], right[i]) {
                    return False;
                }
            }
        }
        return True;
    }
    return left == right;
}

impl _validate_result(schema: dict[str, any], value: any, path: str = "$") -> str {
    actual = _result_type(value);
    expected = schema.get("type", actual);
    if expected != actual and not (expected == "number" and actual == "integer") {
        return path + ": expected " + str(expected) + ", got " + actual;
    }
    if "enum" in schema {
        matched = False;
        for option in schema["enum"] {
            if _result_equal(option, value) {
                matched = True;
                break;
            }
        }
        if not matched {
            return path + ": value is not in enum";
        }
    }
    if isinstance(value, dict) {
        for name in schema.get("required", []) {
            if name not in value {
                return path + ": missing required property " + str(name);
            }
        }
        props: any = schema.get("properties", {});
        for name in value {
            child_path = path + "." + str(name);
            if name in props {
                problem = _validate_result(props[name], value[name], child_path);
                if problem {
                    return problem;
                }
            } elif schema.get("additionalProperties") is False {
                return child_path + ": unexpected property";
            }
        }
    } elif isinstance(value, list) and "items" in schema {
        for i in range(len(value)) {
            problem = _validate_result(schema["items"], value[i], path + "[" + str(i) + "]");
            if problem {
                return problem;
            }
        }
    }
    return "";
}

impl _structured_result(schema: dict[str, any], answer: str, workspace: str = "") -> str {
    try {
        value: any = json.loads(answer);
        payload: any = {"worktree": workspace, "result": value} if workspace else value;
        text = json.dumps(payload, separators=(",", ":"), allow_nan=False);
    } except ValueError as exc {
        return "ERROR: subagent returned invalid JSON: " + str(exc);
    }
    if len(text) > SUBAGENT_RESULT_CAP {
        return "ERROR: structured subagent result exceeds " + str(SUBAGENT_RESULT_CAP) + " characters";
    }
    problem = _validate_result(schema, value);
    if problem {
        return "ERROR: subagent result does not match result_schema at " + problem;
    }
    return text;
}

impl _prepare_subagent(ctx: AgentContext, args: dict[str, any]) -> dict[str, any] | str {
    current: AgentContext = resolve_context(ctx);
    agent_name: str = str(args.get("agent", "")).strip();
    task: str = str(args.get("task", "")).strip();
    cwd: str = context_cwd(current);
    sid = current.session_id;
    prior: dict[str, any] = {};
    if "resume" in args {
        if args.get("background", True) is not True {
            return "ERROR: resume requires a background job";
        }
        try {
            prior = agent_resume_record(cwd, sid, str(args["resume"]));
        } except (ValueError, OSError) as exc {
            return "ERROR: cannot resume agent: " + str(exc);
        }
        if agent_name and agent_name != prior["agent"] {
            return "ERROR: cannot change agent on resume";
        }
        agent_name = prior["agent"];
        if "worktree" in args and args["worktree"] != prior["worktree"] {
            return "ERROR: cannot change worktree on resume";
        }
    }
    if not task {
        return "ERROR: task is required";
    }
    if "result_schema" in args {
        problem = _check_result_schema(args["result_schema"]);
        if problem {
            return "ERROR: " + problem;
        }
    }
    isolated: any = args.get("worktree", prior.get("worktree", False));
    if not isinstance(isolated, bool) {
        return "ERROR: worktree must be boolean";
    }
    system: str = SYSTEM_PROMPT;
    allowed: list[str] | None = None;
    model: str = current.model;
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
    parent: ToolRegistry = current.registry if current.registry is not None else create_registry();
    names_ok: list[str] = subagent_tool_names(parent, allowed);
    source: ToolRegistry = parent;
    if isolated {
        source = default_registry();
        names_ok = [n for n in names_ok if n in WORKTREE_TOOLS and n in source.tools and parent.tools[n].origin == "native"];
    }
    if allowed and not names_ok {
        return "ERROR: subagent "
            + agent_name
            + " allows no available tools ("
            + ", ".join(allowed)
            + ")";
    }
    child: ToolRegistry = create_registry();
    child.policy = parent.policy;
    for n in names_ok {
        ent = get_tool(source, n);
        if ent is not None {
            child.tools[n] = ent;
        }
    }
    return {
        "cwd": cwd,
        "sid": sid,
        "prior": prior,
        "agent": agent_name or "general",
        "workspace": prior.get("workspace", ""),
        "label": (agent_name or "general") + ": " + task[:60],
        "system": system,
        "task": task,
        "model": model,
        "thinking": current.thinking,
        "allowed": allowed,
        "worktree": isolated,
        "result_schema": args.get("result_schema"),
        "reg": child,
    };
}

impl _run_subagent(prep: dict[str, any], cancel: any, parent_cancel: any = None, job_id: str = "") -> str {
    if not prep["worktree"] {
        return _subagent_reply(prep, cancel, parent_cancel, job_id, "");
    }
    try {
        workspace = str(prep["workspace"]);
        if workspace {
            if not os.path.isdir(workspace) or workspace not in _managed_worktrees(prep["cwd"], _worktree_dir(prep["cwd"])) {
                return "ERROR: retained subagent worktree is no longer available";
            }
        } else {
            workspace = create_worktree(prep["cwd"]);
            prep["workspace"] = workspace;
        }
    } except ValueError as exc {
        return "ERROR: cannot create subagent worktree: " + str(exc);
    }
    previous = set_tool_workspace(workspace);
    try {
        result = _subagent_reply(prep, cancel, parent_cancel, job_id, workspace);
    } except Exception as exc {
        result = "ERROR: subagent failed: " + str(exc);
    } finally {
        set_tool_workspace(previous);
    }
    if result.startswith("ERROR:") or prep["result_schema"] is None {
        return result + "\nRetained worktree: " + workspace;
    }
    return result;
}

impl _subagent_reply(prep: dict[str, any], cancel: any, parent_cancel: any, job_id: str, workspace: str) -> str {
    system = str(prep["system"]);
    if workspace {
        system = system.replace("Working directory: " + os.getcwd(), "Working directory: " + workspace, 1);
    }
    schema: any = prep["result_schema"];
    system += "\n\nYou are a subagent. Complete the task, then reply with a concise final report; the caller sees only that report.";
    if schema is not None {
        system += "\nYour final reply must be only one JSON value, without Markdown or commentary, matching this JSON Schema:\n" + json.dumps(schema);
    }
    messages: list[dict[str, any]] = [{"role": "system", "content": system}];
    if job_id {
        messages.extend(prep["record"]["messages"]);
        agent_checkpoint(prep, messages);
    } else {
        messages.append({"role": "user", "content": str(prep["task"])});
    }
    tools_used: list[int] = [0];

    def on_event(kind: str, data: dict[str, any]) {
        if parent_cancel is not None and parent_cancel.cancelled and cancel is not None {
            cancel.cancelled = True;
            cancel.reason = parent_cancel.reason;
        }
        if job_id and kind in ("tool_call", "tool_result", "steering") {
            agent_checkpoint(prep, messages);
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
        child = CodingSession(messages=messages, max_iters=SUBAGENT_MAX_ITERS, registry=prep["reg"]);
        child.begin();
        if cancel is not None {
            child.active = cancel;
        }
        answer: str = child.generate(transport, on_event);
        if child.status == "failed" {
            return "ERROR: subagent failed: " + child.failure;
        }
        steer: any = cancel.steer if cancel is not None else None;
        late: str = str(steer()) if steer is not None and answer and not cancel.cancelled else "";
        while late {
            messages.append({"role": "user", "content": late});
            if job_id {
                agent_checkpoint(prep, messages);
            }
            child.active = None;
            child.begin();
            child.active = cancel;
            answer = child.generate(transport, on_event);
            if child.status == "failed" {
                return "ERROR: subagent failed: " + child.failure;
            }
            late = str(steer()) if answer and not cancel.cancelled else "";
        }
    } except Exception as e {
        return "ERROR: subagent failed: " + str(e);
    } finally {
        if job_id {
            agent_checkpoint(prep, messages);
        }
    }
    if cancel is not None and cancel.cancelled {
        return "ERROR: subagent cancelled (" + str(tools_used[0]) + " tool calls)";
    }
    if not answer {
        return "ERROR: subagent returned no answer (" + str(tools_used[0]) + " tool calls)";
    }
    if schema is not None {
        return _structured_result(schema, answer, workspace);
    }
    return answer[:SUBAGENT_RESULT_CAP];
}

impl _subagent_tool(ctx: AgentContext, args: dict[str, any]) -> str {
    current: AgentContext = resolve_context(ctx);
    prep: any = _prepare_subagent(current, args);
    if isinstance(prep, str) {
        return prep;
    }
    if args.get("background") is True or "resume" in args {
        def lifecycle(job_id: str, status: str, result: str, error: str, collected: bool) {
            agent_transition(prep, job_id, status, result, error, collected);
        }
        def work(cancel: TurnCancel) -> str {
            if not prep["worktree"] {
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
            }
            result = _run_subagent(prep, cancel, None, cancel.turn_id);
            if result.startswith("ERROR:") and not cancel.cancelled {
                raise RuntimeError(result);
            }
            return result;
        }
        try {
            job_id: str = submit_job("subagent " + str(prep["label"]), work, True, lifecycle, context_owner(current));
        } except (ValueError, OSError) as exc {
            return "ERROR: cannot start background agent: " + str(exc);
        }
        return "started background subagent job "
            + job_id
            + "; use the job tool to check status, wait for the complete result, cancel, or send it a message.";
    }
    parent_cancel: any = current.active_cancel;
    child_cancel = TurnCancel(
        turn_id=(str(parent_cancel.turn_id) if parent_cancel is not None else "") + ":subagent",
    );
    return _run_subagent(prep, child_cancel, parent_cancel);
}

impl agent_tool_specs(ctx: AgentContext) -> list[ToolSpec] {
    return [
        make_tool_spec(
            name="subagent",
            description=("Delegate a self-contained task (research, codebase search, focused edits) to a subagent "
                "with a fresh context. It runs its own tool loop and returns only a final report, keeping "
                "your context small. agent=\"general\" (default) or a named subagent from the project catalog. "
                "Subagents inherit available tools subject to their allowlist and cannot ask the user questions. Several subagent calls in one "
                "turn run in parallel. background=true returns a job id immediately instead of waiting."),
            parameters={
                "type": "object",
                "properties": {
                    "resume": {
                        "type": "string",
                        "description": "Continue a stopped background agent by original or latest job ID with task as a new turn. Reuses its transcript, identity and worktree under current permissions; returns a new background job ID.",
                    },
                    "agent": {
                        "type": "string",
                        "description": "Subagent name (default \"general\").",
                    },
                    "task": {
                        "type": "string",
                        "description": "Complete, self-contained instructions including all context the subagent needs.",
                    },
                    "result_schema": {
                        "type": "object",
                        "description": "Require a validated JSON reply instead of text. Supported JSON Schema keywords: type (single), properties, required, additionalProperties (boolean), items, enum, title, description. Use job wait for the full JSON result string.",
                    },
                    "worktree": {
                        "type": "boolean",
                        "description": "Use a fresh retained Git worktree with native file, search and command tools only (not a sandbox). With result_schema returns {worktree: path, result: validated value}.",
                    },
                    "background": {
                        "type": "boolean",
                        "description": "Run as a background job and return its id immediately (default false).",
                    },
                },
                "required": ["task"],
            },
            handler=functools.partial(_subagent_tool, ctx),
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

impl register_agent_tools(reg: ToolRegistry, ctx: AgentContext | None = None) {
    for spec in agent_tool_specs(ctx if ctx is not None else AgentContext(registry=reg)) {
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
